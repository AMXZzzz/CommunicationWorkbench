#pragma once
#include <QObject>
#include <QThread>
#include <QThreadPool>
#include <QTimer>
#include <QUrl>
#include <QVariantMap>
#include <QTemporaryDir>
#include <QFile>

// A project owns one bounded write queue. Readers use independent read-only SQLite
// connections so a day-long export cannot stall polling or the UI.
class TrendStore final : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantMap policy READ policy NOTIFY policyChanged)
    Q_PROPERTY(QVariantMap usage READ usage NOTIFY usageChanged)
    Q_PROPERTY(int pendingRetry READ pendingRetry NOTIFY problemChanged)
    Q_PROPERTY(qint64 dropped READ dropped NOTIFY problemChanged)
    Q_PROPERTY(QString problem READ problem NOTIFY problemChanged)
public:
    explicit TrendStore(QString path,QObject *parent=nullptr);
    ~TrendStore() override;
    QString problem() const {return m_problem;}
    int pendingRetry() const {return m_pendingRetry;}
    qint64 dropped() const {return m_dropped;}
    QVariantMap policy() const { return m_policy; }
    QVariantMap usage() const { return m_usage; }
    Q_INVOKABLE QString configure(const QVariantMap &options);
    Q_INVOKABLE void inspect();
    Q_INVOKABLE void push(const QString &wire,qint64 stamp,const QString &value,const QString &note,int kind);
    Q_INVOKABLE QString request(const QString &owner,const QVariantList &channels,int seconds,qint64 until,
                                bool csv,const QUrl &saveTo);
    Q_INVOKABLE QVariantMap take(const QString &owner,const QString &id);
    Q_INVOKABLE void discard(const QString &owner,const QString &ticket);
    Q_INVOKABLE void flush();
signals:
    void problemChanged();
    void policyChanged();
    void usageChanged();
private:
    struct Sample {QString wire; qint64 stamp; QString value,note; int kind;};
    struct Window {
        Sample last{}, low{}, high{}, latest{};
        bool recovering=false;
    };
    void append(const Sample &sample);
    void drain(Window &window, bool includeLast);
    void finishWindows();
    QVariantMap m_policy{{"capacityMiB",512},{"intervalMs",0},{"onChange",false},{"heartbeatMs",60000}};
    QVariantMap m_usage;
    QHash<QString,Window> m_windows;
    int m_interval=0, m_heartbeat=60000;
    bool m_onChange=false;
    void applyPolicy(const QVariantMap &options);
    struct Job {
        QString owner;
        qint64 expires=0;
        QVariantMap result;
        bool abandoned=false;
        QSharedPointer<QTemporaryDir> directory;
        QSharedPointer<QFile> download;
    };
    class Writer;
    void setProblem(const QString &text);
    void expire();
    QThread m_thread;
    QThreadPool m_readers;
    QTimer m_timer;
    Writer *m_writer;
    QString m_path,m_problem;
    QList<Sample> m_batch;
    QHash<QString,Job> m_jobs;
    int m_pending=0,m_pendingRetry=0;
    qint64 m_dropped=0;
    bool m_retryPosted=false;
    void postBatch(QList<Sample> batch,bool shutdown=false);
};
