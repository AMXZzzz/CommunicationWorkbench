#pragma once
#include "plcprotocol.h"

namespace Plc {
QByteArray finsConnect();
QString finsConfirm(const QByteArray &frame,quint8 &client,quint8 &server);
QString prepareFins(const QVariantMap &row,const QString &order,bool write,const QString &input,Request &out);
QByteArray finsWire(const Request &request,quint8 client,quint8 server,quint8 sid);
QString decodeFins(const Request &request,const QByteArray &frame,quint8 client,quint8 server,quint8 sid,QString &value,bool *refused=nullptr);
}
