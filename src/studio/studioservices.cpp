#include "studiorouter.h"

#include <QJsonDocument>
#include <QJsonObject>
#include <algorithm>
#include <limits>

namespace {
bool privateService(const QString &name)
{
    return name.startsWith("@hook/") || name.startsWith("@body/");
}

QVariantMap hookDefinition(const QString &name)
{
    const auto d = QJsonDocument::fromJson(name.mid(6).toUtf8()).object();
    const auto phase = d.value("phase").toString();
    if ((phase!="before" && phase!="after" && phase!="replace") ||
        d.value("action").toString().trimmed().isEmpty() ||
        !d.value("lineId").isString() || !d.value("targetId").isString() ||
        d.value("priority")!=QJsonValue(d.value("priority").toInt()) ||
        d.value("index")!=QJsonValue(d.value("index").toInt())) return {};
    QVariantMap result;
    for (const auto field : {"phase","action","lineId","targetId","priority","index"})
        result.insert(field,d.value(field).toVariant());
    const auto owner=d.value("slotTemplate").toString(), slot=d.value("slotKey").toString();
    if (owner.isEmpty()!=slot.isEmpty()) return {};
    if (!owner.isEmpty()) {
        result.insert("slotTemplate",owner);
        result.insert("slotKey",slot);
    }
    return result;
}
}

bool StudioRouter::provides(ExtensionProcess *host, const QString &name) const
{
    const auto it = m_hosts.constFind(host);
    return it!=m_hosts.cend() && it->services.contains(name);
}

QVariantList StudioRouter::definitions(ExtensionProcess *host) const
{
    QVariantList result;
    const auto it = m_hosts.constFind(host);
    if (it!=m_hosts.cend())
        for (const auto &hook : it->hooks) result.append(hook);
    return result;
}

QVariantList StudioRouter::handlers(const QString &action, const QString &line, const QString &target) const
{
    QVariantList result;
    for (const auto &host : m_hosts) {
        for (const auto &hook : host.hooks) {
            const auto lineId = hook.value("lineId").toString();
            const auto targetId = hook.value("targetId").toString();
            if (hook.value("action")==action && (lineId.isEmpty() || lineId==line) &&
                (targetId.isEmpty() || targetId==target)) result.append(hook);
        }
    }
    std::sort(result.begin(),result.end(),[](const QVariant &x,const QVariant &y) {
        const auto a=x.toMap(), b=y.toMap();
        if (a.value("priority")!=b.value("priority")) return a.value("priority").toInt()<b.value("priority").toInt();
        if (a.value("project")!=b.value("project")) return a.value("project").toString()<b.value("project").toString();
        return a.value("index").toInt()<b.value("index").toInt();
    });
    return result;
}

QVariantList StudioRouter::providers() const
{
    QVariantList list;
    for (const auto &entry : m_hosts) {
        if (!entry.started) continue;
        for (const auto &name : entry.services)
            if (!privateService(name)) list.append(QVariantMap{{"project",entry.id},{"name",name}});
    }
    return list;
}

void StudioRouter::call(ExtensionProcess *host, int ticket, const QVariantMap &body)
{
    if (!m_hosts.contains(host)) return;
    auto reply = [host,ticket](const QString &code, const QString &error, const QString &value={}) {
        host->send({{"op","return"},{"ticket",ticket},{"code",code},{"error",error},{"value",value}});
    };
    if (body.value("op")=="services")
        return reply({},{},QString::fromUtf8(QJsonDocument::fromVariant(providers()).toJson(QJsonDocument::Compact)));
    const auto project = body.value("project").toString();
    const auto name = body.value("name").toString();
    if (privateService(name)) return reply("AccessDenied","不能直接调用内部 Hook 服务");
    auto *to = m_projects.value(project);
    if (!provides(to,name) || !m_hosts[to].started)
        return reply("ServiceUnavailable","服务未运行或未注册 · "+project+" / "+name);

    // Hook continuations have positive IDs and can only be resolved by their owner.
    do {
        if (m_sequence==std::numeric_limits<int>::min()) m_sequence=0;
        --m_sequence;
    } while (m_routes.contains(m_sequence));
    m_routes.insert(m_sequence,{host,to,ticket});
    to->send({{"op","service"},{"route",m_sequence},{"name",name},{"payload",body.value("payload")}});
}

void StudioRouter::cancel(ExtensionProcess *host, int ticket)
{
    for (auto it=m_routes.begin();it!=m_routes.end();++it) {
        if (it->from!=host || it->ticket!=ticket) continue;
        it->to->send({{"op","serviceCancel"},{"route",it.key()}});
        m_routes.erase(it);
        return;
    }
}

void StudioRouter::finish(ExtensionProcess *host, const QVariantMap &p)
{
    const auto it = m_routes.find(p.value("route").toInt());
    if (it==m_routes.end() || it->to!=host) return;
    const auto r = *it;
    m_routes.erase(it);
    const auto error = p.value("error").toString();
    r.from->send({{"op","return"},{"ticket",r.ticket},{"code",error.isEmpty()?"":"ServiceError"},
                  {"error",error},{"value",p.value("value")}});
}

bool StudioRouter::receive(ExtensionProcess *host, const QVariantMap &p)
{
    const auto op = p.value("op").toString();
    auto it = m_hosts.find(host);
    if (it==m_hosts.end()) return op!="log";
    if (op=="observe") {
        if (p.value("samples").toBool() || p.value("changes").toBool()) m_all.insert(host);
        if (p.value("errors").toBool()) m_errors.insert(host);
        if (p.value("frames").toBool() || p.value("changes").toBool()) m_frames.insert(host);
        return true;
    }
    if (op=="watch") {
        const auto key = p.value("key").toString();
        if (p.value("enabled").toBool()) {
            it->keys.insert(key);
            m_watch[key].insert(host);
            host->send({{"op","baseline"},{"key",key},{"value",m_values.value(key)},{"ticket",p.value("ticket").toInt()}});
        } else if (it->keys.remove(key)) {
            m_watch[key].remove(host);
            if (m_watch[key].isEmpty()) m_watch.remove(key);
        }
        return true;
    }
    if (op=="serviceRegister" || op=="serviceRemove") {
        const auto name = p.value("name").toString();
        const bool add = op=="serviceRegister";
        const bool hook = name.startsWith("@hook/");
        auto definition = hook ? hookDefinition(name) : QVariantMap{};
        if (name.trimmed().isEmpty() || (hook && definition.isEmpty()) || it->services.contains(name)==add) {
            host->fail("服务或 Hook 注册信息无效");
            return true;
        }
        if (add) it->services.insert(name);
        else it->services.remove(name);
        if (hook) {
            if (add) {
                definition.insert("registration",++m_registration);
                definition.insert("project",it->id);
                definition.insert("service",name);
                it->hooks.insert(name,definition);
            } else it->hooks.remove(name);
            emit host->packet({{"op","hookChanged"}});
        }
        return true;
    }
    if (op=="invoke" && !p.value("hook").toInt()) {
        const auto body = p.value("body").toMap();
        if (body.value("op")=="services" || (body.value("op")=="call" && body.value("project")!="@workbench")) {
            call(host,p.value("ticket").toInt(),body);
            return true;
        }
    }
    if (op=="cancelInvoke") cancel(host,p.value("ticket").toInt());
    if (op=="serviceResult" && p.value("route").toInt()<0) {
        finish(host,p);
        return true;
    }
    return false;
}
