#include "logbuffermodel.h"

#include <QDateTime>

LogBufferModel::Entry LogBufferModel::makeEntry(const QString &stamp, const QString &level, const QString &source, const QString &message, bool fresh)
{
    Entry e;
    e.stamp = stamp;
    e.severity = level.isEmpty() ? QStringLiteral("INF") : level;
    e.source = source.isEmpty() ? QStringLiteral("现场工程") : source;
    e.message = message;
    e.day = stamp.size() > 12 ? stamp.left(10) : QStringLiteral("早期记录（无日期）");
    e.sourceLower = e.source.toLower();
    e.messageLower = e.message.toLower();
    e.fresh = fresh;
    return e;
}

LogBufferModel::LogBufferModel(QObject *parent)
    : QAbstractListModel(parent)
{
}

int LogBufferModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : int(activeList().size());
}

const LogBufferModel::Entry *LogBufferModel::activeEntryAt(int row) const
{
    const auto &list = activeList();
    return (row >= 0 && row < int(list.size())) ? &list[size_t(row)] : nullptr;
}

QVariant LogBufferModel::data(const QModelIndex &index, int role) const
{
    const Entry *e = activeEntryAt(index.row());
    if (!e) return {};
    switch (role) {
    case StampRole: return e->stamp;
    case SeverityRole: return e->severity;
    case SourceRole: return e->source;
    case MessageRole: return e->message;
    case DayRole: return e->day;
    case FreshRole: return e->fresh;
    default: return {};
    }
}

QHash<int, QByteArray> LogBufferModel::roleNames() const
{
    return {
        {StampRole, "stamp"},
        {SeverityRole, "severity"},
        {SourceRole, "sourceName"},
        {MessageRole, "messageText"},
        {DayRole, "day"},
        {FreshRole, "fresh"}
    };
}

void LogBufferModel::setFrozen(bool value)
{
    if (m_frozen == value) return;
    beginResetModel();
    m_frozen = value;
    if (m_frozen) {
        m_frozenSnapshot = m_live;
        m_pauseSequence = m_sequence;
    } else {
        m_frozenSnapshot.clear();
        for (auto &e : m_live) e.fresh = false;
    }
    endResetModel();
    emit frozenChanged();
    emit pausedArrivalCountChanged();
    emit countsChanged();
}

void LogBufferModel::record(const QString &message, const QString &level, const QString &source)
{
    const QString stamp = QDateTime::currentDateTime().toString(QStringLiteral("yyyy-MM-dd HH:mm:ss.zzz"));
    auto entry = makeEntry(stamp, level, source, message, true);
    const bool isIssue = (entry.severity == QLatin1String("ERR") || entry.severity == QLatin1String("WRN"));

    if (!m_frozen) {
        if (int(m_live.size()) >= m_capacity) {
            const bool oldIssue = (m_live.front().severity == QLatin1String("ERR") || m_live.front().severity == QLatin1String("WRN"));
            beginRemoveRows(QModelIndex(), 0, 0);
            m_live.pop_front();
            endRemoveRows();
            if (oldIssue) --m_issueCount;
        }
        const int pos = int(m_live.size());
        beginInsertRows(QModelIndex(), pos, pos);
        m_live.push_back(std::move(entry));
        endInsertRows();
        if (isIssue) ++m_issueCount;
        ++m_sequence;
        emit sequenceChanged();
        emit countsChanged();
        emit rowAppended(pos);
    } else {
        if (int(m_live.size()) >= m_capacity) {
            const bool oldIssue = (m_live.front().severity == QLatin1String("ERR") || m_live.front().severity == QLatin1String("WRN"));
            m_live.pop_front();
            if (oldIssue) --m_issueCount;
        }
        m_live.push_back(std::move(entry));
        if (isIssue) ++m_issueCount;
        ++m_sequence;
        emit sequenceChanged();
        emit countsChanged();
        emit pausedArrivalCountChanged();
    }
}

void LogBufferModel::reset(const QVariantList &initial)
{
    beginResetModel();
    m_live.clear();
    m_frozenSnapshot.clear();
    m_frozen = false;
    m_issueCount = 0;
    m_sequence = 0;
    m_pauseSequence = 0;
    const int start = qMax(0, initial.size() - m_capacity);
    for (int i = start; i < initial.size(); ++i) {
        const auto row = initial.at(i).toList();
        if (row.size() < 4) continue;
        auto e = makeEntry(row[0].toString(), row[1].toString(), row[2].toString(), row[3].toString(), false);
        if (e.severity == QLatin1String("ERR") || e.severity == QLatin1String("WRN")) ++m_issueCount;
        m_live.push_back(std::move(e));
    }
    endResetModel();
    emit frozenChanged();
    emit sequenceChanged();
    emit pausedArrivalCountChanged();
    emit countsChanged();
}

