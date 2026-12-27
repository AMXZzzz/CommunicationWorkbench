#pragma once
#include "valuecodec.h"

namespace Plc {
struct Request : Values::Format {
    bool write=false, bit=false;
    QString writtenValue;
    QByteArray wire, responseTag;
    // Non-empty only for byte-addressable or register ranges.
    QString blockPrefix;
    int byteOffset = 0, bitIndex = -1;
};
QString prepareMew(const QVariantMap &row, int station, const QString &order, bool write, const QString &input, Request &out);
QString decodeMew(const Request &request,const QByteArray &line,QString &value);
QByteArray s7Connect(int rack,int slot,bool smart=false);
QByteArray s7Setup(quint16 ref);
QString s7Confirm(const QByteArray &frame);
QString s7NegotiatedSize(const QByteArray &frame,quint16 ref,int &pduSize);
QString prepareS7(const QVariantMap &row,const QString &order,bool write,const QString &input,int pduSize,Request &out);
QByteArray s7Wire(const Request &request,quint16 ref);
QString decodeS7(const Request &request,const QByteArray &frame,quint16 ref,QString &value);
}
