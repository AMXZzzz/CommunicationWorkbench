#pragma once

#include "extensionprocess.h"
#include "extensionframes.h"
#include <QProcess>
#include <atomic>

// Owned by ExtensionProcess. Only the mailbox counters are shared across threads.
class ExtensionPipe final : public QObject
{
    Q_OBJECT
public:
    ExtensionPipe();
    ~ExtensionPipe() override;
    void launch(bool inspect, QVariantMap input);
    void send(const QVariantMap &packet);
    void sendBatch(const QList<StudioReading> &items);
    void stop();
    void fail(const QString &reason);
    std::atomic<qsizetype> queued{0}, received{0};
signals:
    void decoded(const QVariantMap &message, qsizetype size);
    void output(const QString &text);
    void exited(const QString &error);
private:
    void write(const QByteArray &bytes);
    void drain();
    QProcess m_child{this};
    ExtensionFrames m_frames;
    bool m_scheduled = false;
    bool m_ready = false;
    bool m_stopping = false;
    bool m_inspect = false;
    bool m_done = false;
    QString m_error;
    QByteArray m_stderr;
};
