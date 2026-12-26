#pragma once

#include <QDeadlineTimer>
#include <QHash>
#include <QPointer>
#include <QSet>
#include <QStringList>
#include <QTimer>

// Project-local operation and service lifetimes. No dependency on a window,
// a JavaScript engine, or a particular extension transport.
class HookCoordinator : public QObject
{
    Q_OBJECT
    Q_PROPERTY(int activeCount READ activeCount NOTIFY activityChanged)
    Q_PROPERTY(int pendingCount READ pendingCount NOTIFY activityChanged)
    Q_PROPERTY(int timeoutMs READ timeoutMs WRITE setTimeoutMs NOTIFY timeoutChanged)
public:
    explicit HookCoordinator(QObject *parent = nullptr);
    int activeCount() const { return m_operations.size(); }
    int pendingCount() const { return m_calls.size(); }
    int timeoutMs() const { return m_timeout; }
    void setTimeoutMs(int ms);

    Q_INVOKABLE QString begin(const QString &action, const QString &line, const QString &target,
                              QObject *caller, int ticket);
    Q_INVOKABLE QString cancellation(const QString &id) const;
    Q_INVOKABLE bool beginAfter(const QString &id);
    Q_INVOKABLE void finish(const QString &id);
    Q_INVOKABLE void cancelStarts(const QString &line, const QString &station);
    Q_INVOKABLE void cancelInvoke(QObject *caller, int ticket);
    Q_INVOKABLE void release(QObject *host);

    Q_INVOKABLE int open(const QString &id, QObject *owner, bool replace);
    Q_INVOKABLE bool leased(int route, QObject *owner) const;
    Q_INVOKABLE bool forward(int route, QObject *owner, const QString &id);
    Q_INVOKABLE void resume(int route);
    Q_INVOKABLE bool complete(int route, QObject *owner);
signals:
    void aborted(int route, const QString &reason);
    void activityChanged();
    void timeoutChanged();
private:
    struct Operation {
        QStringList scope;
        QPointer<QObject> caller;
        int ticket;
        QString cancelled;
        bool reporting = false;
    };
    enum class Stage { Waiting, Replace, Forwarded };
    struct Call {
        QString id;
        QPointer<QObject> owner;
        Stage stage;
        QDeadlineTimer deadline;
    };
    QHash<QString, Operation> m_operations;
    QSet<QStringList> m_scopes;
    QHash<int, Call> m_calls;
    int m_route = 0;
    int m_timeout = 10000;
    QTimer m_timer;
    void expire();
    void schedule();
    void abort(int route, const QString &reason);
    void cancel(const QString &id, const QString &reason);
};
