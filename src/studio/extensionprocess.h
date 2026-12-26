#pragma once

#include <QThread>
#include <QTimer>
#include <QVariantMap>
#include <functional>

class ExtensionPipe;
struct StudioReading {
    QString key, value, error;
    qint64 timestamp;
    bool polling;
};

// Workspace-facing proxy. Only batched or control messages cross the thread
// boundary. Each host's pipe and JSON codec live on its own event loop.
class ExtensionProcess : public QObject
{
    Q_OBJECT
public:
    explicit ExtensionProcess(QObject *parent = nullptr);
    ~ExtensionProcess() override;
    void launch(bool inspect, QVariantMap input);
    void enqueue(const StudioReading &item);
    void fail(const QString &reason);
    std::function<bool(const QVariantMap &)> consume;
    qint64 readings = 0;
    qint64 batches = 0;
    Q_INVOKABLE void send(const QVariantMap &packet);
    Q_INVOKABLE void stop();
signals:
    void packet(const QVariantMap &message);
    void output(const QString &text);
    void exited(const QString &error);
private:
    void flush();
    QThread m_thread;
    ExtensionPipe *m_pipe;
    QTimer m_timer;
    QList<StudioReading> m_batch;
    qsizetype m_size = 0;
    bool m_stopping = false;
};
