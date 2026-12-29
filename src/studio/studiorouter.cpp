#include "studiorouter.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QQmlEngine>

namespace {
bool validVersion(const QString &version)
{
    static const QRegularExpression digest("^[0-9A-F]{64}$");
    return digest.match(version).hasMatch();
}
}

void StudioRouter::setSource(QObject *source)
{
    if (source==m_source) return;
    if (m_source) disconnect(m_source,nullptr,this,nullptr);
    m_source = source;
    if (source) connect(source,SIGNAL(readingApplied(QString,QString,QString,double,bool)),
                        this,SLOT(reading(QString,QString,QString,double,bool)));
    emit sourceChanged();
}

QString StudioRouter::fingerprint(const QVariantMap &data) const
{
    const auto bytes = QJsonDocument::fromVariant(data).toJson(QJsonDocument::Compact);
    return QString::fromLatin1(QCryptographicHash::hash(bytes,QCryptographicHash::Sha256).toHex());
}

QString StudioRouter::authorization(const QVariantMap &deployment, const QString &binding) const
{
    const auto version = deployment.value("version").toString();
    if (!validVersion(version) || binding.isEmpty() || deployment.value("binding")!=binding) return {};
    return fingerprint({{"version",version},{"binding",binding}});
}

ExtensionProcess *StudioRouter::reserve(const QString &id, bool inspect)
{
    auto &registry = inspect ? m_checks : m_projects;
    if (id.isEmpty() || registry.contains(id)) return nullptr;
    auto *host = new ExtensionProcess(this);
    QQmlEngine::setObjectOwnership(host,QQmlEngine::CppOwnership);
    registry.insert(id,host);
    auto &entry = m_hosts[host];
    entry.id = id;
    entry.inspect = inspect;
    if (!inspect) host->consume = [this,host](const QVariantMap &p) { return receive(host,p); };
    connect(host,&ExtensionProcess::exited,this,[this,host] {
        release(host);
        host->deleteLater();
    });
    return host;
}

void StudioRouter::inspect(ExtensionProcess *host, const QString &source, const QString &runtime)
{
    if (!m_hosts.contains(host) || !m_hosts[host].inspect) return;
    host->launch(true,{{"id",m_hosts[host].id},{"source",source},{"runtime",runtime}});
}

bool StudioRouter::canRequest(const QString &id, const QString &action) const
{
    const auto it = m_hosts.constFind(m_projects.value(id));
    if (action=="stop") return it!=m_hosts.cend();
    if (m_checks.contains(id)) return false;
    if (action=="restart") return it!=m_hosts.cend() && it->started && !it->debug;
    return it==m_hosts.cend() && (action=="start" || action=="debug");
}

bool StudioRouter::canOperate(ExtensionProcess *host, bool developer, bool operatorAccess, const QString &approved) const
{
    const auto it = m_hosts.constFind(host);
    if (it==m_hosts.cend() || it->inspect) return false;
    return developer || (operatorAccess && !it->debug && !approved.isEmpty() && approved==it->hash);
}

void StudioRouter::start(ExtensionProcess *host, QVariantMap input, const QVariantMap &deployment,
                         const QString &binding, const QString &expected, bool developer)
{
    if (!m_hosts.contains(host) || m_hosts[host].inspect) return;
    const auto hash = authorization(deployment,binding);
    const bool debug = input.value("debug").toBool();
    if (hash.isEmpty() || (expected.isEmpty() ? !developer : (debug || hash!=expected))) {
        host->fail("运行版本、现场绑定或工程授权已变化");
        return;
    }
    input.insert("id",m_hosts[host].id);
    m_hosts[host].debug = debug;
    m_hosts[host].hash = hash;
    input.insert("version",deployment.value("version"));
    snapshot(input.value("devices").toList());
    host->launch(false,input);
}

void StudioRouter::started(ExtensionProcess *host)
{
    if (m_hosts.contains(host)) m_hosts[host].started = true;
}

