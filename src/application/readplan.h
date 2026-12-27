#pragma once
#include "valuecodec.h"
#include <QList>

namespace Polling {
struct Part {
    QVariantMap row;
    Values::Format format;
    int offset = 0, size = 0, mask = 0;
    QString decode(const QByteArray &block) const;
};
struct Read {
    int index = 0, period = 0;
    QVariantMap row;
    QList<Part> parts;
};
// All rows belong to one route. This planner is never used for manual reads or writes.
QList<Read> plan(const QVariantList &rows, const QString &protocol, const QString &order, int gapRegisters=0);
}
