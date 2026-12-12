#pragma once

#include <QLocalServer>
#include <QObject>
#include <QString>

// Per-project single-instance guard backed by QLocalServer.
// Launching a second instance on the same project activates the existing window and exits cleanly,
// preventing two processes from concurrently polling or writing to the same PLCs.
class SingleInstanceGuard final : public QObject
{
    Q_OBJECT
public:
    explicit SingleInstanceGuard(const QString &scopeKey, QObject *parent = nullptr);
    ~SingleInstanceGuard() override;

    bool tryAcquire();
    bool isPrimary() const { return m_primary; }
    QString serverName() const { return m_serverName; }

signals:
    void activateRequested();

private:
    QString m_serverName;
    QLocalServer m_server;
    bool m_primary = false;
};
