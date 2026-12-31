#include "workbenchruntime.h"
#include "modbuscodec.h"
#include "plcprotocol.h"
#include "mcprotocol.h"
#include "finsprotocol.h"
#include "opcuaclient.h"
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QNetworkProxy>
#include <QQueue>
#include <QRegularExpression>
#include <QSerialPort>
#include <QSerialPortInfo>
#include <QTcpSocket>
#include <QTimer>
#include <QUrl>
#include <QtEndian>
#include <optional>
#include <atomic>
#include <memory>

namespace {
constexpr int maxFrame = 1024 * 1024;
struct Pending {
    QString key;
    Modbus::Request request;
    Plc::Request plc;
    WorkbenchProtocolRequest extension;
    bool write=false;
    QElapsedTimer lastSample,queuedAt;
    int queueMs=0;
    std::shared_ptr<std::atomic_bool> lease;
};
struct RawSession {
    QString key;
    QByteArray rxStart, rxEnd, txStart, txEnd;
};
bool marker(const QString &text, QByteArray &out)
{
    if (text.startsWith("text:", Qt::CaseInsensitive)) {
        out = text.mid(5).toUtf8();
        return true;
    }
    return Modbus::parseHex(text, out);
}
bool rawMarkers(const QVariantMap &row,RawSession &session)
{
    const bool ok=marker(row.value("rxStart").toString(),session.rxStart) && marker(row.value("rxEnd").toString(),session.rxEnd)
               && marker(row.value("txStart").toString(),session.txStart) && marker(row.value("txEnd").toString(),session.txEnd);
    if (!row.value("split",true).toBool()){session.rxStart.clear();session.rxEnd.clear();}
    return ok;
}
quint16 word(const QByteArray &bytes, int at)
{
    return qFromBigEndian<quint16>(bytes.constData() + at);
}
}

// One physical serial port shared by every device configured on it (RS-485 multi-drop).
// Only the active link may have a telegram in flight; replies go to that link alone.
class SerialBus final : public QObject
{
public:
    SerialBus(WorkbenchRuntime *runtime, const QString &key, const QString &portName, const QString &signature)
        : QObject(runtime), owner(runtime), key(key), signature(signature), port(*runtime->m_serialPorts(portName,this))
    {
        gap.setSingleShot(true);
        gap.setTimerType(Qt::PreciseTimer);
    }
    bool acquire(DeviceLink *link);
    void release(DeviceLink *link);
    void detach(DeviceLink *link);
    void wake();
    WorkbenchRuntime *owner;
    QString key, signature;
    QSerialPort &port;
    QTimer gap;
    QElapsedTimer sinceRelease;
    int minimumFrameGap=0, lastRouteGap=0;
    QList<DeviceLink *> users, waiting;
    DeviceLink *active = nullptr;
    DeviceLink *rawOwner = nullptr; // Reserves the bus while earlier transactions drain.
};

