#pragma once

#include "extensionprocess.h"
#include <QHash>
#include <QPointer>
#include <QSet>

// Own the hosts, subscriptions and routes for one workspace. All registry
// changes run on the Qt event loop. A restarted project gets a new identity.
class StudioRouter : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QObject *source READ source WRITE setSource NOTIFY sourceChanged)
public:
    using QObject::QObject;
    QObject *source() const { return m_source; }
    void setSource(QObject *source);
    Q_INVOKABLE QString fingerprint(const QVariantMap &data) const;
    Q_INVOKABLE QString authorization(const QVariantMap &deployment, const QString &binding) const;
    Q_INVOKABLE ExtensionProcess *reserve(const QString &id, bool inspect);
    Q_INVOKABLE void inspect(ExtensionProcess *host, const QString &source, const QString &runtime);
    Q_INVOKABLE void start(ExtensionProcess *host, QVariantMap input, const QVariantMap &deployment,
                           const QString &binding, const QString &expected, bool developer);
    Q_INVOKABLE void started(ExtensionProcess *host);
    Q_INVOKABLE bool canRequest(const QString &id, const QString &action) const;
    Q_INVOKABLE bool canOperate(ExtensionProcess *host, bool developer, bool operatorAccess, const QString &approved) const;
    Q_INVOKABLE QVariantList definitions(ExtensionProcess *host) const;
    Q_INVOKABLE QVariantList handlers(const QString &action, const QString &line, const QString &target) const;
    Q_INVOKABLE void release(ExtensionProcess *host);
    Q_INVOKABLE void updateDevices(const QVariantList &devices);
    Q_INVOKABLE void frame(const QString &key, const QString &text, const QString &hex, const QString &value,
                           const QString &requestTag = {});
    Q_INVOKABLE bool provides(ExtensionProcess *host, const QString &name) const;
    Q_INVOKABLE void call(ExtensionProcess *host, int ticket, const QVariantMap &body);
    Q_INVOKABLE int routeCount() const { return m_routes.size(); }
    Q_INVOKABLE QVariantMap statistics(const QString &id) const;
    Q_INVOKABLE void prune(const QString &runtime, const QVariantMap &deployments);
signals:
    void sourceChanged();
    void maintenance(const QString &message);
private slots:
    void reading(const QString &key, const QString &value, const QString &error, double sampledAt, bool polling);
private:
    struct Host {
        QString id;
        bool inspect = false;
        bool started = false;
        bool debug = false;
        QString hash;
        QHash<QString,QVariantMap> hooks;
        QSet<QString> keys, services;
    };
    struct Route {
        ExtensionProcess *from, *to;
        int ticket;
    };
    QPointer<QObject> m_source;
    QHash<ExtensionProcess *, Host> m_hosts;
    QHash<QString, ExtensionProcess *> m_projects, m_checks;
    QHash<int, Route> m_routes;
    int m_sequence = 0;
    qint64 m_registration = 0;
    QSet<ExtensionProcess *> m_all, m_errors, m_frames;
    QHash<QString, QSet<ExtensionProcess *>> m_watch;
    QHash<QString, QVariant> m_values;
    void snapshot(const QVariantList &devices);
    bool receive(ExtensionProcess *host, const QVariantMap &packet);
    void cancel(ExtensionProcess *host, int ticket);
    void finish(ExtensionProcess *host, const QVariantMap &packet);
    QVariantList providers() const;
};
