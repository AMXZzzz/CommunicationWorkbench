#pragma once

#include <QProcess>
#include <QVariantMap>

class ExtensionProcess : public QObject
{
    Q_OBJECT
public:
    explicit ExtensionProcess(QObject *parent = nullptr);
    ~ExtensionProcess() override;
    Q_INVOKABLE void launch(bool editor, const QVariantMap &input);
    Q_INVOKABLE void send(const QVariantMap &packet);
    Q_INVOKABLE void stop();
    Q_INVOKABLE QString fingerprint(const QVariantMap &data) const;
signals:
    void packet(const QVariantMap &message);
    void output(const QString &text);
    void exited(const QString &error);
private:
    void drain();
    QProcess m_child;
    bool m_stopping = false;
    bool m_editor = false;
    QString m_error;
    QByteArray m_stderr;
};