class DeviceLink final : public QObject
{
public:
    DeviceLink(WorkbenchRuntime *runtime, const QString &id, const QVariantMap &config)
        : QObject(runtime), owner(runtime), id(id), config(config),
          protocol(config.value("protocol").toString().trimmed().toLower()),
          order(config.value("order",runtime->defaultByteOrder(protocol)).toString().trimmed().toUpper()),
          timeout(config.value("timeoutMs",2000).toInt())
    {
        timeout = qBound(100,timeout,60000);
        driver = owner->m_protocols.plugin(protocol);
        deadline.setSingleShot(true);
        gap.setSingleShot(true);
        gap.setTimerType(Qt::PreciseTimer);
        connect(&deadline, &QTimer::timeout, this, [this] {
            recordFrame(true,true);
            // Close single-flight protocol sessions on timeout so late replies cannot satisfy the next call.
            // Closing clears all outstanding work; the link is then retried.
            if (!online || mew() || mc() || fins() || ua || driver || !pending) { fail(online ? "通讯超时" : "连接或协商超时"); return; }
            if (!serialRecoveryKey.isEmpty()) {
                buffer.clear();
                owner->m_serialRecovery[{serialRecoveryKey,station}].required=true;
            }
            const QString reason = syncFunction ? QStringLiteral("串口重新同步超时，当前请求未发送") : QStringLiteral("通讯超时");
            if (++timeouts >= 3) { fail("连续 3 次超时 · " + reason); return; }
            finish({},reason,true);
        });
        connect(&gap, &QTimer::timeout, this, [this] { pump(); });
    }
    bool smart() const {return protocol=="siemens-s7-200smart";}
    bool s7() const {return smart() || protocol=="siemens-s7-1200";}
    bool mew() const {return protocol=="panasonic-mewtocol";}
    bool mc() const {return protocol=="mitsubishi-mc";}
    bool fins() const {return protocol=="omron-fins";}
    bool opcUa() const {return protocol=="opc-ua";}
    bool rawOnly() const {return protocol=="raw-tcp" || protocol=="raw-serial";}
    bool serialModbus() const {return protocol=="modbus-rtu" || protocol=="modbus-ascii";}
    bool claimRoute(const QString &medium,const QString &endpoint)
    {
        const QString stationKey=(mc() || fins() || opcUa()) ? QString() : s7() ? QString("%1/%2").arg(rack).arg(slot)
            : serialModbus() || mew() || protocol=="modbus-tcp" ? QString::number(station)
            : config.value("station").toString().trimmed();
        const QStringList key{protocol,medium,endpoint,stationKey};
        for (auto it=owner->m_routeKeys.cbegin();it!=owner->m_routeKeys.cend();++it) {
            if (it.key()!=id && it.value()==key) {
                const QString other=it.key();
                failConfig(QString("该端点和站号已由设备 %1 使用").arg(other));
                return false;
            }
        }
        owner->m_routeKeys.insert(id,key);
        return true;
    }
    void open()
    {
        const QString endpoint = config.value("endpoint").toString().trimmed();
        if (!owner->supportedProtocols().contains(protocol)) {
            failConfig("不支持的通讯协议：" + protocol);
            return;
        }
        const auto mode = config.value("bitWriteMode","fc22").toString();
        if (mode != "fc22" && (mode != "rmw" || (protocol != "modbus-tcp" && !serialModbus()))) {
            failConfig("无效的 Modbus 寄存器位写入方式");
            return;
        }
        readModifyWrite = mode == "rmw";
        const auto directStation=config.value("station").toString().trimmed();
        if ((mc() || fins() || opcUa()) && !directStation.isEmpty() && directStation!="—" && directStation!="1") {
            failConfig("该协议使用直连端点，不支持指定站号"); return;
        }
        if (!rawOnly()) {
            if (!QStringList{"ABCD","BADC","CDAB","DCBA"}.contains(order)) { failConfig("字节序无效"); return; }
        }
        if (!driver && (protocol.startsWith("modbus") || mew())) {
            bool ok;
            int configured = config.value("station",1).toInt(&ok);
            if (!ok || configured < 1 || configured > (mew() ? 99 : 247)) { failConfig("设备站号超出可用范围"); return; }
            station = quint8(configured);
        }
        static const QRegularExpression serialPortName(R"(^COM\d+(?:[\s·,]|$))",QRegularExpression::CaseInsensitiveOption);
        const QString transport=config.value("transport").toString().trimmed().toLower();
        const bool serialEndpoint=serialPortName.match(endpoint).hasMatch() || endpoint.startsWith("/dev/");
        const auto profile=owner->m_protocols.profile(protocol);
        const auto modes=profile.value("modes").toStringList();
        if (!transport.isEmpty() && !modes.contains(transport)) {
            failConfig("所选协议不支持此传输方式"); return;
        }
        const bool useTcp=!transport.isEmpty() ? transport=="tcp" : modes.size()==1 ? modes.contains("tcp") :
                          !serialEndpoint && (!profile.value("serialFirst").toBool() || endpoint.contains(':'));
        minIoInterval=qMax(0,config.value("minIoIntervalMs").toInt());
        if (!useTcp && !minIoInterval) minIoInterval=15;
        if (s7()) {
            bool rackOk,slotOk;
            rack=config.value("rack",0).toInt(&rackOk); slot=config.value("slot",profile.value("slot")).toInt(&slotOk);
            if (!rackOk || !slotOk || rack<0 || rack>7 || slot<0 || slot>31) { failConfig("S7 机架应为 0–7，槽位应为 0–31");return; }
        }
        if (useTcp) {
            const bool uaUrl=opcUa() && endpoint.startsWith("opc.tcp://",Qt::CaseInsensitive);
            QUrl address(uaUrl ? endpoint : (opcUa() ? "opc.tcp://" : "tcp://") + endpoint, QUrl::StrictMode);
            const int port = address.port(profile.value("port").toInt());
            if (!address.isValid() || address.host().isEmpty() || port < 1 || port > 65535
                || (!opcUa() && !address.path().isEmpty()) || address.hasQuery() || address.hasFragment() || !address.userInfo().isEmpty()) {
                failConfig("请填写有效的主机名或 IP 和端口"); return;
            }
            const QString tcpEndpoint=QStringLiteral("%1/%2").arg(address.host().toLower()).arg(port);
            if (!claimRoute("tcp",tcpEndpoint+(opcUa() ? address.path(QUrl::FullyEncoded) : QString()))) return;
            if (opcUa()) {
                address.setPort(port);
                ua=std::make_unique<OpcUaClient>();
                const auto error=ua->open(address.toEncoded(),timeout);
                if (!error.isEmpty()) { fail(error); return; }
                deadline.start(timeout);
                uaTimer.setTimerType(Qt::PreciseTimer);
                connect(&uaTimer,&QTimer::timeout,this,[this]{
                    bool activated=false;
                    OpcUaClient::Result result;
                    const auto error=ua->iterate(activated,result);
                    if (!error.isEmpty()) { fail(error);return; }
                    if (activated && !online) connected();
                    if (pending && result.complete) finish(result.value,result.error);
                    const int interval=online && !pending ? 50 : 4;
                    if (ua && uaTimer.interval()!=interval) uaTimer.setInterval(interval);
                });
                uaTimer.start(4);
                return;
            }
            if (serialModbus()) serialRecoveryKey="tcp/"+protocol+"/"+tcpEndpoint;
            tcp = new QTcpSocket(this);
            // Field devices use direct TCP even when the system proxy has LAN exceptions.
            tcp->setProxy(QNetworkProxy::NoProxy);
            io = tcp;
            connect(tcp,&QTcpSocket::connected,this,[this]{
                if (fins()) {
                    setupPhase=1;
                    deadline.start(timeout);
                    const auto hello=Plc::finsConnect();
                    if (tcp->write(hello)!=hello.size()) fail("发送 FINS/TCP 节点协商失败");
                    return;
                }
                if (!s7()) {connected();return;}
                setupPhase=1;
                deadline.start(timeout);
                const auto request=Plc::s7Connect(rack,slot,smart());
                if (tcp->write(request)!=request.size()) fail("发送 S7 COTP 协商失败");
            });
            connect(tcp,&QTcpSocket::disconnected,this,[this]{ fail("远端已断开连接"); });
            connect(tcp,&QTcpSocket::errorOccurred,this,[this]{ fail(tcp->errorString()); });
            watchIO();
            deadline.start(timeout);
            tcp->connectToHost(address.host(),quint16(port));
        } else {
            static const QRegularExpression params(R"(^([^\s·]+)(?:\s*[·, ]\s*(\d+)\s+([5-8])([NEOMS])(1(?:\.5)?|2))?$)",
                                                   QRegularExpression::CaseInsensitiveOption);
            const auto info = params.match(endpoint);
            if (!info.hasMatch()) { failConfig("串口格式示例：COM4 · 19200 8N1"); return; }
            const int baud = info.captured(2).isEmpty() ? 9600 : info.captured(2).toInt();
            const int bits = info.captured(3).isEmpty() ? profile.value("bits").toInt() : info.captured(3).toInt();
            if (baud <= 0 || (profile.value("fixedBits").toBool() && bits != profile.value("bits").toInt())) { failConfig("串口波特率或数据位无效"); return; }
            const QString parityCode = info.captured(4).isEmpty() ? QStringLiteral("N") : info.captured(4).toUpper();
            const QString stopCode = info.captured(5).isEmpty() ? QStringLiteral("1") : info.captured(5);
            const auto stopBits=stopCode=="2" ? QSerialPort::TwoStop : stopCode=="1.5" ? QSerialPort::OneAndHalfStop : QSerialPort::OneStop;
            const auto parity = QHash<QString,QSerialPort::Parity>{{"E",QSerialPort::EvenParity},{"O",QSerialPort::OddParity},
                {"M",QSerialPort::MarkParity},{"S",QSerialPort::SpaceParity}}.value(parityCode,QSerialPort::NoParity);
            const QString portName = info.captured(1);
            // Windows port names are case-insensitive; /dev paths are not.
            const QString key = portName.startsWith("COM",Qt::CaseInsensitive) ? portName.toUpper() : portName;
            if (!claimRoute("serial",key)) return;
            const QString signature = QString("%1 %2%3%4").arg(baud).arg(bits).arg(parityCode,stopCode);
            auto *shared = owner->m_buses.value(key);
            if (shared) {
                if (shared->signature != signature) {
                    failConfig(QString("%1 已由其他设备按 %2 打开，请使用相同的串口参数").arg(key,shared->signature));
                    return;
                }
            } else {
                shared = new SerialBus(owner,key,portName,signature);
                auto &port = shared->port;
                if (!port.setBaudRate(baud) || !port.setDataBits(QSerialPort::DataBits(bits)) || !port.setParity(parity)
                     || !port.setStopBits(stopBits)
                     || !port.open(QIODevice::ReadWrite)) {
                    const QString error = port.errorString();
                    delete shared;
                    fail(error);
                    return;
                }
                // 3.5 character times. Include start, parity and stop bits for this port.
                const int halfBits=2*(1+bits+(parity!=QSerialPort::NoParity)) + (stopCode=="2"?4:stopCode=="1.5"?3:2);
                shared->minimumFrameGap=qMax(2,int((1750LL*halfBits+baud-1)/baud));
                owner->m_buses.insert(key,shared);
                connect(&shared->gap,&QTimer::timeout,shared,[shared]{ shared->wake(); });
                connect(&port,&QIODevice::readyRead,shared,[shared]{
                    const auto data = shared->port.readAll();
                    if (shared->active) shared->active->receive(data);
                });
                connect(&port,&QIODevice::bytesWritten,shared,[shared](qint64 bytes){
                    if (shared->active) shared->active->wrote(bytes);
                });
                connect(&port,&QSerialPort::errorOccurred,shared,[shared](QSerialPort::SerialPortError error){
                    if (error == QSerialPort::NoError || error == QSerialPort::TimeoutError) return;
                    const QString message = shared->port.errorString();
                    for (auto *user : QList<DeviceLink *>(shared->users)) user->fail(message);
                });
            }
            shared->users.append(this);
            bus = shared;
            if (serialModbus()) serialRecoveryKey="serial/"+protocol+"/"+key;
            io = &shared->port;
            connected();
        }
    }
    void watchIO()
    {
        connect(io,&QIODevice::readyRead,this,[this]{ receive(io->readAll()); });
        connect(io,&QIODevice::bytesWritten,this,[this](qint64 bytes) { wrote(bytes); });
    }
    void wrote(qint64 bytes)
    {
        if (rawTxLeft <= 0) return;
        rawTxLeft -= bytes;
        if (rawTxLeft > 0) return;
        const int sent = rawTxSize;
        rawTxLeft = 0;
        rawTxSize = 0;
        deadline.stop();
        emit owner->rawSent(id,raw.key,sent,{});
        if (rawClosing) stopRawSession();
    }
    void activateRaw()
    {
        io->readAll();
        buffer.clear();
        raw=std::move(*rawWaiting);
        clearRawHistory();
        rawWaiting.reset();
        emit owner->rawStateChanged(id,raw.key,true,{});
    }
    void stopRawSession()
    {
        const QString key=raw.key;
        raw={};
        rawClosing=false;
        buffer.clear();
        io->readAll();
        if (bus) bus->rawOwner=nullptr;
        releaseTransaction();
        emit owner->rawStateChanged(id,key,false,{});
    }
    void connected()
    {
        deadline.stop();
        online = true;
        owner->m_attempts.insert(id,0);
        emit owner->deviceStateChanged(id,"online",{});
    }
    void fail(const QString &error)
    {
        owner->retire(this,"error",error);
    }
    // Errors the operator must fix in the device settings; retrying cannot help.
    void failConfig(const QString &error)
    {
        configError = true;
        fail(error);
    }
    void release(const QString &reason)
    {
        online = false;
        recordFrame(true);
        deadline.stop();
        gap.stop();
        uaTimer.stop();
        ua.reset();
        if (pending && !serialRecoveryKey.isEmpty())
            owner->m_serialRecovery[{serialRecoveryKey,station}].required=true;
        if (bus) {
            auto *shared = bus;
            bus = nullptr;
            io = nullptr;
            shared->detach(this);
        } else if (io) {
            QObject::disconnect(io,nullptr,this,nullptr);
            if (tcp) tcp->abort(); else io->close();
        }
        if (pending) {queue.prepend(std::move(*pending)); pending.reset();}
        while (!queue.isEmpty()) {
            const auto entry = queue.dequeue();
            emit owner->variableResult(id,entry.key,entry.write ? "write" : "read",{},reason);
        }
        if (!raw.key.isEmpty()) {
            if (rawTxLeft) emit owner->rawSent(id,raw.key,0,reason);
            emit owner->rawStateChanged(id,raw.key,false,reason);
        }
        if (rawWaiting) emit owner->rawStateChanged(id,rawWaiting->key,false,reason);
        rawWaiting.reset();
        raw = {}; rawClosing=false; rawTxLeft = 0; buffer.clear();
    }
    void pump()
    {
        if (!online || pending || gap.isActive()) return;
        if (queue.isEmpty()) {
            if (!bus && rawWaiting) activateRaw();
            return;
        }
        if (bus && !bus->acquire(this)) return;
        pending = queue.dequeue();
        pending->queueMs=pending->queuedAt.isValid()?int(pending->queuedAt.elapsed()):0;
        // RMW pre-reads also re-enter pump. A pulse reset has no operator lease.
        if (pending->lease && !pending->lease->load()) {
            finish({},"账号已改变，未写入");
            return;
        }
        if (pending->lastSample.isValid() && pending->lastSample.hasExpired(timeout)) {
            finish({},"读改写预读已过期，未写入");
            return;
        }
        if (ua) {
            frameClock.start();
            deadline.start(timeout);
            const auto error=ua->submit(pending->plc);
            if (!error.isEmpty()) {fail(error);return;}
            uaTimer.start(4);
            return;
        }
        ++transaction;
        syncFunction=0;
        if (!serialRecoveryKey.isEmpty()) {
            const auto recovery=owner->m_serialRecovery.value({serialRecoveryKey,station});
            if (recovery.required)
                syncFunction=recovery.useEventCounter ? Modbus::GetCommEventCounter : Modbus::ReportServerId;
        }
        const auto frame = driver ? pending->extension.wire : s7() ? Plc::s7Wire(pending->plc,transaction)
                                : fins() ? Plc::finsWire(pending->plc,finsClient,finsServer,quint8(transaction))
                                : (mew() || mc()) ? pending->plc.wire
                                : Modbus::adu(protocol,transaction,station,syncFunction
                                        ? QByteArray(1,char(syncFunction)) : pending->request.pdu);
        deadline.start(timeout);
        frameClock.start();
        if (io->write(frame) != frame.size()) fail("写入通讯通道失败");
    }
    QElapsedTimer frameClock;
    void recordFrame(bool failed, bool timedOut=false)
    {
        if (!frameClock.isValid() || !pending) return;
        int registers=0;
        const auto &pdu=pending->request.pdu;
        if (!syncFunction && pdu.size()==5 && (pdu.at(0)==3 || pdu.at(0)==4))
            registers=qFromBigEndian<quint16>(pdu.constData()+3);
        if (!pending->write && (mew() || mc() || fins()) && !pending->plc.bit) registers=(pending->plc.bytes+1)/2;
        const int micros=int(frameClock.nsecsElapsed()/1000);
        frameClock.invalidate();
        owner->m_traffic[id].record(micros,failed,timedOut,registers,pending->queueMs);
    }
    void releaseTransaction()
    {
        if (bus) bus->release(this);
        else if (minIoInterval) gap.start(minIoInterval);
    }
    void finish(const QString &value, const QString &error, bool timedOut = false)
    {
        deadline.stop();
        recordFrame(!error.isEmpty(),timedOut);
        if (!timedOut) timeouts = 0;
        syncFunction = 0;
        const auto done = std::move(*pending);
        pending.reset();
        releaseTransaction();
        emit owner->variableResult(id,done.key,done.write ? "write" : "read",value,error);
        QTimer::singleShot(0,this,[this]{pump();});
    }
    void dispatch(quint8 unit, const QByteArray &pdu)
    {
        if (!pending || unit != station) return;
        QString value;
        bool more = false;
        const auto error = Modbus::advance(pending->request,pdu,value,more);
        if (more) {
            // Reserve the head of this route until the complete read/compare/write
            // finishes. Each frame still gets a fresh transaction ID and I/O gap.
            deadline.stop();
            timeouts = 0;
            recordFrame(false);
            pending->lastSample.start();
            pending->queuedAt.start();
            queue.prepend(std::move(*pending));
            pending.reset();
            releaseTransaction();
            QTimer::singleShot(0,this,[this]{pump();});
            return;
        }
        // A pre-existing high bit does not belong to our pulse. Never clear it.
        if (error.isEmpty() && pending->request.bitStep == Modbus::Request::BitStep::Compare
            && value=="ON" && pending->key.startsWith("pulse/")) {
            finish({},"读改写冲突，脉冲位已置位，未写入");
            return;
        }
        finish(error.isEmpty()?value:QString{},error);
    }
    void receiveDirectPlc()
    {
        // MC 3E has no transaction ID. Never carry even a partial unsolicited
        // header into a later request. FINS can also send confirmation frames.
        const int header=mc() ? 9 : 8;
        while (!buffer.isEmpty()) {
            if (mc() && !pending) {fail("收到意外的 MC 应答");return;}
            if (buffer.size()<header) return;
            if (mc() ? !buffer.startsWith(QByteArray::fromHex("d000")) : !buffer.startsWith("FINS")) {
                fail("无效的 PLC 应答帧头");return;
            }
            const quint32 size=mc() ? qFromLittleEndian<quint16>(buffer.constData()+7)
                                    : qFromBigEndian<quint32>(buffer.constData()+4);
            if (size<(mc() ? 2u : 8u) || size>(mc() ? 65535u : 2020u)) {fail("PLC 应答长度无效");return;}
            const int length=header+int(size);
            if (buffer.size()<length) return;
            if (mc() && buffer.size()!=length) {fail("MC 应答包含多余报文");return;}
            const auto frame=buffer.first(length);
            buffer.remove(0,length);
            if (setupPhase) {
                const auto error=Plc::finsConfirm(frame,finsClient,finsServer);
                if (!error.isEmpty()) {fail(error);return;}
                setupPhase=0;
                connected();
                continue;
            }
            if (fins() && frame.size()==16 && qFromBigEndian<quint32>(frame.constData()+8)==6 &&
                qFromBigEndian<quint32>(frame.constData()+12)==0) continue;
            if (!pending) {fail("收到意外的 FINS 应答");return;}
            QString value;
            bool refused=false;
            auto error=mc() ? Plc::decodeMc(pending->plc,frame,value,&refused)
                            : Plc::decodeFins(pending->plc,frame,finsClient,finsServer,quint8(transaction),value,&refused);
            if (!error.isEmpty() && !refused) {fail(error);return;}
            if (refused && pending->write && pending->key.startsWith("pulse/")) error+="，未写入";
            finish(value,error);
        }
    }
    void receive(const QByteArray &chunk)
    {
        if ((!online && !setupPhase) || chunk.isEmpty()) return;
        if (!raw.key.isEmpty()) { receiveRaw(chunk); return; }
        if (rawOnly()) return;
        buffer += chunk;
        if (buffer.size() > maxFrame) { fail("接收缓冲区超过上限"); return; }
        if (driver) {
            if (!pending) { buffer.clear(); return; }
            QString value,error;
            if (driver->takeResponse(pending->extension.context,buffer,value,error)) finish(value,error);
        } else if (mc() || fins()) {
            receiveDirectPlc();
        } else if (s7()) {
            while (buffer.size()>=4) {
                const int length=word(buffer,2);
                if (word(buffer,0)!=0x0300 || length<7 || length>4096) {fail("无效的 S7 TPKT 帧头");return;}
                if (buffer.size()<length) return;
                auto frame=buffer.first(length);buffer.remove(0,length);
                if (setupPhase==1) {
                    auto error=Plc::s7Confirm(frame);
                    if (!error.isEmpty()) {fail(error);return;}
                    setupPhase=2;
                    const auto setup=Plc::s7Setup(++transaction);
                    deadline.start(timeout);
                    if (tcp->write(setup)!=setup.size()) {fail("发送 S7 参数协商失败");return;}
                } else if (setupPhase==2) {
                    auto error=Plc::s7NegotiatedSize(frame,transaction,pduSize);
                    if (!error.isEmpty()) {fail(error);return;}
                    setupPhase=0;connected();
                } else if (pending && frame.size()>=13 && word(frame,11)==transaction) {
                    QString value;
                    const auto error=Plc::decodeS7(pending->plc,frame,transaction,value);
                    finish(value,error);
                }
            }
        } else if (mew()) {
            while (true) {
                const int end=buffer.indexOf('\r');
                if (end<0) return;
                auto frame=buffer.left(end);buffer.remove(0,end+1);
                if (frame.startsWith('\n')) frame.remove(0,1);
                if (!pending) continue;
                QString value;
                const auto error=Plc::decodeMew(pending->plc,frame,value);
                finish(value,error);
            }
        } else if (protocol=="modbus-tcp") {
            while (buffer.size() >= 7) {
                const auto len = word(buffer,4);
                if (word(buffer,2) != 0 || len < 2 || len > 254) {fail("无效的 Modbus TCP 帧头");return;}
                if (buffer.size() < len + 6) break;
                auto frame = buffer.first(len + 6); buffer.remove(0,len + 6);
                if (word(frame,0) == transaction) dispatch(quint8(frame[6]),frame.mid(7));
            }
        } else if (pending && syncFunction) {
            // A later read-only diagnostic reply bounds older responses on an ordered serial link.
            // Alternate functions so a delayed retry from the last recovery cannot complete this one.
            QByteArray reply;
            do {
                reply=Modbus::takeSerialResponse(protocol,station,syncFunction,buffer);
                if (reply.isEmpty()) return;
            } while (!Modbus::isRecoveryResponse(syncFunction,reply));
            const auto key=qMakePair(serialRecoveryKey,station);
            if (syncFunction==Modbus::ReportServerId) owner->m_serialRecovery[key]={false,true};
            else owner->m_serialRecovery.remove(key);
            deadline.stop();
            buffer.clear();
            recordFrame(false);
            syncFunction=0;
            pending->queuedAt.start();
            queue.prepend(std::move(*pending));
            pending.reset();
            releaseTransaction();
            pump();
        } else if (pending) {
            const auto pdu=Modbus::takeSerialResponse(protocol,station,quint8(pending->request.pdu[0]),buffer);
            if (!pdu.isEmpty()) {
                buffer.clear();
                dispatch(station,pdu);
            }
        } else buffer.clear();
    }
    void clearRawHistory()
    {
        rawHistory.clear();lastChunkSize=0;historyTruncated=false;buffer.clear();
    }
    void receiveRaw(const QByteArray &chunk)
    {
        constexpr int historyLimit=65536;
        rawHistory.append(chunk);lastChunkSize=chunk.size();
        if(rawHistory.size()>historyLimit){rawHistory.remove(0,rawHistory.size()-historyLimit);historyTruncated=true;}
        emit owner->rawBytesReceived(id,raw.key,chunk.size());
        parseRaw(chunk,nullptr);
    }
    void parseRaw(const QByteArray &chunk,QVariantMap *preview)
    {
        auto publish = [this,preview](const QByteArray &body,const QByteArray &frame) {
            const QString text=QString::fromUtf8(body), hex=QString::fromLatin1(frame.toHex(' ').toUpper());
            if(preview){preview->insert("text",text);preview->insert("hex",hex);}
            // Count the body before UTF-8 decoding. HEX includes framing bytes.
            else emit owner->rawFrame(id,raw.key,text,hex,int(body.size()));
        };
        if (raw.rxStart.isEmpty() && raw.rxEnd.isEmpty()) { if(!chunk.isEmpty())publish(chunk,chunk); return; }
        buffer += chunk;
        while (!buffer.isEmpty()) {
            if (!raw.rxStart.isEmpty()) {
                const auto start = buffer.indexOf(raw.rxStart);
                if (start < 0) {
                    buffer = buffer.right(qMin(buffer.size(),raw.rxStart.size()-1));
                    return;
                }
                buffer.remove(0,start);
            }
            const auto mark = raw.rxEnd.isEmpty() ? raw.rxStart : raw.rxEnd;
            const auto end = buffer.indexOf(mark,raw.rxStart.size());
            if (end < 0) break;
            auto body = buffer.mid(raw.rxStart.size(),end-raw.rxStart.size());
            auto frame=buffer.first(end+raw.rxEnd.size());
            buffer.remove(0,end+raw.rxEnd.size());
            publish(body,frame);
        }
        if (buffer.size() > maxFrame) fail("自由协议单帧超过 1 MiB");
    }
    WorkbenchRuntime *owner;
    QString id;
    QVariantMap config;
    QString protocol,order,serialRecoveryKey;
    WorkbenchProtocolPlugin *driver = nullptr;
    QTcpSocket *tcp = nullptr;
    SerialBus *bus = nullptr;
    QIODevice *io = nullptr;
    bool online = false;
    quint8 syncFunction = 0;
    bool configError = false;
    int timeouts = 0;
    quint8 station = 1;
    quint16 transaction = 0;
    int timeout;
    int minIoInterval=0;
    bool readModifyWrite=false;
    int setupPhase=0, rack=0, slot=1, pduSize=0;
    quint8 finsClient=0,finsServer=0;
    std::unique_ptr<OpcUaClient> ua;
    QTimer deadline,gap,uaTimer;
    QByteArray buffer;
    QQueue<Pending> queue;
    std::optional<Pending> pending;
    RawSession raw;
    QByteArray rawHistory;
    qsizetype lastChunkSize=0;
    bool historyTruncated=false;
    std::optional<RawSession> rawWaiting;
    bool rawClosing=false;
    qint64 rawTxLeft = 0;
    int rawTxSize = 0;
};

