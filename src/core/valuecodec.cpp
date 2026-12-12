#include "valuecodec.h"
#include <QRegularExpression>
#include <QtEndian>
#include <algorithm>
#include <cmath>
#include <cstring>

namespace Values {
bool parseHex(QString text, QByteArray &out)
{
    static const QRegularExpression spaces("\\s");
    static const QRegularExpression digits("^(?:[0-9A-Fa-f]{2})*$");
    text.remove(spaces);
    if (!digits.match(text).hasMatch()) return false;
    out = QByteArray::fromHex(text.toLatin1());
    return true;
}

void configure(Format &r,const QVariantMap &row,int boolBytes)
{
    static const QHash<QString,int> sizes{{"Int16",2},{"UInt16",2},{"Int32",4},{"UInt32",4},
        {"Float",4},{"Int64",8},{"UInt64",8},{"Double",8}};
    r.kind=row.value("kind").toString();
    r.decimals=qBound(0,row.value("decimals",0).toInt(),6);
    if (r.kind=="StringFp") {
        const int declared=row.value("byteLength").toInt();
        r.stringCapacity=declared>0 ? declared : 32;
        r.bytes=r.stringCapacity<=32767 ? 4+((r.stringCapacity+1)&~1) : 0;
    } else if (r.kind=="String" || r.kind=="Hex") r.bytes=row.value("byteLength",2).toInt();
    else r.bytes=r.kind=="Bool" ? boolBytes : sizes.value(r.kind);
}
void reorder(QByteArray &data, const QString &order, const QString &kind)
{
    if (kind == "Hex" || kind == "Bool")
        return;
    if ((order == "CDAB" || order == "DCBA") && kind != "String") {
        for (qsizetype left = 0, right = data.size() - 2; left < right; left += 2, right -= 2) {
            std::swap(data[left], data[right]);
            std::swap(data[left + 1], data[right + 1]);
        }
    }
    if (order == "BADC" || order == "DCBA")
        for (qsizetype i = 1; i < data.size(); i += 2)
            std::swap(data[i - 1], data[i]);
}
namespace {
void swapFpCharacters(QByteArray &bytes)
{
    for (qsizetype i=4;i+1<bytes.size();i+=2) std::swap(bytes[i],bytes[i+1]);
}
bool integral(const QString &kind) { return kind.startsWith("Int") || kind.startsWith("UInt"); }
// 504 with 1 decimal -> 50.4. Pure text arithmetic, so 64-bit values stay exact.
QString scaleDown(QString text, int places)
{
    if (places <= 0) return text;
    const bool negative = text.startsWith('-');
    if (negative) text.remove(0, 1);
    if (text.size() <= places) text = QString(places + 1 - text.size(), '0') + text;
    text.insert(text.size() - places, '.');
    return negative ? "-" + text : text;
}
// 50.4 with 1 decimal -> 504; extra digits round half away from zero.
bool scaleUp(const QString &input, int places, QString &out)
{
    static const QRegularExpression number(R"(^([+-]?)(\d*)(?:\.(\d*))?$)");
    const auto m = number.match(input.trimmed());
    if (!m.hasMatch() || (m.captured(2).isEmpty() && m.captured(3).isEmpty())) return false;
    QString fraction = m.captured(3);
    const bool roundUp = fraction.size() > places && fraction.at(places) >= '5';
    fraction = fraction.left(places).leftJustified(places, '0');
    QString digits = m.captured(2) + fraction;
    if (digits.isEmpty()) digits = "0";
    if (roundUp) {
        int i = int(digits.size()) - 1;
        for (; i >= 0 && digits.at(i) == '9'; --i) digits[i] = '0';
        if (i < 0) digits.prepend('1'); else digits[i] = QChar(digits.at(i).unicode() + 1);
    }
    while (digits.size() > 1 && digits.startsWith('0')) digits.remove(0, 1);
    out = (m.captured(1) == "-" && digits != "0") ? "-" + digits : digits;
    return true;
}
}
QString format(const Format &r, QByteArray bytes)
{
    if (r.kind=="StringFp") {
        if (bytes.isEmpty()) return "(空)";
        if (bytes.size()<4) return "(不足 4 字节：松下 STRING 的前两个字是长度头)";
        const int maximum=qFromBigEndian<quint16>(bytes.constData());
        const int used=qFromBigEndian<quint16>(bytes.constData()+2);
        if (maximum>32767 || used>maximum) return QString::fromLatin1(bytes.toHex(' ').toUpper());
        swapFpCharacters(bytes);
        return QString::fromUtf8(bytes.constData()+4,qMin<qsizetype>(used,bytes.size()-4));
    }
    reorder(bytes, r.order, r.kind);
    bytes.truncate(r.bytes);
    if (r.kind == "String") {
        const auto zero = bytes.indexOf('\0');
        return QString::fromUtf8(zero >= 0 ? bytes.left(zero) : bytes);
    }
    if (r.kind == "Hex")
        return QString::fromLatin1(bytes.toHex(' ').toUpper());
    quint64 bits = 0;
    for (auto ch : bytes)
        bits = (bits << 8) | quint8(ch);
    if (r.kind == "Bool") return bits ? "ON" : "OFF";
    if (r.kind == "Float") {
        quint32 word = quint32(bits); float value;
        std::memcpy(&value, &word, 4);
        return r.decimals > 0 && std::isfinite(value) ? QString::number(value, 'f', r.decimals) : QString::number(value, 'g', 9);
    }
    if (r.kind == "Double") {
        double value; std::memcpy(&value, &bits, 8);
        return r.decimals > 0 && std::isfinite(value) ? QString::number(value, 'f', r.decimals) : QString::number(value, 'g', 17);
    }
    QString text;
    if (r.kind.startsWith("UInt")) text = QString::number(bits);
    else if (r.bytes == 2) text = QString::number(qint16(bits));
    else if (r.bytes == 4) text = QString::number(qint32(bits));
    else text = QString::number(qint64(bits));
    return integral(r.kind) ? scaleDown(text, r.decimals) : text;
}
QString encode(const Format &r, const QString &input, QByteArray &out)
{
    if (r.kind=="StringFp") {
        const QByteArray payload=input.toUtf8();
        if (r.stringCapacity<1 || r.stringCapacity>32767) return "松下 STRING 声明长度应为 1–32767 字节";
        if (payload.size()>r.stringCapacity)
            return QString("文本占 %1 字节，装不进 STRING[%2]").arg(payload.size()).arg(r.stringCapacity);
        out=QByteArray(r.bytes,'\0');
        qToBigEndian(quint16(r.stringCapacity),out.data());
        qToBigEndian(quint16(payload.size()),out.data()+2);
        std::copy(payload.cbegin(),payload.cend(),out.begin()+4);
        swapFpCharacters(out);
        return {};
    }
    if (r.kind == "String" || r.kind == "Hex") {
        if (r.kind == "String")
            out = input.toUtf8();
        else if (!parseHex(input, out) || out.size() != r.bytes)
            return "HEX 数据必须与声明的字节数一致";
        if (out.size() > r.bytes) return "文本超过声明的字节数";
        out.resize(r.wordAligned ? ((r.bytes + 1) & ~1) : r.bytes, '\0');
    } else {
        QString text = input.trimmed();
        if (integral(r.kind) && r.decimals > 0 && !scaleUp(text, r.decimals, text))
            return "输入数据格式或范围无效";
        quint64 bits = 0; bool ok = true;
        if (r.kind == "Bool") {
            const QString upper = text.toUpper();
            if (upper == "ON" || upper == "TRUE" || upper == "1") bits = 1;
            else if (upper != "OFF" && upper != "FALSE" && upper != "0") ok = false;
        } else if (r.kind == "Float") {
            float f = text.toFloat(&ok); quint32 word = 0;
            std::memcpy(&word, &f, 4); bits = word; ok &= std::isfinite(f);
        } else if (r.kind == "Double") {
            double d = text.toDouble(&ok); std::memcpy(&bits, &d, 8); ok &= std::isfinite(d);
        } else if (r.kind.startsWith("UInt")) {
            bits = text.toULongLong(&ok);
            if (r.bytes < 8 && bits >= (quint64(1) << (r.bytes * 8))) ok = false;
        } else {
            const qint64 signedValue = text.toLongLong(&ok);
            if (r.bytes < 8) {
                const qint64 limit = qint64(1) << (r.bytes * 8 - 1);
                ok &= signedValue >= -limit && signedValue < limit;
            }
            bits = quint64(signedValue);
        }
        if (!ok) return "输入数据格式或范围无效";
        for (int i = r.bytes - 1; i >= 0; --i)
            out.append(char(bits >> (i * 8)));
    }
    reorder(out, r.order, r.kind);
    return {};
}
}
