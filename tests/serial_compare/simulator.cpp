#include "simulator.h"
#include <QSerialPort>
#include <QJsonObject>
#include <QTimer>
#include <QtEndian>
#include <cstring>

WireTrace trace;

namespace {
// Deliberately independent of the workbench codecs.
QByteArray modbus(QByteArray body, bool ascii)
{
    if (ascii) {
        quint8 lrc=0;
        for (quint8 c : body) lrc-=c;
        return ":"+body.append(char(lrc)).toHex().toUpper()+"\r\n";
    }
    quint16 crc=0xffff;
    for (quint8 c : body) {
        crc ^= c;
        for (int n=0;n<8;++n) crc=(crc>>1)^((crc&1)?0xa001:0);
    }
    return body.append(char(crc)).append(char(crc>>8));
}

QByteArray mew(QByteArray body)
{
    quint8 check=0;
    for (quint8 b : body) check^=b;
    return body+QByteArray(1,char(check)).toHex().toUpper()+"\r";
}

class SimPort final : public QSerialPort
{
public:
    explicit SimPort(QObject *owner) : QSerialPort(owner) {}
    bool open(OpenMode mode) override {
        ++trace.opens;
        return QIODevice::open(mode);
    }
    void close() override { QIODevice::close(); }
    qint64 bytesAvailable() const override {return incoming.size()+QIODevice::bytesAvailable();}
private:
    QByteArray incoming;
    QHash<int,int> registers;
    int reads=0;
    qint64 readData(char *dst,qint64 size) override {
        const auto n=qMin<qint64>(size,incoming.size());
        std::memcpy(dst,incoming.constData(),size_t(n));
        incoming.remove(0,n);
        return n;
    }
    void deliver(int ms,const QByteArray &bytes) {
        QTimer::singleShot(ms,Qt::PreciseTimer,this,[this,bytes]{
            if (!isOpen()) return;
            trace.received.append(QJsonObject{{"ms",trace.now()},{"hex",QString::fromLatin1(bytes.toHex())}});
            incoming+=bytes;
            emit readyRead();
        });
    }
    void record(const QString &op,int station,int reg,int value) {
        trace.events.append(QJsonObject{{"ms",trace.now()},{"op",op},{"s",station},{"reg",reg},{"v",value}});
    }
    int readRegister(int station,int reg) {
        const int key=station*10000+reg*1000;
        if(trace.scenario=="poll") return key+(++reads%999);
        if(trace.scenario=="shared") return 17*(++reads);
        return registers.value(key,100*station+reg);
    }
    int latency(const QByteArray &request,const QByteArray &response) const {
        // Round up request and response wire time, plus 2 ms of slave processing.
        const int bits=1+int(dataBits())+(parity()!=NoParity)+1;
        return 2+int(((request.size()+response.size())*bits*1000+baudRate()-1)/baudRate());
    }
    bool modbusFrame(const QByteArray &wire,bool ascii) {
        const auto frame=ascii?QByteArray::fromHex(wire.mid(1,wire.size()-3)).chopped(1):wire.chopped(2);
        if (frame.size()<2 || modbus(frame,ascii)!=wire) return false;
        const int s=quint8(frame[0]), f=quint8(frame[1]);
        if (s<1 || s>2) return false;
        if ((f==17 || f==11) && frame.size()==2) {
            record("sync",s,-1,f);
            const auto answer=modbus(frame.left(1)+QByteArray::fromHex(f==17?"110201ff":"0b00000001"),ascii);
            deliver(trace.scenario=="late"?78:latency(wire,answer),answer);
            return true;
        }
        if (frame.size()!=6 || (f!=3 && f!=6)) return false;
        const int reg=qFromBigEndian<quint16>(frame.constData()+2);
        const int word=qFromBigEndian<quint16>(frame.constData()+4);
        if (f==6) {
            record("write",s,reg,word);
            registers[s*10000+reg*1000]=word;
            deliver(latency(wire,wire),wire);
            return true;
        }
        if (word!=1) return false;
        const int value=readRegister(s,reg);
        record("read",s,reg,value);
        auto answer=[ascii](int station,int value){
            QByteArray data;
            data.append(char(station)).append(char(3)).append(char(2)).append(char(value>>8)).append(char(value));
            return modbus(data,ascii);
        };
        const auto response=answer(s,value);
        const int delay=latency(wire,response);
        if (trace.scenario=="late" && reg==0) {
            // Deliberately arrives after the 120 ms timeout and before the recovery response.
            deliver(165,answer(s,5555));
        } else if (trace.scenario=="noise") {
            auto bad=answer(s,3333);
            bad[bad.size()-(ascii?3:1)]^=1;
            deliver(delay,answer(s==1?2:1,4444));
            deliver(delay+12,bad);
            deliver(delay+24,response.first(3));
            deliver(delay+30,response.mid(3));
        } else if (trace.scenario=="shared") {
            deliver(50,response);
        } else if (trace.scenario=="drop" && trace.opens==1) {
            QTimer::singleShot(10,this,[this]{emit errorOccurred(QSerialPort::ResourceError);});
        } else {
            deliver(delay,response);
        }
        return true;
    }
    bool mewFrame(const QByteArray &wire) {
        if(wire.size()<20 || mew(wire.chopped(3))!=wire) return false;
        const int s=wire.mid(1,2).toInt(), reg=wire.mid(7,5).toInt();
        if(s<1 || s>2 || wire.mid(7,5)!=wire.mid(12,5))return false;
        QByteArray reply;
        if (wire.mid(3,4)=="#RDD" && wire.size()==20) {
            const int v=readRegister(s,reg);
            record("read",s,reg,v);
            const QByteArray bytes=QByteArray(1,char(v)).append(char(v>>8));
            reply=mew(wire.left(3)+"$RD"+bytes.toHex().toUpper());
        } else if (wire.mid(3,4)=="#WDD" && wire.size()==24) {
            const auto data=QByteArray::fromHex(wire.mid(17,4));
            if(data.size()!=2)return false;
            const int v=qFromLittleEndian<quint16>(data.constData());
            record("write",s,reg,v);
            registers[s*10000+reg*1000]=v;
            reply=mew(wire.left(3)+"$WD");
        } else return false;
        deliver(latency(wire,reply),reply);
        return true;
    }
    qint64 writeData(const char *data,qint64 n) override {
        const QByteArray wire(data,n);
        QTimer::singleShot(1,this,[this,n]{emit bytesWritten(n);});
        if(trace.protocol=="raw-serial") {
            if(wire!=QByteArray::fromHex("0250494e4703"))++trace.badFrames;
            record("raw",1,0,int(n));
            deliver(10,QByteArray::fromHex("024f4c"));
            deliver(18,QByteArray::fromHex("4403024e455703024841"));
            deliver(30,QByteArray::fromHex("4c4603"));
            return n;
        }
        const bool valid=trace.protocol=="panasonic-mewtocol"?mewFrame(wire):modbusFrame(wire,trace.protocol=="modbus-ascii");
        if(!valid) ++trace.badFrames;
        return n;
    }
};
}

// There is never an OS port, even if the host has paired COM devices.
QSerialPort *makeTestSerialPort(const QString &name, QObject *owner)
{
    if (name.compare("COM234",Qt::CaseInsensitive)!=0) qFatal("Unexpected test endpoint");
    return new SimPort(owner);
}