void StudioRouter::release(ExtensionProcess *host)
{
    if (!m_hosts.contains(host)) return;
    const auto entry = m_hosts.take(host);
    if (entry.inspect) {
        m_checks.remove(entry.id);
        return;
    }
    m_projects.remove(entry.id);
    m_all.remove(host);
    m_errors.remove(host);
    m_frames.remove(host);
    for (const auto &key : entry.keys)
        if (m_watch[key].remove(host) && m_watch[key].isEmpty()) m_watch.remove(key);
    if (m_projects.isEmpty()) m_values.clear();
    for (auto it=m_routes.begin();it!=m_routes.end();) {
        const auto r = it.value();
        if (r.from==host && r.to!=host)
            r.to->send({{"op","serviceCancel"},{"route",it.key()}});
        if (r.to==host && r.from!=host)
            r.from->send({{"op","return"},{"ticket",r.ticket},{"code","ServiceUnavailable"},{"error","服务工程已停止"}});
        if (r.from==host || r.to==host) it=m_routes.erase(it);
        else ++it;
    }
}

void StudioRouter::snapshot(const QVariantList &devices)
{
    m_values.clear();
    for (const auto &device : devices) {
        const auto points = device.toMap().value("points").toList();
        for (const auto &p : points) {
            const auto point = p.toMap();
            m_values.insert(point.value("key").toString(),point.value("value"));
        }
    }
}

void StudioRouter::updateDevices(const QVariantList &devices)
{
    if (m_projects.isEmpty()) return;
    snapshot(devices);
    for (auto *host : std::as_const(m_projects)) host->send({{"op","devices"},{"devices",devices}});
}

void StudioRouter::reading(const QString &key, const QString &value, const QString &error,
                           double sampledAt, bool polling)
{
    if (m_projects.isEmpty()) return;
    const bool failed = !error.isEmpty();
    m_values.insert(key,failed ? QVariant() : QVariant(value));
    const auto watchers = m_watch.constFind(key);
    const bool notifyErrors = failed && polling && !m_errors.isEmpty();
    if (watchers==m_watch.cend() && m_all.isEmpty() && !notifyErrors) return;

    const StudioReading item{key,value,error,qint64(sampledAt),polling};
    for (auto *host : std::as_const(m_all)) host->enqueue(item);
    if (watchers!=m_watch.cend())
        for (auto *host : *watchers) if (!m_all.contains(host)) host->enqueue(item);
    if (notifyErrors)
        for (auto *host : std::as_const(m_errors))
            if (!m_all.contains(host) && (watchers==m_watch.cend() || !watchers->contains(host))) host->enqueue(item);
}

void StudioRouter::frame(const QString &key, const QString &text, const QString &hex, const QString &value,
                         const QString &requestTag)
{
    if (m_projects.isEmpty()) return;
    m_values.insert(key,value);
    auto targets = m_frames;
    targets.unite(m_watch.value(key));
    QVariantMap packet{{"op","frame"},{"key",key},{"text",text},{"hex",hex},{"value",value},
                       {"timestamp",QDateTime::currentMSecsSinceEpoch()}};
    if (!requestTag.isEmpty()) packet.insert("requestTag",requestTag);
    for (auto *host : std::as_const(targets)) host->send(packet);
}

QVariantMap StudioRouter::statistics(const QString &id) const
{
    const auto host = m_projects.value(id);
    if (!host) return {};
    return {{"keys",m_hosts.value(host).keys.size()},{"all",m_all.contains(host)},
            {"readings",host->readings},{"batches",host->batches}};
}

void StudioRouter::prune(const QString &runtime, const QVariantMap &deployments)
{
    if (runtime.isEmpty() || !QDir(runtime).exists()) return;
    QStringList retained;
    for (const auto &d : deployments) {
        const auto version = d.toMap().value("version").toString();
        if (!validVersion(version)) return; // Incomplete state cannot prove what may be discarded.
        retained.append(version);
    }
    auto *job = new ExtensionProcess(this);
    connect(job,&ExtensionProcess::packet,this,[this](const QVariantMap &p) {
        if (!p.value("message").toString().isEmpty()) emit maintenance(p.value("message").toString());
    });
    connect(job,&ExtensionProcess::exited,this,[this,job](const QString &error) {
        if (!error.isEmpty()) emit maintenance(error);
        job->deleteLater();
    });
    job->launch(true,{{"runtime",runtime},{"retained",retained}});
}
