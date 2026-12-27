#pragma once
#include <QHostAddress>
#include <QJSValue>
#include <QJsonObject>
#include <QObject>
#include <QPointer>
#include <QProcess>
#include <QTimer>
#include <QVariantMap>
#include <memory>
#include <functional>
#include <QHttpServerResponse>
#include <QHttpServerResponder>
class AccountSession;

class RemoteHttpServer;
class QHttpServerRequest;
class QHttpServerResponse;

class RemoteAccess final : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantMap settings READ settings NOTIFY changed)
    Q_PROPERTY(QString revision READ revision NOTIFY changed)
    Q_PROPERTY(QString status READ status NOTIFY changed)
    Q_PROPERTY(QStringList addresses READ addresses NOTIFY changed)
    Q_PROPERTY(QString tunnelStatus READ tunnelStatus NOTIFY changed)
  public:
    explicit RemoteAccess(const QString &settingsFile, QObject *parent = nullptr);
    ~RemoteAccess() override;
    QVariantMap settings() const;
    QString revision() const {return m_revision;}
    QStringList addresses() const;
    Q_INVOKABLE QVariantList lanInterfaces() const;
    QString status() const
    {
        return m_status;
    }
    QString tunnelStatus() const
    {
        return m_tunnelStatus;
    }
    void restore();
    void setAccounts(AccountSession *accounts);
    using Send=std::function<void(QHttpServerResponse)>;
    using Deferred=std::function<void(Send)>;
    using Stream=std::function<void(QHttpServerResponder &&)>;
    bool isListening() const { return bool(m_listener); }
    void setBridge(QObject *bridge)
    {
        m_bridge = bridge;
    }
    Q_INVOKABLE QString apply(const QVariantMap &options, const QString &password);
  signals:
    void changed();

  private:
    struct Session
    {
        QByteArray csrf;
        qint64 expires;
        bool local;
        QString actor,role;
        QJsonObject info() const;
        bool permits(const QString &kind) const;
    };
    struct Attempts
    {
        int count = 0;
        qint64 expires = 0;
    };
    struct Listener;
    std::unique_ptr<Listener> makeListener(const QJsonObject &options, QString &error);
    QHttpServerResponse handle(const QHttpServerRequest &request,Deferred &defer,Stream &stream);
    struct Subscriber {
        QByteArray key;
        qint64 deadline;
        qint64 bytes=0;
        std::shared_ptr<QHttpServerResponder> tx;
        QMetaObject::Connection disconnect;
    };
    void publish();
    void closeStreams(const QByteArray &key={});
    QList<Subscriber> m_subscribers;
    QTimer m_publish;
    QString m_lastRevision;
    qint64 m_pingAt=0;
    QPointer<AccountSession> m_accounts;
    int m_accountEpoch=0;
    QSet<QHostAddress> m_verifying;
    QJsonObject invoke(const QString &action, const QJsonObject &arguments);
    QJsonObject overview(bool local) const;
    bool forwardedSecure(const QHttpServerRequest &request) const;
    void endSession(const QByteArray &key);
    void expire();
    void startTunnel();
    void stopTunnel();
    QString validate(const QJsonObject &options) const;
    QString m_file, m_status, m_tunnelStatus, m_revision;
    QPointer<QObject> m_bridge;
    QJsonObject m_options;
    std::unique_ptr<Listener> m_listener;
    QHash<QByteArray, Session> m_sessions;
    QHash<QHostAddress, Attempts> m_attempts;
    QTimer m_timer, m_restart;
    QProcess m_frpc;
    bool m_tunnelWanted = false;
    bool m_tokenUnavailable = false;
};
