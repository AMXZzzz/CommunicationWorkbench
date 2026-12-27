#include "stationcommands.h"

void StationCommands::begin(const QString &id, int serial, bool hold)
{
    m_items.insert(id,Command{serial,hold});
}

bool StationCommands::current(const QString &id, int serial) const
{
    const auto it=m_items.constFind(id);
    return it!=m_items.cend() && it->serial==serial;
}

StationCommands::Decision StationCommands::connection(const QString &id, int serial, qint64 now, qint64 until, bool online) const
{
    // Parameter operations have deadlines too, but no station command serial.
    if (serial && !current(id,serial)) return Cancelled;
    if (now>=until) return Expired;
    return online ? Dispatch : Wait;
}

bool StationCommands::finish(const QString &id, int serial, bool retry, bool success, qint64 now)
{
    auto it=m_items.find(id);
    if (it==m_items.end() || it->serial!=serial || it->stage!=(retry ? Repeating : Initial))
        return false;
    if (!it->hold || (!retry && !success)) {
        m_items.erase(it);
        return false;
    }
    it->stage=Armed;
    it->checkAt=now+5000;
    return true;
}

bool StationCommands::takeRetry(const QString &id, int serial, qint64 now, bool deviates)
{
    auto it=m_items.find(id);
    if (it==m_items.end() || it->serial!=serial || it->stage!=Armed || now<it->checkAt)
        return false;
    it->checkAt=now+5000;
    if (!deviates) return false;
    it->stage=Repeating;
    return true;
}
