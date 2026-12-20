#pragma once

#include <QMap>
#include <QObject>
#include <QStringList>
#include <QVariantMap>

// Owned by a single studio session. No file, journal or network backend.
class EventHistory : public QObject
{
    Q_OBJECT
public:
    using QObject::QObject;
    Q_INVOKABLE qint64 capture(const QString &publisher, const QVariantMap &event, const QStringList &targets);
    Q_INVOKABLE void report(const QString &project, const QVariantMap &receipt);
    Q_INVOKABLE void release(const QString &project);
    Q_INVOKABLE void clear();
    Q_INVOKABLE void pause(bool frozen);
    Q_INVOKABLE qint64 revision() const { return m_revision; }
    Q_INVOKABLE QVariantMap snapshot(const QString &topic, const QString &project,
                                     const QString &kind, const QString &search) const;
    Q_INVOKABLE QVariantMap detail(qint64 seq) const;

private:
    struct Callback {
        QString state, method, detail;
        double ms = 0;
    };
    struct Target {
        int count = -1;
        bool stopped = false;
        QMap<int, Callback> callbacks;
    };
    struct Event {
        qint64 seq = 0;
        QString stamp, topic, publisher, type, raw, value, preview;
        qsizetype bytes = 0, cost = 0;
        bool truncated = false;
        QMap<QString, Target> targets;
        QVariantMap describe(bool detailed) const;
    };
    using History = QMap<qint64, Event>;
    const History &display() const { return m_paused ? m_frozen : m_live; }
    void trim();
    History m_live, m_frozen;
    bool m_paused = false;
    qint64 m_serial = 0, m_clearedAt = 0, m_frozenAt = 0, m_revision = 0;
    qsizetype m_cost = 0;
};
