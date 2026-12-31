#include "finsprotocol.h"
#include <QRegularExpression>
#include <QtEndian>

namespace {
// OMRON W421, sections 7-2 and 7-4. The TCP length starts with the command
// field and includes its error code, but not the "FINS" marker or length.
QString envelopeError(const QByteArray &frame,quint32 command)
{
    if (frame.size()<16 || frame.size()>2028 || !frame.startsWith("FINS")
        || qFromBigEndian<quint32>(frame.constData()+4)!=quint32(frame.size()-8))
        return "FINS/TCP 响应头或长度无效";
    const auto error=qFromBigEndian<quint32>(frame.constData()+12);
    if (error) return QString("FINS/TCP 错误 0x%1").arg(error,8,16,QChar('0'));
    if (qFromBigEndian<quint32>(frame.constData()+8)!=command) return "FINS/TCP 命令不匹配";
    return {};
}
}

QByteArray Plc::finsConnect()
{
    // Client node 0 requests automatic allocation by the Ethernet unit.
    return QByteArray::fromHex("46494e53 0000000c 00000000 00000000 00000000");
}

QString Plc::finsConfirm(const QByteArray &frame,quint8 &client,quint8 &server)
{
    const auto error=envelopeError(frame,1);
    if (!error.isEmpty()) return error;
    if (frame.size()!=24) return "FINS/TCP 节点分配响应长度无效";
    const auto source=qFromBigEndian<quint32>(frame.constData()+16);
    const auto target=qFromBigEndian<quint32>(frame.constData()+20);
    if (source<1 || source>254 || target<1 || target>254 || source==target)
        return "FINS/TCP 节点分配无效";
    client=quint8(source);
    server=quint8(target);
    return {};
}

QString Plc::prepareFins(const QVariantMap &row,const QString &order,bool write,const QString &input,Request &r)
{
    // OMRON W342, sections 5-2 and 5-3. CS/CJ/CP memory area codes.
    struct Area { int bitCode,words; };
    static const QHash<QString,Area> areas{
        {"D",{0x02,32768}}, {"CIO",{0x30,6144}}, {"W",{0x31,512}},
        {"H",{0x32,512}}, {"A",{0x33,960}}
    };
    static const QRegularExpression pattern(R"(^([A-Z]+)([0-9]{1,5})(?:\.([0-9]{1,2}))?$)");
    const auto match=pattern.match(row.value("address").toString().trimmed().toUpper());
    const QString prefix=match.captured(1);
    const auto area=areas.constFind(prefix);
    if (area==areas.cend()) return "FINS 地址示例：D100、CIO10.01、W0、H1.15、A448";
    const int word=match.captured(2).toInt();
    const bool bit=match.hasCaptured(3);
    const int index=match.captured(3).toInt();
    if (index>15) return "FINS 位号范围为 0–15";
    if (write && prefix=="A" && word<448) return "FINS 辅助区 A0–A447 只读";

    r=Request{};
    Values::configure(r,row,1);
    r.order=order;
    r.write=write;
    r.bit=bit;
    if (bit!=(r.kind=="Bool")) return "FINS 位地址与 Bool 类型需配套使用，例如 D100.00";
    // 2,000 FINS parameter bytes include the 6 request or 2 response bytes.
    if (r.bytes<1 || r.bytes>(write?1994:1998) || r.kind=="StringFp")
        return "FINS 变量类型或数据长度无效";
    const int count=(r.bytes+1)/2;
    if (word+count>area->words) return "FINS 地址或连续数据超出存储区范围";
    r.blockPrefix=prefix;
    r.byteOffset=word*2;
    r.bitIndex=bit ? index : -1;

    // Memory area read 01 01 / write 01 02. Bit commands always address
    // exactly one bit; they never write a replacement word.
    r.wire=QByteArray(8,'\0');
    r.wire[0]=1;
    r.wire[1]=write ? 2 : 1;
    r.wire[2]=char(area->bitCode | (bit ? 0 : 0x80));
    qToBigEndian(quint16(word),r.wire.data()+3);
    r.wire[5]=char(index);
    qToBigEndian(quint16(count),r.wire.data()+6);
    if (write) {
        QByteArray data;
        const auto error=Values::encode(r,input,data);
        if (!error.isEmpty()) return error;
        r.writtenValue=Values::format(r,data);
        r.wire+=data;
    }
    return {};
}

QByteArray Plc::finsWire(const Request &r,quint8 client,quint8 server,quint8 sid)
{
    // Same-network CPU unit 0. Bind the connection's negotiated node pair
    // and service ID only when the request reaches the head of the queue.
    auto frame=QByteArray::fromHex("46494e53 00000000 00000002 00000000 800002 000000 000000 00");
    frame[20]=char(server);
    frame[23]=char(client);
    frame[25]=char(sid);
    frame+=r.wire;
    qToBigEndian(quint32(frame.size()-8),frame.data()+4);
    return frame;
}

QString Plc::decodeFins(const Request &r,const QByteArray &frame,quint8 client,quint8 server,quint8 sid,QString &value,bool *refused)
{
    if (refused) *refused=false;
    const auto error=envelopeError(frame,2);
    if (!error.isEmpty()) return error;
    if (frame.size()<30 || (quint8(frame[16])&0xfe)!=0xc0 || frame[17]!=0)
        return "FINS 应答头无效";
    if (frame[19]!=0 || quint8(frame[20])!=client || frame[21]!=0
        || frame[22]!=0 || quint8(frame[23])!=server || frame[24]!=0)
        return "FINS 应答节点不匹配";
    if (quint8(frame[25])!=sid || frame[26]!=1 || frame[27]!=(r.write ? 2 : 1))
        return "FINS 应答序号或命令不匹配";
    const auto status=qFromBigEndian<quint16>(frame.constData()+28);
    if (status && refused) *refused=true;
    if (status) return QString("FINS 设备错误 0x%1").arg(status,4,16,QChar('0'));
    const int bytes=r.write ? 0 : r.bit ? 1 : ((r.bytes+1)&~1);
    if (frame.size()!=30+bytes) return "FINS 应答数据长度不匹配";
    if (r.bit && !r.write && quint8(frame[30])>1) return "FINS 位数据应为 0 或 1";
    value=r.write ? r.writtenValue : Values::format(r,frame.mid(30));
    return {};
}
