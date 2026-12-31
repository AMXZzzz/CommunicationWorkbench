#pragma once

#include <QElapsedTimer>
#include <QHash>
#include <QSet>
#include <QTimer>
#include <QVariantMap>
#include <functional>
#include <queue>
#include <array>
#include "readplan.h"
#include "pulseguard.h"

// All deadlines and wire completions belong to the transport event loop.
// Only snapshots, correlation tokens and outcomes cross the thread boundary.
class FieldScheduler : public QObject
{
    Q_OBJECT
public:
    explicit FieldScheduler(QObject *parent = nullptr);
    std::function<bool(const QString &)> channelBusy;
    void configureRoute(const QString &id, const QString &protocol, const QString &order, int gapRegisters=0);
    void replacePolling(const QVariantList &rows, int generation);
    Q_INVOKABLE void pulse(const QString &id, const QString &ticket, const QVariantMap &row,
                           const QString &value, int milliseconds);
    Q_INVOKABLE void complete(const QString &id, const QString &token, const QString &operation,
                              const QString &value, const QString &error);
    Q_INVOKABLE void linkState(const QString &id, const QString &state);
    void cancelPulse(const QString &id);
    PulseGuard guard;
    void diagnostics(QVariantMap &links,QVariantMap &periods) const;
    Q_INVOKABLE void manualRead(const QString &id,const QString &token,const QVariantMap &row);
    void manualWrite(const QString &id,const QString &token,const QVariantMap &row,const QString &input);

signals:
    void readRequested(QString id, QString token, QVariantMap row);
    void writeRequested(QString id, QString token, QVariantMap row, QString value);
    void variableResult(QString id, QString token, QString operation, QString value, QString error);
    void pollResult(QString id, QString key, int generation, QString value, QString error, qint64 sampledAt);
    void pulseNotice(QString id, QString ticket, QString message);

private:
    struct Poll {
        qint64 due = 0;
        Polling::Read read;
        // Temporary single-register probes never become permanent schedules.
        bool once=false;
        bool operator<(const Poll &other) const {
            return due == other.due ? read.index > other.read.index : due > other.due;
        }
    };
    struct Intervals {
        qint64 last=-1;
        std::array<int,16> ms{};
        int count=0,cursor=0;
        void sample(qint64 now);
        QVariantMap stats() const;
    };
    struct Volume {qint64 second=-1;int points=0,frames=0;};
    struct Route {
        QHash<QString,Intervals> timings;
        std::array<Volume,10> volume{};
        QHash<int,QString> degraded;
        std::priority_queue<Poll> points;
        QString pending;
        Poll active;
        QVariantList rows;
        int generation = 0;
    };
    struct Pulse {
        QString ticket, token, reset;
        QVariantMap row;
        int duration;
        enum Stage { Asserting, Waiting, Resetting, Reconnecting } stage = Asserting;
        qint64 due = 0;
        bool retried = false;
        QString acceptedWarning;
    };
    void pump();
    void arm(qint64 deadline);
    QString nextToken(const QString &prefix);
    QElapsedTimer m_clock;
    QTimer m_timer;
    quint64 m_serial = 0;
    int m_generation = 0;
    void rebuild(const QString &id,Route &route);
    struct Config {QString protocol, order; int gap=0;};
    QHash<QString,Config> m_config;
    QHash<QString, Route> m_routes;
    QHash<QString, Pulse> m_pulses;
    QSet<QString> m_online;
    QMap<QPair<QString,QString>,QVariantMap> m_manual;
};
