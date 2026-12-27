#include "plcprotocol.h"
#include <QRegularExpression>

namespace {
QByteArray decimal(int number,int width)
{
    return QByteArray::number(number).rightJustified(width,'0');
}
QByteArray bcc(QByteArrayView line)
{
    quint8 value = 0;
    for (char ch:line) value ^= quint8(ch);
    return QByteArray(1,char(value)).toHex().toUpper();
}
void swapWordBytes(QByteArray &data)
{
    for (int i=1;i<data.size();i+=2) std::swap(data[i-1],data[i]);
}
}
QString Plc::prepareMew(const QVariantMap &row,int station,const QString &order,bool write,const QString &input,Request &r)
{
    const QString address = row.value("address").toString().trimmed().toUpper();
    static const QRegularExpression words("^(DT|LD|FL|SV|EV|W[XYRL])([0-9]+)$");
    static const QRegularExpression bits("^([XYRL])([0-9]{0,3})([0-9A-F])$");
    static const QRegularExpression dotted("^([XYRL])([0-9]{1,3})\\.([0-9A-F]|1[0-5])$");
    static const QRegularExpression numbered("^([TC])([0-9]{1,4})$");
    const auto word=words.match(address), bit=bits.match(address), dot=dotted.match(address), point=numbered.match(address);
    if (!word.hasMatch() && !bit.hasMatch() && !dot.hasMatch() && !point.hasMatch()) return "无效的松下字区或触点地址";
    Values::configure(r,row);
    r.write=write; r.order=order; r.bit=!word.hasMatch();
    const int count=(r.bytes+1)/2;
    if (r.bytes<=0 || count>(write ? 24 : 27)) return "变量类型或长度超出 MEWTOCOL 普通帧范围";
    if (r.bit && r.kind!="Bool") return "触点地址需要 Bool 类型";
    if (write && (address.startsWith('X') || address.startsWith("WX") || point.hasMatch())) return "此松下地址只读";
    QByteArray data;
    if (write) {
        auto error=Values::encode(r,input,data);
        if (!error.isEmpty()) return error;
        r.writtenValue=Values::format(r,data);
        swapWordBytes(data);
    }
    QByteArray code,argument;
    const char rw=write ? 'W' : 'R';
    if (word.hasMatch()) {
        bool ok=false; const uint offset=word.captured(2).toUInt(&ok);
        const QString name=word.captured(1);
        const bool registerArea=!name.startsWith('W');
        const int width=registerArea ? 5 : 4;
        if (!ok || offset>uint((registerArea ? 100000 : 10000)-count)) return "松下地址范围越界";
        r.blockPrefix=name;
        r.byteOffset=int(offset)*2;
        code=QByteArray(1,rw)+(registerArea ? "D" : "CC");
        static const QHash<QString,QByteArray> codes{{"DT","D"},{"LD","L"},{"FL","F"},{"SV","S"},{"EV","K"}};
        const QByteArray area=registerArea ? codes.value(name) : name.right(1).toLatin1();
        argument=area+decimal(offset,width)+decimal(offset+count-1,width);
        if (write) argument+=data.toHex().toUpper();
    } else {
        code=QByteArray(1,rw)+"CS";
        if (point.hasMatch()) argument=point.captured(1).toLatin1()+decimal(point.captured(2).toInt(),4);
        else {
            auto match=dot.hasMatch() ? dot : bit;
            QString suffix=match.captured(3);
            if (suffix.size()==2) suffix=QString::number(suffix.toInt(),16).toUpper();
            argument=match.captured(1).toLatin1()+decimal(match.captured(2).toInt(),3)+suffix.toLatin1();
        }
        if (write) argument+=r.writtenValue=="ON" ? '1' : '0';
    }
    const QByteArray prefix="%"+decimal(station,2);
    const QByteArray body=prefix+"#"+code+argument;
    r.wire=body+bcc(body)+"\r";
    r.responseTag=prefix+"$"+code.left(2);
    return {};
}
QString Plc::decodeMew(const Request &r,const QByteArray &line,QString &value)
{
    if (line.size()<7 || !line.startsWith(r.responseTag.first(3))) return "松下响应站号不匹配";
    const QByteArray payload=line.chopped(2);
    const auto check=line.right(2).toUpper();
    if (check!="**" && check!="!!" && check!=bcc(payload)) return "松下响应 BCC 校验错误";
    if (payload[3]=='!') return "松下设备错误 "+QString::fromLatin1(payload.mid(4));
    if (!payload.startsWith(r.responseTag)) return "松下响应命令不匹配";
    const QByteArray body=payload.mid(r.responseTag.size());
    if (r.write) {
        if (!body.isEmpty()) return "无效的松下写入应答";
        value=r.writtenValue;
    } else if (r.bit) {
        if (body!="0" && body!="1") return "无效的松下触点响应";
        value=body=="1" ? "ON" : "OFF";
    } else {
        QByteArray data;
        if (!Values::parseHex(QString::fromLatin1(body),data) || data.size()!=((r.bytes+1)&~1)) return "松下响应数据长度或格式错误";
        swapWordBytes(data);
        value=Values::format(r,data);
    }
    return {};
}
