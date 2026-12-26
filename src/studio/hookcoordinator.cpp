#include "hookcoordinator.h"

#include <QUuid>
#include <limits>
#include <utility>

HookCoordinator::HookCoordinator(QObject *parent) : QObject(parent)
{
    m_timer.setSingleShot(true);
    m_timer.setTimerType(Qt::PreciseTimer);
    connect(&m_timer, &QTimer::timeout, this, &HookCoordinator::expire);
}

void HookCoordinator::setTimeoutMs(int ms)
{
    if (ms <= 0 || ms == m_timeout) return;
    m_timeout = ms;
    emit timeoutChanged();
}

QString HookCoordinator::begin(const QString &action, const QString &line, const QString &target,
                               QObject *caller, int ticket)
{
    const QStringList scope{action, line, target};
    if (m_scopes.contains(scope)) return {};
    const auto id = QUuid::createUuid().toString(QUuid::WithoutBraces);
    m_operations.insert(id, Operation{scope, caller, ticket, {}});
    m_scopes.insert(scope);
    emit activityChanged();
    return id;
}

QString HookCoordinator::cancellation(const QString &id) const
{
    // A completed single-station command can still have a status retry.
    return m_operations.value(id).cancelled;
}

bool HookCoordinator::beginAfter(const QString &id)
{
    auto it = m_operations.find(id);
    if (it == m_operations.end() || it->reporting) return false;
    it->reporting = true;
    return true;
}

void HookCoordinator::finish(const QString &id)
{
    auto it = m_operations.find(id);
    if (it == m_operations.end() || !it->reporting) return;
    m_scopes.remove(it->scope);
    m_operations.erase(it);
    emit activityChanged();
}

int HookCoordinator::open(const QString &id, QObject *owner, bool replace)
{
    const auto op = m_operations.constFind(id);
    if (!owner || op == m_operations.cend() || (!op->reporting && !op->cancelled.isEmpty())) return 0;
    // The regular service router uses negative IDs. Never collide after wrap.
    do {
        if (m_route == std::numeric_limits<int>::max()) m_route = 0;
        ++m_route;
    } while (m_calls.contains(m_route));
    const int route = m_route;
    m_calls.insert(route, Call{id, owner, replace ? Stage::Replace : Stage::Waiting,
                               QDeadlineTimer(m_timeout, Qt::PreciseTimer)});
    schedule();
    emit activityChanged();
    return route;
}

bool HookCoordinator::leased(int route, QObject *owner) const
{
    const auto it = m_calls.constFind(route);
    return owner && it != m_calls.cend() && it->owner == owner && !it->deadline.hasExpired()
        && m_operations.contains(it->id) && cancellation(it->id).isEmpty();
}

bool HookCoordinator::forward(int route, QObject *owner, const QString &id)
{
    auto it = m_calls.find(route);
    if (it == m_calls.end() || it->id != id || it->stage != Stage::Replace || !leased(route, owner))
        return false;
    // Nested callbacks have their own deadline. A submitted device write must
    // finish with its actual receipt, even when it outlives the outer timeout.
    it->stage = Stage::Forwarded;
    it->deadline = QDeadlineTimer(QDeadlineTimer::Forever);
    schedule();
    return true;
}

void HookCoordinator::resume(int route)
{
    auto it = m_calls.find(route);
    if (it == m_calls.end() || it->stage != Stage::Forwarded) return;
    it->stage = Stage::Waiting;
    it->deadline = QDeadlineTimer(m_timeout, Qt::PreciseTimer);
    schedule();
}

bool HookCoordinator::complete(int route, QObject *owner)
{
    const auto it = m_calls.find(route);
    if (!owner || it == m_calls.end() || it->owner != owner) return false;
    if (it->deadline.hasExpired()) {
        abort(route, "Hook 执行超时");
        return false;
    }
    m_calls.erase(it);
    schedule();
    emit activityChanged();
    return true;
}

void HookCoordinator::abort(int route, const QString &reason)
{
    if (!m_calls.remove(route)) return;
    schedule();
    emit activityChanged();
    emit aborted(route, reason);
}

void HookCoordinator::cancel(const QString &id, const QString &reason)
{
    auto it = m_operations.find(id);
    if (it == m_operations.end() || !it->cancelled.isEmpty()) return;
    it->cancelled = reason;
    // The abort handler can finish an operation and open an After call.
    const auto routes = m_calls.keys();
    for (int route : routes)
        if (m_calls.value(route).id == id) abort(route, reason);
}

void HookCoordinator::cancelStarts(const QString &line, const QString &station)
{
    const auto snapshot = m_operations;
    for (auto it = snapshot.cbegin(); it != snapshot.cend(); ++it) {
        const auto &scope = it->scope;
        if (!it->reporting && scope[1] == line && (station.isEmpty() || scope[2].isEmpty() || scope[2] == station)
                && (scope[0] == "整线启动" || scope[0] == "工站启动"))
            cancel(it.key(), "启动已被停止指令撤销");
    }
}

void HookCoordinator::cancelInvoke(QObject *caller, int ticket)
{
    if (!caller) return;
    const auto snapshot = m_operations;
    for (auto it = snapshot.cbegin(); it != snapshot.cend(); ++it)
        if (it->caller == caller && it->ticket == ticket) cancel(it.key(), "调用已取消");
}

void HookCoordinator::release(QObject *host)
{
    if (!host) return;
    const auto snapshot = m_operations;
    for (auto it = snapshot.cbegin(); it != snapshot.cend(); ++it)
        if (it->caller == host) cancel(it.key(), "调用工程已停止");
    const auto routes = m_calls.keys();
    for (int route : routes)
        if (m_calls.value(route).owner == host) abort(route, "Hook 工程已停止");
}

void HookCoordinator::expire()
{
    const auto routes = m_calls.keys();
    for (int route : routes) {
        const auto it = m_calls.constFind(route);
        if (it != m_calls.cend() && it->deadline.hasExpired()) abort(route, "Hook 执行超时");
    }
    schedule();
}

void HookCoordinator::schedule()
{
    QDeadlineTimer nearest(QDeadlineTimer::Forever);
    for (const auto &call : std::as_const(m_calls))
        if (call.deadline < nearest) nearest = call.deadline;
    if (nearest.isForever()) m_timer.stop();
    else m_timer.start(int(nearest.remainingTime()));
}
