#pragma once
#include <QStringList>
#include <QRegularExpression>

namespace Csv {
inline QString line(QStringList cells)
{
    static const QRegularExpression numeric(R"(^[+-]?\d+(\.\d+)?([Ee][+-]?\d+)?$)");
    for (auto &cell:cells) {
        const auto content=cell.trimmed();
        if (!content.isEmpty() && QString("=+-@").contains(content.front()) && !numeric.match(content).hasMatch())
            cell.prepend('\'');
        cell.replace("\"","\"\"");
        cell='"'+cell+'"';
    }
    return cells.join(',')+"\r\n";
}
}
