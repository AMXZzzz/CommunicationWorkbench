#include "plcprotocol.h"
#include <QRegularExpression>
#include <QtEndian>

namespace {
void append16(QByteArray &data,int value)
{
    data.append(char(value>>8));data.append(char(value));
}
quint16 at16(const QByteArray &data,int i)
{
    return qFromBigEndian<quint16>(data.constData()+i);
}
QByteArray tpkt(const QByteArray &payload)
{
    QByteArray frame=QByteArray::fromHex("0300");append16(frame,payload.size()+4);
    return frame+payload;
}
QByteArray job(quint16 ref,const QByteArray &parameters,const QByteArray &data={})
{
    QByteArray header=QByteArray::fromHex("02f08032010000");
    append16(header,ref);append16(header,parameters.size());append16(header,data.size());
    return tpkt(header+parameters+data);
}
QString ack(const QByteArray &f,quint16 ref,quint8 fn)
{
    if (f.size()<21 || f.mid(4,5)!=QByteArray::fromHex("02f0803203") || at16(f,11)!=ref
        || at16(f,13)<2 || f.size()!=19+at16(f,13)+at16(f,15)) return "S7 响应头或 PDU 序号错误";
    if (at16(f,17)) return QString("S7 错误 0x%1").arg(at16(f,17),4,16,QChar('0'));
    if (quint8(f[19])!=fn) return "S7 响应功能不匹配";
    return {};
}
}
QByteArray Plc::s7Connect(int rack,int slot,bool smart)
{
    auto body=QByteArray::fromHex("11e00000000100c0010ac1020100c202");
    body+=char(smart?0x02:0x03);
    body+=char(rack*32+slot);
    return tpkt(body);
}
QByteArray Plc::s7Setup(quint16 ref)
{
    return job(ref,QByteArray::fromHex("f0000001000101e0"));
}
QString Plc::s7Confirm(const QByteArray &frame)
{
    if (frame.size()<11 || quint8(frame[4])+5!=frame.size() || quint8(frame[5])!=0xd0 || at16(frame,6)!=1)
        return "S7 COTP 连接确认无效";
    return {};
}
QString Plc::s7NegotiatedSize(const QByteArray &frame,quint16 ref,int &pduSize)
{
    auto error=ack(frame,ref,0xf0);
    if (!error.isEmpty()) return error;
    if (at16(frame,13)!=8 || at16(frame,15)!=0 || at16(frame,25)<32) return "S7 PDU 协商无效";
    pduSize=qMin<int>(480,at16(frame,25));
    return {};
}
QString Plc::prepareS7(const QVariantMap &row,const QString &order,bool write,const QString &input,int pduSize,Request &r)
{
    const auto address=row.value("address").toString().trimmed().toUpper();
    static const QRegularExpression db(R"(^DB([0-9]+)\.(?:DB([XBWD]))?([0-9]+)(?:\.([0-7]))?$)");
    static const QRegularExpression area(R"(^([MIQVTC])([XBWD]?)([0-9]+)(?:\.([0-7]))?$)");
    auto m=db.match(address);
    const bool isDb=m.hasMatch();
    if (!isDb) m=area.match(address);
    if (!m.hasMatch()) return "S7 地址示例：DB1.DBX0.0、DB1.DBW2、MW10、I0.0、QB2、VW10、T1、C1";
    bool dbOk=true,offsetOk;
    const bool vMemory=!isDb && m.captured(1)=="V";
    const uint dbNumber=isDb ? m.captured(1).toUInt(&dbOk) : vMemory ? 1 : 0;
    const uint offset=m.captured(3).toUInt(&offsetOk);
    const bool bit=!m.captured(4).isEmpty();
    const QString descriptor=m.captured(2);
    if (bit && (!descriptor.isEmpty() && descriptor!="X")) return "位偏移需要位地址";
    if (!bit && descriptor=="X") return "位地址缺少位偏移";
    if (!offsetOk || offset>0x1fffff || !dbOk || dbNumber>65535 || (isDb && dbNumber==0)) return "S7 地址范围越界";
    const auto prefix=m.captured(1);
    const bool numberedWord=prefix=="T" || prefix=="C";
    if (numberedWord && (bit || !descriptor.isEmpty())) return "定时器和计数器地址使用元件编号，例如 T1、C2";
    int areaCode=0x84;
    if (prefix=="I") areaCode=0x81;
    else if (prefix=="Q") areaCode=0x82;
    else if (prefix=="M") areaCode=0x83;
    else if (prefix=="T") areaCode=0x1d;
    else if (prefix=="C") areaCode=0x1c;
    if (write && areaCode==0x81) return "输入区 I 只读";
    Values::configure(r,row,1);
    r.order=order; r.write=write;r.bit=bit;r.wordAligned=false;
    if (bit && r.kind!="Bool") return "S7 位地址需要 Bool 类型";
    if (r.bytes<1 || r.bytes>pduSize-(write?28:18) || offset+uint(r.bytes)>0x200000U) return "变量类型或长度超出协商的 S7 PDU 范围";
    if (numberedWord && r.bytes%2) return "定时器和计数器需按 16 位字访问";
    if (!numberedWord) {
        r.blockPrefix=isDb ? QString("DB%1.DBB").arg(dbNumber) : prefix+"B";
        r.byteOffset=int(offset);
        if (bit) r.bitIndex=m.captured(4).toInt();
    }
    const uint index=numberedWord ? offset : offset*8+m.captured(4).toUInt();
    // Keep a variable in one S7ANY item so the PLC receives one contiguous range.
    const int transport=numberedWord ? areaCode : bit ? 1 : r.bytes==2 ? 4 : r.bytes==4 ? 6 : 2;
    QByteArray param=QByteArray::fromHex(write ? "0501120a10" : "0401120a10");
    param+=char(transport);
    append16(param,numberedWord ? r.bytes/2 : transport==2 ? r.bytes : 1);
    append16(param,dbNumber);
    param+=char(areaCode);
    param+=char(index>>16);param+=char(index>>8);param+=char(index);
    QByteArray data;
    if (write) {
        QByteArray encoded;
        auto error=Values::encode(r,input,encoded);
        if (!error.isEmpty()) return error;
        r.writtenValue=Values::format(r,encoded);
        data+=char(0);data+=char(numberedWord?9:bit?3:4);append16(data,numberedWord?r.bytes:bit?1:r.bytes*8);
        data+=encoded;
    }
    r.wire=job(0,param,data);
    return {};
}
QByteArray Plc::s7Wire(const Request &r,quint16 ref)
{
    auto wire=r.wire;wire[11]=char(ref>>8);wire[12]=char(ref);
    return wire;
}
QString Plc::decodeS7(const Request &r,const QByteArray &f,quint16 ref,QString &value)
{
    auto error=ack(f,ref,r.write?5:4);
    if (!error.isEmpty()) return error;
    if (at16(f,13)!=2 || f[20]!=1 || f.size()<22) return "S7 响应项目无效";
    if (quint8(f[21])!=0xff) return QString("S7 项目错误 0x%1").arg(quint8(f[21]),2,16,QChar('0'));
    if (r.write) {
        if (f.size()!=22) return "无效的 S7 写入应答";
        value=r.writtenValue;return {};
    }
    if (f.size()<25) return "S7 数据不足";
    const quint8 transport=quint8(f[22]);
    const int size=at16(f,23);
    const int expected=transport==3 ? 1 : transport==4 || transport==5 ? r.bytes*8 : r.bytes;
    if ((r.bit && transport!=3) || (!r.bit && transport!=4 && transport!=5 && transport!=6 && transport!=7 && transport!=9)
        || size!=expected || f.size()!=25+r.bytes) return "S7 数据类型或长度不匹配";
    value=Values::format(r,f.mid(25));return {};
}
