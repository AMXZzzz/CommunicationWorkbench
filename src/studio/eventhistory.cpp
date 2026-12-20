#include "eventhistory.h"
#include <QDateTime>
#include <QJsonDocument>
#include <QJsonValue>
#include <QSet>

namespace {
constexpr qsizetype MaxRows = 500;
constexpr qsizetype MaxText = 128 * 1024;
constexpr qsizetype Budget = 8 * 1024 * 1024;

QString typeName(const QString &type)
{
    static const QMap<QString, QString> names = {
        {"System.String","string"}, {"System.Int32","int"}, {"System.Int64","long"},
        {"System.Single","float"}, {"System.Double","double"}, {"System.Decimal","decimal"},
        {"System.Boolean","bool"}, {"System.Byte[]","byte[]"}
    };
    return names.value(type, type);
}

QString decode(const QString &raw, const QString &type)
{
    if (raw.startsWith('"')) {
        const auto value = QJsonValue::fromJson(raw.toUtf8());
        if (!value.isString()) return raw;
        if (type == "byte[]")
            return QString::fromLatin1(QByteArray::fromBase64(value.toString().toLatin1()).toHex(' ').toUpper());
        return value.toString();
    }
    // Decode escaped text in objects without converting integer/decimal tokens to doubles.
    if (!raw.startsWith('{') && !raw.startsWith('[')) return raw;
    QString result;
    for (qsizetype i = 0; i < raw.size(); ++i) {
        if (raw[i] != '"') {
            result += raw[i];
            if (raw[i] == ':' || raw[i] == ',') result += ' ';
            continue;
        }
        const qsizetype start = i++;
        while (i < raw.size() && raw[i] != '"') {
            if (raw[i] == '\\') ++i;
            ++i;
        }
        if (i >= raw.size()) return raw;
        const auto token = QJsonValue::fromJson(raw.mid(start, i - start + 1).toUtf8());
        if (!token.isString()) return raw;
        result += QString::fromUtf8(token.toJson(QJsonDocument::Compact));
    }
    return result;
}

const QMap<QString, QString> labels = {
    {"waiting","等待回执"}, {"queued","排队中"}, {"running","执行中"}, {"returned","回调返回"},
    {"none","无订阅"}, {"full","队列已满"}, {"failed","回调异常"}, {"mismatch","类型不符"},
    {"cancelled","已取消"}, {"interrupted","已中断"}
};

int priority(const QString &state)
{
    if (state == "none") return 0;
    if (state == "returned") return 1;
    if (state == "waiting") return 2;
    if (state == "queued") return 3;
    if (state == "running") return 4;
    return 5;
}

bool pending(const QString &state)
{
    const int rank = priority(state);
    return rank >= 2 && rank <= 4;
}
}

void EventHistory::trim()
{
    while (!m_live.isEmpty() && (m_live.size() > MaxRows || m_cost > Budget)) {
        m_cost -= m_live.first().cost;
        m_live.erase(m_live.begin());
    }
}

qint64 EventHistory::capture(const QString &publisher, const QVariantMap &event, const QStringList &targets)
{
    Event e;
    e.seq = ++m_serial;
    e.stamp = QDateTime::currentDateTime().toString("hh:mm:ss.zzz");
    e.publisher = publisher;
    e.topic = event.value("topic").toString();
    e.type = typeName(event.value("valueType").toString());
    const auto raw = event.value("payload").toString();
    e.bytes = raw.toUtf8().size();
    e.truncated = raw.size() > MaxText;
    e.raw = raw.left(MaxText);
    e.value = e.truncated ? e.raw : decode(e.raw, e.type);
    e.preview = e.value.left(110).simplified();
    if (e.value.size() > 110 || e.truncated) e.preview += QStringLiteral("…");
    for (const auto &id : targets) e.targets.insert(id, Target{});
    e.cost = 512 + 2 * (e.raw.size() + e.value.size() + e.topic.size() + e.type.size()) + 128 * e.targets.size();
    m_cost += e.cost;
    m_live.insert(e.seq, e);
    trim();
    ++m_revision;
    return m_serial;
}

void EventHistory::report(const QString &project, const QVariantMap &r)
{
    auto it = m_live.find(r.value("trace").toLongLong());
    if (it == m_live.end()) return;
    auto target = it->targets.find(project);
    if (target == it->targets.end() || target->stopped) return;
    const int count = r.value("count").toInt();
    const int slot = r.value("slot").toInt();
    const auto state = r.value("state").toString();
    if (target->count >= 0 && count != target->count) return;
    if (state == "none") {
        if (count || slot || target->count == 0) return;
    } else {
        if (slot < 1 || slot > count || !labels.contains(state) || state == "waiting") return;
        const auto previous = target->callbacks.value(slot);
        // A fast async reader can start or finish before the writer reports admission.
        if (!previous.state.isEmpty() && (!pending(previous.state) ||
            state == previous.state || state == "queued")) return;
        const Callback cb{state, r.value("method").toString().left(256),
                          r.value("detail").toString().left(513), r.value("ms").toDouble()};
        const auto cost = (previous.state.isEmpty() ? 128 : 0) +
            2 * (cb.method.size() + cb.detail.size() - previous.method.size() - previous.detail.size());
        it->cost += cost;
        m_cost += cost;
        target->callbacks.insert(slot, cb);
    }
    target->count = count;
    trim();
    ++m_revision;
}

