#pragma once

#include <QObject>
#include <functional>
#include <QElapsedTimer>
#include <QJsonArray>
#include <QVariantList>

// Desktop accounts belong to the current OS user, independently of field projects and HTTP.
class AccountSession : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool configured READ configured NOTIFY changed)
    Q_PROPERTY(QString user READ user NOTIFY changed)
    Q_PROPERTY(QString role READ role NOTIFY changed)
    Q_PROPERTY(QStringList roleNames READ roleNames CONSTANT)
    Q_PROPERTY(QStringList recentUsers READ recentUsers NOTIFY changed)
    Q_PROPERTY(QString avatar READ avatar NOTIFY changed)
    Q_PROPERTY(bool canOperate READ canOperate NOTIFY changed)
    Q_PROPERTY(bool canConfigure READ canConfigure NOTIFY changed)
    Q_PROPERTY(bool administrator READ administrator NOTIFY changed)
    Q_PROPERTY(bool hasRecoveryCode READ hasRecoveryCode NOTIFY changed)
    Q_PROPERTY(QVariantList accounts READ accounts NOTIFY changed)
    Q_PROPERTY(bool busy READ busy NOTIFY changed)
    Q_PROPERTY(QString problem READ problem NOTIFY changed)
public:
    explicit AccountSession(QObject *parent=nullptr);
    explicit AccountSession(const QString &path, QObject *parent=nullptr);
    bool configured() const { return !m_rows.isEmpty() || !m_problem.isEmpty(); }
    QString user() const { return m_user; }
    QString role() const { return m_role; }
    QStringList roleNames() const;
    QStringList recentUsers() const;
    Q_INVOKABLE void restoreLoginHistory(const QStringList &names);
    QString avatar() const;
    QString updateAvatar(const QByteArray &png);
    Q_INVOKABLE QString resetAvatar() { return updateAvatar({}); }
    QString problem() const { return m_problem; }
    bool administrator() const { return m_role=="管理员"; }
    bool hasRecoveryCode() const;
    bool canConfigure() const { return administrator() || m_role=="工程师"; }
    bool canOperate() const { return canConfigure() || m_role=="操作员"; }
    bool busy() const { return m_busy; }
    QVariantList accounts() const;
    // Snapshot a verifier for the HTTP worker without changing the desktop identity.
    std::function<QVariantMap()> remoteLogin(const QString &name,const QString &password) const;
    Q_INVOKABLE void login(QString name,QString password);
    Q_INVOKABLE void setup(QString name,QString password);
    Q_INVOKABLE void logout();
    Q_INVOKABLE void changePassword(QString current,QString password);
    Q_INVOKABLE void generateRecoveryCode(QString current);
    Q_INVOKABLE void recoverPassword(QString name,QString code,QString password);
    Q_INVOKABLE void saveAccount(QString name,QString role,QString password,bool enabled,bool creating);
    Q_INVOKABLE void removeAccount(QString name);
signals:
    void changed();
    void credentialsChanged();
    void result(QString error);
    // Delivered only to the active form, once, after the account file commits.
    void recoveryCodeIssued(QString code);
    void audit(QString actor,QString action);
private:
    int indexOf(const QString &name) const;
    void submit(QString action,QString name,QString password,QString role={},bool enabled=true,QString current={});
    QString persist(const QJsonArray &rows);
    QString persist(const QJsonArray &rows, const QStringList &recent);
    void loadHistory(const QStringList &names);
    QStringList m_recent;
    bool m_legacyHistory=false;
    QString m_path, m_user, m_role, m_problem;
    QJsonArray m_rows;
    bool m_busy=false;
    int m_generation=0, m_failures=0;
    QElapsedTimer m_cooldown;
};
