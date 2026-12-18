#include "singleinstance.h"

#include <QCryptographicHash>
#include <QDir>
#include <QStandardPaths>
#include <QLocalSocket>

SingleInstanceGuard::SingleInstanceGuard(QObject *parent)
    : QObject(parent)
{
    const QDir dir(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)+"/CommunicationWorkbench");
    dir.mkpath(".");
    QString normalized=dir.absolutePath();
#ifdef Q_OS_WIN
    normalized = normalized.toLower();
#endif
    const QByteArray digest = QCryptographicHash::hash(normalized.toUtf8(), QCryptographicHash::Sha256).toHex().left(24);
    m_serverName = QStringLiteral("CommunicationWorkbench-") + QString::fromLatin1(digest);
    m_launchLock=std::make_unique<QLockFile>(dir.filePath("runtime.lock"));
    m_launchLock->setStaleLockTime(0);
}

SingleInstanceGuard::~SingleInstanceGuard()
{
    if (m_primary) {
        m_server.close();
        QLocalServer::removeServer(m_serverName);
    }
}

bool SingleInstanceGuard::tryAcquire()
{
    if (m_primary) return true;
    // The pipe is for activation. Atomic create covers simultaneous starts before either listener exists.
    const bool own=m_launchLock->tryLock(0);

    // Connecting to the current user's pipe is itself the activation signal.
    // Abort immediately after connect so Windows named-pipe teardown never stalls waiting for read drain.
    QLocalSocket probe;
    probe.connectToServer(m_serverName, QIODevice::ReadWrite);
    if (probe.waitForConnected(250)) {
        probe.abort();
        if(own)m_launchLock->unlock();
        return false;
    }
    if(!own)return false;

    QLocalServer::removeServer(m_serverName);
    m_server.setSocketOptions(QLocalServer::UserAccessOption);
    if (!m_server.listen(m_serverName)) {
        m_launchLock->unlock();
        return false;
    }

    m_primary = true;
    connect(&m_server, &QLocalServer::newConnection, this, [this] {
        while (auto *client = m_server.nextPendingConnection()) {
            emit activateRequested();
            client->abort();
            client->deleteLater();
        }
    });
    return true;
}