void EventHistory::release(const QString &project)
{
    for (auto &e : m_live) {
        auto target = e.targets.find(project);
        if (target == e.targets.end() || target->stopped) continue;
        target->stopped = true;
        for (auto &cb : target->callbacks)
            if (pending(cb.state)) cb.state = "interrupted";
    }
    ++m_revision;
}

void EventHistory::clear()
{
    m_live.clear();
    m_frozen.clear();
    m_cost = 0;
    // Never reuse a trace number. Outstanding callbacks may still send receipts.
    m_clearedAt = m_frozenAt = m_serial;
    ++m_revision;
}

void EventHistory::pause(bool frozen)
{
    if (m_paused == frozen) return;
    m_paused = frozen;
    m_frozenAt = m_serial;
    m_frozen = frozen ? m_live : History{};
    ++m_revision;
}

QVariantMap EventHistory::Event::describe(bool detailed) const
{
    QStringList receivers;
    QVariantList deliveries;
    QString state = "none";
    for (auto t = targets.cbegin(); t != targets.cend(); ++t) {
        if (t->count > 0) receivers.append(t.key());
        auto record = [&](int slot, const Callback &cb) {
            if (priority(cb.state) > priority(state)) state = cb.state;
            if (detailed) deliveries.append(QVariantMap{
                {"project",t.key()}, {"slot",slot}, {"method",cb.method}, {"code",cb.state},
                {"state",labels.value(cb.state)}, {"ms",cb.ms}, {"detail",cb.detail}});
        };
        if (t->count < 0 || t->count > t->callbacks.size())
            record(0, {t->stopped ? "interrupted" : "waiting", {},
                       t->count < 0 ? QStringLiteral("尚未收到订阅信息")
                                    : QStringLiteral("尚缺 %1 个回执").arg(t->count - t->callbacks.size())});
        for (auto c = t->callbacks.cbegin(); c != t->callbacks.cend(); ++c) record(c.key(), c.value());
    }
    const QString kind = pending(state) ? "pending" : priority(state) == 5 ? "issue" : state;
    QVariantMap row{{"seq",seq}, {"stamp",stamp}, {"topic",topic}, {"publisher",publisher},
                    {"receivers",receivers}, {"type",type}, {"preview",preview}, {"state",labels.value(state)}, {"kind",kind}};
    if (detailed) {
        row.insert("deliveries", deliveries);
        row.insert("value", value);
        row.insert("raw", raw);
        row.insert("bytes", bytes);
        row.insert("truncated", truncated);
    }
    return row;
}

QVariantMap EventHistory::snapshot(const QString &topic, const QString &project,
                                   const QString &kind, const QString &search) const
{
    const auto &history = display();
    QSet<QString> topics, projects;
    QVariantList rows;
    int issues = 0, waiting = 0, unhandled = 0;
    auto matches = [&](const QString &s){ return s.contains(search, Qt::CaseInsensitive); };
    for (auto it = history.cend(); it != history.cbegin();) {
        const auto &e = *--it;
        topics.insert(e.topic);
        projects.insert(e.publisher);
        auto row = e.describe(false);
        const auto receivers = row.value("receivers").toStringList();
        for (const auto &id : receivers) projects.insert(id);
        const auto status = row.value("kind").toString();
        if (status == "issue") ++issues;
        if (status == "pending") ++waiting;
        if (status == "none") ++unhandled;
        if ((!topic.isEmpty() && topic != e.topic) || (!kind.isEmpty() && kind != status)
            || (!project.isEmpty() && project != e.publisher && !receivers.contains(project))) continue;
        if (!search.isEmpty() && !matches(e.topic) && !matches(e.publisher) && !matches(e.type)
            && !matches(row.value("state").toString()) && !matches(e.value) && !matches(e.raw)) {
            bool found = false;
            for (auto t = e.targets.cbegin(); t != e.targets.cend() && !found; ++t) {
                if (t->count > 0 && matches(t.key())) found = true;
                for (const auto &cb : t->callbacks)
                    if (matches(cb.method) || matches(cb.detail)) { found = true; break; }
            }
            if (!found) continue;
        }
        rows.append(row);
    }
    const auto total = (m_paused ? m_frozenAt : m_serial) - m_clearedAt;
    return {{"rows",rows}, {"topics",topics.values()}, {"projects",projects.values()},
            {"total",total}, {"retained",history.size()}, {"evicted",total - history.size()},
            {"issues",issues}, {"pending",waiting}, {"unhandled",unhandled}};
}

QVariantMap EventHistory::detail(qint64 seq) const
{
    const auto it = display().constFind(seq);
    return it == display().cend() ? QVariantMap{} : it->describe(true);
}
