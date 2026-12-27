#pragma once
#include <QObject>
#include <QUuid>
#include <QElapsedTimer>
#include <QHash>

// Only the current operation may arm a station. QML owns the callbacks and
// presentation snapshot, never the authority to reissue a failed command.
class StationCommands : public QObject
{
    Q_OBJECT
public:
    explicit StationCommands(QObject *parent=nullptr):QObject(parent){m_clock.start();}
    Q_INVOKABLE QString newRequest() const {return QUuid::createUuid().toString(QUuid::Id128).left(16);}
    Q_INVOKABLE qint64 tick() const {return m_clock.elapsed();}
    enum Decision { Cancelled, Expired, Wait, Dispatch };
    Q_ENUM(Decision)
    Q_INVOKABLE void clear() { m_items.clear(); }
    Q_INVOKABLE void cancel(const QString &id) { m_items.remove(id); }
    Q_INVOKABLE void begin(const QString &id, int serial, bool hold);
    Q_INVOKABLE bool current(const QString &id, int serial) const;
    Q_INVOKABLE Decision connection(const QString &id, int serial, qint64 now, qint64 until, bool online) const;
    Q_INVOKABLE bool finish(const QString &id, int serial, bool retry, bool success, qint64 now);
    Q_INVOKABLE bool takeRetry(const QString &id, int serial, qint64 now, bool deviates);

private:
    enum Stage { Initial, Armed, Repeating };
    struct Command {
        int serial;
        bool hold;
        Stage stage = Initial;
        qint64 checkAt = 0;
    };
    QElapsedTimer m_clock;
    QHash<QString,Command> m_items;
};
