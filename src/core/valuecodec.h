#pragma once
#include <QString>
#include <QVariantMap>

namespace Values {
struct Format {
    QString kind,order;
    int bytes = 0;
    bool wordAligned = true;
    // Integer kinds: the device stores value x 10^decimals. Float/Double: display digits only.
    int decimals = 0;
    int stringCapacity = 0;
};
bool parseHex(QString text, QByteArray &out);
void configure(Format &format, const QVariantMap &row, int boolBytes = 2);
QString encode(const Format &format, const QString &input, QByteArray &out);
QString format(const Format &format, QByteArray bytes);
}
