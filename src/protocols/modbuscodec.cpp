#include "modbuscodec.h"
#include <QtEndian>
#include <QRegularExpression>
#include <algorithm>
#include <cmath>
#include <cstring>

namespace Modbus {
namespace {
void appendWord(QByteArray &bytes, quint16 word)
{
    bytes.append(char(word >> 8));
    bytes.append(char(word));
}
int areaCode(QChar digit)
{
    switch (digit.unicode()) {
    case '0': return 1;
    case '1': return 2;
    case '4': return 3;
    case '3': return 4;
    default: return 0;
    }
}
bool address(QString text, int &function, int &offset, int &bit)
{
    text = text.trimmed().toLower();
    bit = -1;
    const auto dot = text.indexOf('.');
    if (dot >= 0) {
        static const QRegularExpression bitNumber("^[0-9]{1,2}$");
        const auto suffix = text.mid(dot + 1);
        if (!bitNumber.match(suffix).hasMatch()) return false;
        bit = suffix.toInt();
        if (bit > 15) return false;
        text = text.left(dot).trimmed();
    }
    static const QHash<QString,int> areas{{"coil",1},{"discrete",2},{"holding",3},{"input",4}};
    const int colon = text.indexOf(':');
    int base = 0;
    function = 3;
    if (colon >= 0) {
        function = areas.value(text.left(colon));
        text.remove(0, colon + 1);
    } else if (text.size() >= 3 && text[1] == 'x') {
        function = areaCode(text.front());
        text.remove(0, 2);
        base = 1;
    } else if (text.size() == 5 || text.size() == 6) {
        function = areaCode(text.front());
        text.remove(0, 1);
        base = 1;
    }
    static const QRegularExpression digits("^[0-9]+$");
    bool ok;
    text=text.trimmed();
    const uint number = text.toUInt(&ok);
    if (!function || (bit >= 0 && function != 3) || !ok || !digits.match(text).hasMatch() || number < uint(base) || number - base > 65535)
        return false;
    offset = int(number) - base;
    return true;
}

}

bool parseAddress(const QString &text,int &function,int &offset,int &bit)
{
    function=0;
    return address(text,function,offset,bit);
}

QVariantMap describeAddress(const QString &input)
{
    const QString raw=input.trimmed();
    if(raw.isEmpty())return {{"text","标准编号从 1 起算。400001 是第一个保持寄存器，400001.3 指定位 3（Bool，位号 0–15），005010 是第 5010 个线圈。"}};
    int function,offset,bit;
    if(!address(raw,function,offset,bit)) {
        if(raw.contains('.')) return {{"text","保持寄存器位地址应为 400001.3 或 holding:0.3，位号为 0–15。"},{"warning",true},{"invalid",true}};
        static const QRegularExpression stationPrefix(R"(^\d{1,3}:)");
        const QString reason=stationPrefix.match(raw).hasMatch() ? "站号请在设备管理填写，每个从站选择独立设备。" : "使用 0/1/3/4 区标准编号或 holding:0 等区内偏移。";
        return {{"text","地址被拒绝："+reason},{"warning",true}};
    }
    if(bit>=0) return {{"text",QString("保持寄存器，区内偏移 %1，位 %2（Bool）。默认 FC22 掩码写，可在设备属性中选择读改写。").arg(offset).arg(bit)},
                       {"registerBit",bit}};
    static const QStringList names{"","线圈","离散输入","保持寄存器","输入寄存器"};
    QString text=QString("%1，区内偏移 %2。").arg(names[function]).arg(offset);
    const bool ambiguous=raw.size()==5 && raw.front()!='0' && function!=3 && raw.at(1).isDigit();
    if(ambiguous)text+=QString("若要保持寄存器偏移 %1，标准写法是 %2。").arg(raw).arg(400001+raw.toUInt());
    return {{"text",text},{"warning",ambiguous}};
}

QString prepare(const QVariantMap &row, const QString &order, bool write, const QString &input, Request &r,
                bool readModifyWrite)
{
    int fn, offset, bit;
    if (!address(row.value("address").toString(), fn, offset, bit)) return "无效的 Modbus 地址";
    const QString access = row.value("access").toString().toUpper();
    if (write && (access == "RO" || fn == 2 || fn == 4)) return "此变量只读";
    if (!write && access == "WO") return "此变量只写";
    r = Request{};
    Values::configure(r,row);
    r.order = order; r.write = write; r.bit = fn <= 2;
    if (r.bit && r.kind != "Bool") return "位区需要 Bool 类型";
    if (bit >= 0) {
        if (r.kind != "Bool") return "保持寄存器位地址需要 Bool 类型";
        r.registerMask = quint16(1u << bit);
    }
    if (r.bytes <= 0 || r.bytes > (write ? 246 : 250)) return "变量类型或字节长度无效";
    const int count = (r.bytes + 1) / 2;
    if (offset + count > 65536) return "寄存器范围越界";
    if (!write) {
        r.pdu.append(char(fn)); appendWord(r.pdu, offset); appendWord(r.pdu, count);
        return {};
    }
    QByteArray data;
    const QString error = Values::encode(r, input, data);
    if (!error.isEmpty()) return error;
    r.writtenValue = Values::format(r, data);
    if (r.registerMask) {
        if (readModifyWrite) {
            if (access == "WO") return "寄存器位读改写需要可读写的变量";
            r.bitStep = Request::BitStep::Sample;
            r.write = false;
            r.pdu.append(char(3));
            appendWord(r.pdu,offset);
            appendWord(r.pdu,1);
            return {};
        }
        // FC22 preserves all other bits at the slave, including changes from other writers.
        r.pdu.append(char(MaskWriteRegister));
        appendWord(r.pdu, offset);
        appendWord(r.pdu, quint16(~r.registerMask));
        appendWord(r.pdu, r.writtenValue == "ON" ? r.registerMask : 0);
        return {};
    }
    r.pdu.append(char(r.bit ? 5 : count == 1 ? 6 : 16)); appendWord(r.pdu, offset);
    if (r.bit) appendWord(r.pdu, r.writtenValue == "ON" ? 0xff00 : 0);
    else {
        if (count > 1) {appendWord(r.pdu, count); r.pdu.append(char(data.size()));}
        r.pdu += data;
    }
    return {};
}
QString decode(const Request &r, const QByteArray &pdu, QString &value)
{
    if (pdu.isEmpty()) return "空 Modbus 响应";
    const quint8 fn = quint8(pdu[0]);
    if (fn == (quint8(r.pdu[0]) | 0x80) && pdu.size() == 2) {
        if (quint8(r.pdu[0]) == MaskWriteRegister && pdu[1] == 1)
            return "Modbus 异常码 01，设备不支持 FC22 掩码写，未改用整字写入";
        return QString("Modbus 异常码 %1").arg(quint8(pdu[1]), 2, 16, QChar('0'));
    }
    if (fn != quint8(r.pdu[0])) return "响应功能码不匹配";
    if (r.write) {
        if (pdu != (fn == MaskWriteRegister ? r.pdu : r.pdu.left(5))) return "写入应答与请求不匹配";
        value = r.writtenValue;
    } else {
        int bytes = r.bit ? 1 : ((r.bytes + 1) & ~1);
        if (pdu.size() != 2 + bytes || quint8(pdu[1]) != bytes) return "响应字节数错误";
        if (r.registerMask)
            value = (qFromBigEndian<quint16>(pdu.constData()+2) & r.registerMask) ? "ON" : "OFF";
        else
            value = r.bit ? (quint8(pdu[2]) & 1 ? "ON" : "OFF") : Values::format(r, pdu.mid(2));
    }
    return {};
}
QString advance(Request &r, const QByteArray &pdu, QString &value, bool &more)
{
    using Step = Request::BitStep;
    more = false;
    const auto error = decode(r,pdu,value);
    if (r.bitStep == Step::None || r.bitStep == Step::Commit) return error;
    if (!error.isEmpty()) return "读改写预读失败，未写入：" + error;

    // Decode validated the FC03 response, including its exact byte count.
    const quint16 current = qFromBigEndian<quint16>(pdu.constData()+2);
    if (r.bitStep == Step::Sample) {
        r.sample = current;
        r.bitStep = Step::Compare;
    } else {
        if (current != r.sample) return "读改写冲突，寄存器在两次读取间发生变化，未写入";
        // A PLC can clear a pulse itself. Do not rewrite the word in that case.
        if (value == r.writtenValue) return {};
        const quint16 updated = r.writtenValue == "ON" ? current | r.registerMask : current & ~r.registerMask;
        r.pdu[0] = char(6);
        r.pdu.truncate(3);
        appendWord(r.pdu,updated);
        r.write = true;
        r.bitStep = Step::Commit;
    }
    more = true;
    return {};
}
quint16 crc16(QByteArrayView data)
{
    quint16 crc = 0xffff;
    for (auto ch : data) {
        crc ^= quint8(ch);
        for (int i = 0; i < 8; ++i) crc = (crc & 1) ? (crc >> 1) ^ 0xa001 : crc >> 1;
    }
    return crc;
}
QByteArray adu(const QString &protocol, quint16 transaction, quint8 station, const QByteArray &pdu)
{
    QByteArray payload(1, char(station));
    payload += pdu;
    if (protocol == "modbus-tcp") {
        QByteArray header;
        appendWord(header, transaction); appendWord(header, 0); appendWord(header, quint16(payload.size()));
        return header + payload;
    }
    if (protocol == "modbus-ascii") {
        quint8 sum = 0; for (auto b : payload) sum += quint8(b);
        payload.append(char(-sum));
        return ":" + payload.toHex().toUpper() + "\r\n";
    }
    const auto crc = crc16(payload);
    payload.append(char(crc)); payload.append(char(crc >> 8));
    return payload;
}

bool isRecoveryResponse(quint8 function, const QByteArray &pdu)
{
    if (pdu.isEmpty()) return false;
    if (quint8(pdu[0])==(function|0x80)) return pdu.size()==2 && (pdu[1]==1 || pdu[1]==4);
    if (quint8(pdu[0])!=function) return false;
    if (function==GetCommEventCounter) return pdu.size()==5;
    return function==ReportServerId && pdu.size()>=4 && quint8(pdu[1])==pdu.size()-2;
}

QByteArray takeSerialResponse(const QString &protocol,quint8 station,quint8 function,QByteArray &buffer)
{
    if (protocol=="modbus-ascii") {
        while (true) {
            const auto end=buffer.indexOf("\r\n");
            if (end<0) return {};
            auto line=buffer.first(end);
            buffer.remove(0,end+2);
            QByteArray frame;
            if (!line.startsWith(':') || line.size()>513 || !parseHex(QString::fromLatin1(line.mid(1)),frame)
                || frame.size()<4 || quint8(frame[0])!=station || (quint8(frame[1])&0x7f)!=function) continue;
            quint8 lrc=0;
            for (char b:frame) lrc+=quint8(b);
            if (!lrc) return frame.mid(1,frame.size()-2);
        }
    }
    while (buffer.size()>=3) {
        const quint8 fn=quint8(buffer[1]);
        if (quint8(buffer[0])!=station || (fn&0x7f)!=function) {buffer.remove(0,1);continue;}
        const int length=fn&0x80 ? 5 : (fn<=4 || fn==ReportServerId) ? 5+quint8(buffer[2]) : fn==MaskWriteRegister ? 10 : 8;
        if (length>256) {buffer.remove(0,1);continue;}
        if (buffer.size()<length) return {};
        auto frame=buffer.first(length);
        if (crc16(frame)!=0) {buffer.remove(0,1);continue;}
        buffer.remove(0,length);
        return frame.mid(1,length-3);
    }
    return {};
}
}
