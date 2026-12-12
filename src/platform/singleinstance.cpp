#include "singleinstance.h"

#include <QCryptographicHash>
#include <QDir>
#include <QLocalSocket>

SingleInstanceGuard::SingleInstanceGuard(const QString &scopeKey, QObject *parent)
    : QObject(parent)
{
    QString normalized = QDir::cleanPath(scopeKey);
#ifdef Q_OS_WIN
    normalized = normalized.toLower();
#endif
    const QByteArray digest = QCryptographicHash::hash(normalized.toUtf8(), QCryptographicHash::Sha256).toHex().left(24);
    m_serverName = QStringLiteral("CommunicationWorkbench-") + QString::fromLatin1(digest);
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

    // Connecting to our private per-project pipe is itself the activation signal.
    // Abort immediately after connect so Windows named-pipe teardown never stalls waiting for read drain.
    QLocalSocket probe;
    probe.connectToServer(m_serverName, QIODevice::ReadWrite);
    if (probe.waitForConnected(250)) {
        probe.abort();
        return false;
    }

    QLocalServer::removeServer(m_serverName);
    m_server.setSocketOptions(QLocalServer::UserAccessOption);
    if (!m_server.listen(m_serverName))
        return false;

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
