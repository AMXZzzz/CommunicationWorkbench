#pragma once

#include "valuecodec.h"
#include <QByteArray>
#include <QString>
#include <QVariantMap>

namespace Modbus {
bool parseAddress(const QString &text,int &function,int &offset,int &bit);
QVariantMap describeAddress(const QString &address);
constexpr quint8 ReportServerId = 0x11;
constexpr quint8 GetCommEventCounter = 0x0b;
constexpr quint8 MaskWriteRegister = 0x16;
bool isRecoveryResponse(quint8 function, const QByteArray &pdu);
struct Request : Values::Format {
    QByteArray pdu;
    QString writtenValue;
    bool write = false;
    bool bit = false; // Coil or discrete input
    quint16 registerMask = 0; // One bit of a holding register, zero for a whole value
    enum class BitStep { None, Sample, Compare, Commit };
    BitStep bitStep = BitStep::None;
    quint16 sample = 0;
};
QString prepare(const QVariantMap &row, const QString &order, bool write, const QString &input, Request &request,
                bool readModifyWrite = false);
QString decode(const Request &request, const QByteArray &pdu, QString &value);
// Consumes one reply. More frames belong to the same queued operation.
QString advance(Request &request, const QByteArray &pdu, QString &value, bool &more);
QByteArray adu(const QString &protocol, quint16 transaction, quint8 station, const QByteArray &pdu);
quint16 crc16(QByteArrayView data);
QByteArray takeSerialResponse(const QString &protocol, quint8 station, quint8 function, QByteArray &buffer);
using Values::parseHex;
}
