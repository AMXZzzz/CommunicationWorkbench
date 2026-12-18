#pragma once

#include <QLocalServer>
#include <QLockFile>
#include <memory>
#include <QObject>
#include <QString>

// One desktop or headless field runtime per OS user, independent of the project and binary paths.
class SingleInstanceGuard final : public QObject
{
    Q_OBJECT
public:
    explicit SingleInstanceGuard(QObject *parent = nullptr);
    ~SingleInstanceGuard() override;

    bool tryAcquire();
    bool isPrimary() const { return m_primary; }
    QString serverName() const { return m_serverName; }

signals:
    void activateRequested();

private:
    QString m_serverName;
    std::unique_ptr<QLockFile> m_launchLock;
    QLocalServer m_server;
    bool m_primary = false;
};
