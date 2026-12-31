#pragma once
#include "plcprotocol.h"

namespace Plc {
// The index is a device number (one word or one discrete point), not a byte offset.
bool parseMcAddress(const QString &text,QString &prefix,int &index,bool &bit);
QString prepareMc(const QVariantMap &row,const QString &order,bool write,const QString &input,Request &out);
QString decodeMc(const Request &request,const QByteArray &frame,QString &value,bool *refused=nullptr);
}
