#pragma once
#include <QHash>
#include <QVariantMap>

// FieldIO only. No automatic write on ambiguous ownership. Remain inhibited until
// an actual read shows zero, even if the point is renamed or the service restarts.
class PulseGuard
{
public:
    void open(const QString &path);
    void route(const QString &id,const QVariantMap &device);
    void uncertain(const QString &id,const QVariantMap &row);
    QString blocked(const QString &id,const QVariantMap &row) const;
    void observe(const QString &id,const QVariantMap &row,const QString &value);
    QString status(const QString &id) const;
    bool active() const {return !pending.isEmpty() || !failure.isEmpty();}
private:
    QString path,failure;
    QHash<QString,QString> routes;
    QVariantList pending;
    QVariantMap point(const QString &id,const QVariantMap &row) const;
    void save();
};