WorkbenchRuntime::WorkbenchRuntime(QObject *parent, SerialPortFactory serialPorts)
    : QObject(parent), m_protocols(QCoreApplication::applicationDirPath()+"/plugins"), m_serialPorts(std::move(serialPorts))
{
    auto *stats=new QTimer(this);
    connect(stats,&QTimer::timeout,this,[this] {
        QVariantMap data;
        for (auto it=m_traffic.begin(); it!=m_traffic.end();) {
            if (!m_wanted.contains(it.key())) { it=m_traffic.erase(it); continue; }
            const auto values=it.value().snapshot();
            if (!values.isEmpty()) data.insert(it.key(),values);
            ++it;
        }
        emit trafficUpdated(data);
    });
    stats->start(1000);
    if (!m_serialPorts) m_serialPorts=[](const QString &name,QObject *owner){ return new QSerialPort(name,owner); };
}
bool SerialBus::acquire(DeviceLink *link)
{
    if (active==link) return true;
    if (!active && !gap.isActive()) {
        const int interval=qMax(minimumFrameGap,qMax(lastRouteGap,link->minIoInterval));
        const qint64 remaining=sinceRelease.isValid()?interval-sinceRelease.elapsed():0;
        if (remaining<=0) {
            active=link;
            waiting.removeAll(link);
            return true;
        }
        gap.start(int(remaining));
    }
    if (!waiting.contains(link)) waiting.append(link);
    return false;
}
void SerialBus::release(DeviceLink *link)
{
    if (active!=link) return;
    active=nullptr;
    lastRouteGap=link->minIoInterval;
    sinceRelease.start();
    gap.start(qMax(minimumFrameGap,lastRouteGap));
}
void SerialBus::detach(DeviceLink *link)
{
    if (rawOwner==link) rawOwner=nullptr;
    users.removeAll(link);
    waiting.removeAll(link);
    if (active == link) release(link);
    if (!users.isEmpty()) return;
    QObject::disconnect(&port,nullptr,this,nullptr);
    gap.stop();
    port.close();
    owner->m_buses.remove(key);
    deleteLater();
}
void SerialBus::wake()
{
    // Round-robin: every waiting link gets one telegram before anyone gets a second.
    while (!active && !gap.isActive() && !waiting.isEmpty()) waiting.takeFirst()->pump();
    if (active || gap.isActive() || !rawOwner || !rawOwner->rawWaiting) return;
    for (const auto *user:std::as_const(users))
        if (user->pending || !user->queue.isEmpty()) return;
    if (acquire(rawOwner)) rawOwner->activateRaw();
}
QStringList WorkbenchRuntime::supportedProtocols() const
{
    return ProtocolCatalog::builtins()+m_protocols.ids();
}
QStringList WorkbenchRuntime::protocolTransports(const QString &protocol) const
{
    return m_protocols.profile(protocol).value("modes").toStringList();
}
QString WorkbenchRuntime::defaultByteOrder(const QString &protocol) const
{
    return m_protocols.profile(protocol).value("order","ABCD").toString();
}
QVariantMap WorkbenchRuntime::describeAddress(const QString &protocol,const QString &address) const
{
    return addressHint(protocol,address);
}
QVariantMap WorkbenchRuntime::addressHint(const QString &protocol,const QString &address)
{
    if(protocol=="modbus-tcp" || protocol=="modbus-rtu" || protocol=="modbus-ascii")return Modbus::describeAddress(address);
    if(protocol=="mitsubishi-mc")return {{"text","MC 3E 二进制，字地址 D100、W10，位地址 M0、X10。"}};
    if(protocol=="omron-fins")return {{"text","FINS/TCP 字地址 D100、CIO0，位地址 D100.02、W0.01。"}};
    if(protocol=="opc-ua")return {{"text","NodeId 示例 ns=2;s=Temperature、ns=2;i=1001。变量类型需与节点一致。"}};
    if(protocol=="panasonic-mewtocol")return {{"text","触点示例 R10A、X0。字区示例 DT0、WR15。"}};
    if(protocol.startsWith("siemens-s7-"))return {{"text",protocol=="siemens-s7-200smart"?"V 区示例 VB0、VW2、VD4、V7.3。":"地址示例 DB1.DBW2、DB1.DBX0.1、MW10。"}};
    return {};
}
WorkbenchRuntime::~WorkbenchRuntime()
{
    // The QML engine is already gone. Close transports before deleting their signal receivers.
    for (auto *bus : std::as_const(m_buses)) QObject::disconnect(&bus->port,nullptr,bus,nullptr);
    for (auto *link : std::as_const(m_devices)) {
        if (link->io && !link->bus) QObject::disconnect(link->io,nullptr,link,nullptr);
        delete link;
    }
}
void WorkbenchRuntime::retire(DeviceLink *link,const QString &state,const QString &message)
{
    if (m_devices.value(link->id) != link) return;
    const QString id = link->id;
    m_devices.remove(id);
    link->release(message.isEmpty() ? "设备已断开" : message);
    link->deleteLater();
    const bool retry = state == "error" && !link->configError && m_wanted.contains(id)
                       && m_wanted.value(id).value("autoReconnect",true).toBool();
    if (!retry) {
        m_routeKeys.remove(id);
        if (state == "error") m_wanted.remove(id);
        emit deviceStateChanged(id,state,message);
        return;
    }
    // 5 s, 10 s, 20 s, 40 s, then every 60 s until it is back or the operator disconnects.
    const int attempt = m_attempts.value(id);
    m_attempts.insert(id,attempt + 1);
    const qint64 base = qBound(100,m_wanted.value(id).value("reconnectMs",5000).toInt(),60000);
    const int delay = int(qMin<qint64>(base << qMin(attempt,4),qMax<qint64>(base,60000)));
    auto *timer = m_retryTimers.value(id);
    if (!timer) {
        timer = new QTimer(this);
        timer->setSingleShot(true);
        connect(timer,&QTimer::timeout,this,[this,id]{
            if (m_wanted.contains(id) && !m_devices.contains(id)) startLink(id,m_wanted.value(id));
        });
        m_retryTimers.insert(id,timer);
    }
    timer->start(delay);
    const QString wait = delay >= 1000 ? QString::number((delay + 999) / 1000) + " 秒" : QString::number(delay) + " 毫秒";
    emit deviceStateChanged(id,"reconnecting",(message.isEmpty() ? QString("连接中断") : message) + " · " + wait + "后自动重连");
}
void WorkbenchRuntime::cancelRetry(const QString &id)
{
    if (auto *timer = m_retryTimers.take(id)) { timer->stop(); timer->deleteLater(); }
    m_attempts.remove(id);
}
void WorkbenchRuntime::startLink(const QString &id,const QVariantMap &device)
{
    if (auto *old = m_devices.value(id)) retire(old,"offline",{});
    auto *link = new DeviceLink(this,id,device);
    m_devices.insert(id,link);
    emit deviceStateChanged(id,"connecting",{});
    link->open();
}
void WorkbenchRuntime::connectDevice(const QString &id,const QVariantMap &device)
{
    QTimer::singleShot(0,this,[this,id,device]{
        cancelRetry(id);
        m_routeKeys.remove(id);
        m_traffic.remove(id);
        m_wanted.insert(id,device);
        startLink(id,device);
    });
}
void WorkbenchRuntime::disconnectDevice(const QString &id)
{
    QTimer::singleShot(0,this,[this,id]{
        m_wanted.remove(id);
        m_routeKeys.remove(id);
        cancelRetry(id);
        if (auto *link = m_devices.value(id)) retire(link,"offline",{});
        else emit deviceStateChanged(id,"offline",{});
    });
}
void WorkbenchRuntime::disconnectAll()
{
    QTimer::singleShot(0,this,[this]{
        const auto waiting = m_wanted.keys();
        m_wanted.clear();
        m_routeKeys.clear();
        for (const auto &id : waiting) {
            cancelRetry(id);
            if (!m_devices.contains(id)) emit deviceStateChanged(id,"offline",{});
        }
        const auto links = m_devices.values();
        for (auto *link : links) retire(link,"offline",{});
    });
}
void WorkbenchRuntime::enqueue(const QString &id,const QString &key,const QVariantMap &row,bool write,const QString &input)
{
    auto *link = m_devices.value(id);
    QString error;
    Pending entry;entry.key=key;entry.write=write;
    if (write) entry.lease=row.value("_lease").value<std::shared_ptr<std::atomic_bool>>();
    if (!link || !link->online) error = "设备未连接";
    else if (rawOwnsTransport(id)) error = "自由协议占用通讯通道，常规读写已暂停";
    else if (link->rawOnly()) error = "此设备只支持自由协议收发";
    else if ((write && row.value("access").toString()=="RO") || (!write && row.value("access").toString()=="WO"))
        error = write ? "此变量只读" : "此变量只写";
    else if (link->queue.size() >= 256) error = "通讯请求队列已满";
    else if (link->driver) {
        auto point=row;
        point.remove("_lease");
        entry.extension=link->driver->request(link->config,point,write,input,++m_pluginTransaction);
        error=entry.extension.error;
        if (error.isEmpty() && (entry.extension.wire.isEmpty() || entry.extension.wire.size()>maxFrame))
            error=QStringLiteral("协议插件生成了空报文或报文超长");
    }
    else if (link->mc()) error=Plc::prepareMc(row,link->order,write,input,entry.plc);
    else if (link->fins()) error=Plc::prepareFins(row,link->order,write,input,entry.plc);
    else if (link->opcUa()) error=OpcUaClient::prepare(row,write,input,entry.plc);
    else if (link->s7()) error=Plc::prepareS7(row,link->order,write,input,link->pduSize,entry.plc);
    else if (link->mew()) error=Plc::prepareMew(row,link->station,link->order,write,input,entry.plc);
    else error = Modbus::prepare(row,link->order,write,input,entry.request,link->readModifyWrite);
    if (!error.isEmpty()) {
        if (write && key.startsWith("pulse/") && !error.contains("未写入")) error+="，未写入";
        emit variableResult(id,key,write ? "write" : "read",{},error);return;
    }
    entry.queuedAt.start();
    link->queue.enqueue(std::move(entry));
    link->pump();
}
void WorkbenchRuntime::readVariable(const QString &id,const QString &key,const QVariantMap &row)
{
    QTimer::singleShot(0,this,[this,id,key,row]{enqueue(id,key,row,false,{});});
}
void WorkbenchRuntime::writeVariable(const QString &id,const QString &key,const QVariantMap &row,const QString &input)
{
    QTimer::singleShot(0,this,[this,id,key,row,input]{enqueue(id,key,row,true,input);});
}
bool WorkbenchRuntime::rawOwnsTransport(const QString &id) const
{
    const auto *link=m_devices.value(id);
    return link && (link->rawWaiting || !link->raw.key.isEmpty() || (link->bus && link->bus->rawOwner));
}
bool WorkbenchRuntime::sharesTransport(const QString &firstId,const QString &secondId) const
{
    const auto *first=m_devices.value(firstId), *second=m_devices.value(secondId);
    return first && second && (first==second || (first->bus && first->bus==second->bus));
}
void WorkbenchRuntime::startRaw(const QString &id,const QString &key,const QVariantMap &row)
{
    QTimer::singleShot(0,this,[this,id,key,row]{
        auto *link = m_devices.value(id);
        RawSession session; session.key = key;
        QString error;
        if (!link || !link->online) error = "设备未连接";
        else if (link->opcUa() || link->mc() || link->fins())
            error="此设备使用独立协议会话，收发原始报文请使用自由协议 TCP 设备";
        else if (key.isEmpty()) error = "自由协议变量缺少标识";
        else if (rawOwnsTransport(id)) error = "通讯通道已被自由协议占用";
        else if (!rawMarkers(row,session))
            error = "分隔符使用 HEX 字节或 text:文本";
        if (!error.isEmpty()) { emit rawStateChanged(id,key,false,error); return; }
        link->rawWaiting=std::move(session);
        if (link->bus) {
            link->bus->rawOwner=link;
            link->bus->wake();
        } else link->pump();
    });
}
QVariantMap WorkbenchRuntime::updateRawOptions(const QString &id,const QString &key,const QVariantMap &options)
{
    auto *link=m_devices.value(id);
    if(!link || key.isEmpty())return {};
    RawSession next;next.key=key;
    if(!rawMarkers(options,next))return {{"error","分隔符使用 HEX 字节或 text:文本"}};
    if(link->rawWaiting && link->rawWaiting->key==key){link->rawWaiting=std::move(next);return {};}
    if(link->raw.key!=key)return {};
    const bool reframe=next.rxStart!=link->raw.rxStart || next.rxEnd!=link->raw.rxEnd;
    link->raw=std::move(next);
    QVariantMap result;
    if(reframe) {
        link->buffer.clear();
        auto history=link->rawHistory;
        if(link->raw.rxStart.isEmpty() && link->raw.rxEnd.isEmpty())history=history.right(link->lastChunkSize);
        else if(link->historyTruncated && link->raw.rxStart.isEmpty()){
            const auto first=history.indexOf(link->raw.rxEnd);
            history=first<0 ? QByteArray{} : history.mid(first+link->raw.rxEnd.size());
        }
        link->parseRaw(history,&result);
    }
    return result;
}
void WorkbenchRuntime::clearRawDisplay(const QString &id,const QString &key)
{
    auto *link=m_devices.value(id);
    if(link && !key.isEmpty() && link->raw.key==key)link->clearRawHistory();
}
void WorkbenchRuntime::stopRaw(const QString &id,const QString &key)
{
    QTimer::singleShot(0,this,[this,id,key]{
        auto *link = m_devices.value(id);
        if (link && link->rawWaiting && link->rawWaiting->key==key) {
            link->rawWaiting.reset();
            if (link->bus) link->bus->rawOwner=nullptr;
            emit rawStateChanged(id,key,false,{});
        } else if (link && link->raw.key == key && !key.isEmpty()) {
            if (link->rawTxLeft) link->rawClosing=true;
            else link->stopRawSession();
        } else emit rawStateChanged(id,key,false,{});
    });
}
void WorkbenchRuntime::sendRaw(const QString &id,const QString &key,const QString &payload,bool hex)
{
    QTimer::singleShot(0,this,[this,id,key,payload,hex]{
        auto *link = m_devices.value(id);
        QByteArray frame;
        QString error;
        if (!link || !link->online || key.isEmpty() || link->raw.key != key) error = "自由协议收发尚未开始";
        else if (link->rawTxLeft) error = "上一条报文尚未发送完成";
        else if (hex && !Modbus::parseHex(payload,frame)) error = "HEX 应为完整字节";
        else {
            if (!hex) frame = payload.toUtf8();
            frame = link->raw.txStart + frame + link->raw.txEnd;
            if (frame.isEmpty() || frame.size() > maxFrame) error = "报文应为 1 字节至 1 MiB";
        }
        if (!error.isEmpty()) {emit rawSent(id,key,0,error);return;}
        // An arbitrary terminal write may be a Modbus query for any slave. Its late answer
        // must not become the first normal read after capture stops (or is disconnected).
        if (link->bus) {
            for (const auto *station : std::as_const(link->bus->users))
                if (station->serialModbus())
                    m_serialRecovery[{station->serialRecoveryKey,station->station}].required=true;
        } else if (link->serialModbus()) {
            m_serialRecovery[{link->serialRecoveryKey,link->station}].required=true;
        }
        link->rawTxSize = int(frame.size()); link->rawTxLeft = frame.size();
        link->deadline.start(link->timeout);
        if (link->io->write(frame) != frame.size()) link->fail("发送自由协议报文失败");
    });
}
QStringList WorkbenchRuntime::availableSerialPorts() const
{
    QStringList ports;
    for (const auto &port : QSerialPortInfo::availablePorts()) ports << port.portName();
    return ports;
}
