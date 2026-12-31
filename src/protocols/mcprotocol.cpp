#include "mcprotocol.h"
#include <QHash>
#include <QRegularExpression>
#include <QtEndian>
#include <algorithm>

namespace {
// MELSEC Communication Protocol Reference Manual SH(NA)-080008, §§5–8.
// QnA-compatible 3E binary, local station, control CPU, Q/L device codes.
struct McDevice {
    quint8 code;
    int radix;
    bool bit, readOnly=false;
};
const QHash<QString,McDevice> devices{
    {"D", {0xa8,10,false}}, {"W", {0xb4,16,false}}, {"R", {0xaf,10,false}},
    {"ZR",{0xb0,16,false}}, {"SD",{0xa9,10,false,true}},
    {"M", {0x90,10,true}},  {"L", {0x92,10,true}},  {"B", {0xa0,16,true}},
    {"X", {0x9c,16,true,true}}, {"Y",{0x9d,16,true}}, {"SM",{0x91,10,true,true}}
};
void swapWordBytes(QByteArray &data)
{
    for (qsizetype i=1;i<data.size();i+=2) std::swap(data[i-1],data[i]);
}
}

bool Plc::parseMcAddress(const QString &text,QString &prefix,int &index,bool &bit)
{
    static const QRegularExpression address(R"(^(ZR|SD|SM|[DWRMLBXY])([0-9A-F]+)$)");
    const auto match=address.match(text.trimmed().toUpper());
    if (!match.hasMatch()) return false;
    const auto area=match.captured(1);
    const auto device=devices.value(area);
    bool ok=false;
    const int number=match.captured(2).toInt(&ok,device.radix);
    if (!ok || number>0xffffff) return false;
    prefix=area;
    index=number;
    bit=device.bit;
    return true;
}

QString Plc::prepareMc(const QVariantMap &row,const QString &order,bool write,const QString &input,Request &r)
{
    r=Request{};
    QString prefix;
    int index;
    if (!parseMcAddress(row.value("address").toString(),prefix,index,r.bit))
        return "三菱 MC 地址无效，D/R/M/L/SD/SM 使用十进制，W/ZR/X/Y/B 使用十六进制";
    const auto device=devices.value(prefix);
    if (write && device.readOnly) return "此三菱 MC 地址只读";
    Values::configure(r,row,1);
    if (r.bit && r.kind!="Bool") return "三菱 MC 位地址需要 Bool 类型";
    if (!r.bit && r.kind=="Bool") return "三菱 MC 请为 Bool 指定独立位地址，例如 M0";
    if (r.bytes<1 || r.bytes>960*2 || r.kind=="StringFp") return "三菱 MC 变量类型无效或超过 960 字";
    const int count=(r.bytes+1)/2;
    if (index+count>0x1000000) return "三菱 MC 设备范围超出 24 位地址";
    r.write=write;
    r.order=order;
    if (!r.bit) {
        r.blockPrefix=prefix;
        r.byteOffset=index*2;
        // MC strings start in the low byte. Merged reads also use this format
        // after normalizing each register to the workbench's high-byte-first order.
        if (r.kind=="String") r.order=(order=="BADC" || order=="DCBA") ? "ABCD" : "BADC";
    }
    QByteArray data;
    if (write) {
        const auto error=Values::encode(r,input,data);
        if (!error.isEmpty()) return error;
        r.writtenValue=Values::format(r,data);
        if (r.bit) data[0]=char(data[0] ? 0x10 : 0); // One point occupies the high nibble.
        else swapWordBytes(data);
    }
    r.wire=QByteArray::fromHex("500000ffff0300");
    auto append16=[&](int n){r.wire+=char(n);r.wire+=char(n>>8);};
    append16(12+int(data.size()));
    append16(0x0010); // Monitoring timer, in 250 ms units.
    append16(write ? 0x1401 : 0x0401);
    append16(r.bit ? 1 : 0);
    append16(index);
    r.wire+=char(index>>16);
    r.wire+=char(device.code);
    append16(count);
    r.wire+=data;
    return {};
}

QString Plc::decodeMc(const Request &r,const QByteArray &frame,QString &value,bool *refused)
{
    if (refused) *refused=false;
    if (frame.size()<11 || !frame.startsWith(QByteArray::fromHex("d00000ffff0300")))
        return "三菱 MC 响应帧头或路由不匹配";
    const int length=qFromLittleEndian<quint16>(frame.constData()+7);
    if (frame.size()!=9+length) return "三菱 MC 响应长度错误";
    const int code=qFromLittleEndian<quint16>(frame.constData()+9);
    if (code && refused) *refused=true;
    if (code) return QString("三菱 MC 结束代码 0x%1").arg(QString::number(code,16).toUpper().rightJustified(4,'0'));
    const int expected=r.write ? 0 : r.bit ? 1 : ((r.bytes+1)&~1);
    if (length!=2+expected) return "三菱 MC 返回数据长度与请求不符";
    if (r.write) value=r.writtenValue;
    else if (r.bit) {
        if (frame[11]!=0 && frame[11]!=0x10) return "三菱 MC 位响应无效";
        value=frame[11] ? "ON" : "OFF";
    } else {
        auto data=frame.mid(11);
        swapWordBytes(data);
        value=Values::format(r,data);
    }
    return {};
}