void LogBufferModel::clear()
{
    beginResetModel();
    m_live.clear();
    m_frozenSnapshot.clear();
    m_frozen = false;
    m_issueCount = 0;
    m_pauseSequence = m_sequence;
    endResetModel();
    emit frozenChanged();
    emit pausedArrivalCountChanged();
    emit countsChanged();
}

QVariantMap LogBufferModel::severityCounts(const QString &category, const QString &search) const
{
    const QString needle = search.trimmed().toLower();
    int all = 0, inf = 0, wrn = 0, err = 0, dbg = 0;
    for (const auto &e : activeList()) {
        if (!category.isEmpty() && e.source != category) continue;
        if (!needle.isEmpty() && !e.sourceLower.contains(needle) && !e.messageLower.contains(needle)) continue;
        ++all;
        if (e.severity == QLatin1String("INF")) ++inf;
        else if (e.severity == QLatin1String("WRN")) ++wrn;
        else if (e.severity == QLatin1String("ERR")) ++err;
        else if (e.severity == QLatin1String("DBG")) ++dbg;
    }
    return {{QStringLiteral("ALL"), all}, {QStringLiteral("INF"), inf}, {QStringLiteral("WRN"), wrn},
            {QStringLiteral("ERR"), err}, {QStringLiteral("DBG"), dbg}};
}

QString LogBufferModel::exportText(bool all, const QString &level, const QString &category, const QString &search) const
{
    const auto &list = all ? m_live : activeList();
    const QString needle = search.trimmed().toLower();
    QStringList lines;
    lines.reserve(int(list.size()));
    for (const auto &e : list) {
        if (!all) {
            if (level != QLatin1String("ALL") && e.severity != level) continue;
            if (!category.isEmpty() && e.source != category) continue;
            if (!needle.isEmpty() && !e.sourceLower.contains(needle) && !e.messageLower.contains(needle)) continue;
        }
        lines.append(e.stamp + QLatin1Char(' ') + e.severity + QLatin1Char(' ') + e.source + QLatin1Char(' ') + e.message);
    }
    return lines.join(QLatin1Char('\n'));
}

QVariantList LogBufferModel::copyEntries() const
{
    QVariantList out;
    out.reserve(int(m_live.size()));
    for (const auto &e : m_live)
        out.append(QVariant(QVariantList{e.stamp, e.severity, e.source, e.message}));
    return out;
}

// ============================================================================
// LogFilterProxy
// ============================================================================

LogFilterProxy::LogFilterProxy(QObject *parent)
    : QSortFilterProxyModel(parent)
{
    connect(this, &QAbstractItemModel::rowsInserted, this, &LogFilterProxy::countChanged);
    connect(this, &QAbstractItemModel::rowsRemoved, this, &LogFilterProxy::countChanged);
    connect(this, &QAbstractItemModel::modelReset, this, &LogFilterProxy::countChanged);
    connect(this, &QAbstractItemModel::layoutChanged, this, &LogFilterProxy::countChanged);
}

void LogFilterProxy::setLevelFilter(const QString &value)
{
    if (m_levelFilter == value) return;
    m_levelFilter = value;
    invalidateFilter();
    emit filterChanged();
    emit countChanged();
}

void LogFilterProxy::setCategoryFilter(const QString &value)
{
    if (m_categoryFilter == value) return;
    m_categoryFilter = value;
    invalidateFilter();
    emit filterChanged();
    emit countChanged();
}

void LogFilterProxy::setSearchText(const QString &value)
{
    if (m_searchText == value) return;
    m_searchText = value;
    m_searchLower = value.trimmed().toLower();
    invalidateFilter();
    emit filterChanged();
    emit countChanged();
}

bool LogFilterProxy::filterAcceptsRow(int sourceRow, const QModelIndex &) const
{
    auto *src = qobject_cast<const LogBufferModel *>(sourceModel());
    if (!src) return true;
    const auto *e = src->activeEntryAt(sourceRow);
    if (!e) return false;
    if (m_levelFilter != QLatin1String("ALL") && e->severity != m_levelFilter) return false;
    if (!m_categoryFilter.isEmpty() && e->source != m_categoryFilter) return false;
    if (!m_searchLower.isEmpty() && !e->sourceLower.contains(m_searchLower) && !e->messageLower.contains(m_searchLower))
        return false;
    return true;
}
