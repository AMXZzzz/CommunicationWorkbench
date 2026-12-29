#include "variabletablemodel.h"

#include <QDateTime>
#include <algorithm>
#include <cmath>

QVariantMap VariableTableModel::Entry::toVariantMap() const
{
    QVariantMap m;
    m.insert(QStringLiteral("key"), key);
    m.insert(QStringLiteral("device"), device);
    m.insert(QStringLiteral("deviceId"), deviceId);
    m.insert(QStringLiteral("name"), name);
    m.insert(QStringLiteral("address"), address);
    m.insert(QStringLiteral("kind"), kind);
    m.insert(QStringLiteral("unit"), unit);
    m.insert(QStringLiteral("period"), period);
    m.insert(QStringLiteral("poll"), poll);
    m.insert(QStringLiteral("access"), access);
    m.insert(QStringLiteral("note"), note);
    m.insert(QStringLiteral("category"), category);
    m.insert(QStringLiteral("decimals"), decimals);
    m.insert(QStringLiteral("templateName"), templateName);
    m.insert(QStringLiteral("templateId"), templateId);
    m.insert(QStringLiteral("slotId"), slotId);
    m.insert(QStringLiteral("byteLength"), byteLength);
    m.insert(QStringLiteral("rxStart"), rxStart);
    m.insert(QStringLiteral("rxEnd"), rxEnd);
    m.insert(QStringLiteral("txStart"), txStart);
    m.insert(QStringLiteral("txEnd"), txEnd);
    m.insert(QStringLiteral("rxHex"), rxHex);
    m.insert(QStringLiteral("txHex"), txHex);
    m.insert(QStringLiteral("split"), split);
    m.insert(QStringLiteral("payload"), payload);
    if (orphan) m.insert(QStringLiteral("orphan"), true);
    m.insert(QStringLiteral("value"), value);
    m.insert(QStringLiteral("age"), age);
    m.insert(QStringLiteral("updated"), updated);
    m.insert(QStringLiteral("observedAt"), observedAt);
    m.insert(QStringLiteral("lastReadAt"), lastReadAt);
    m.insert(QStringLiteral("lastReadValue"), lastReadValue);
    m.insert(QStringLiteral("error"), error);
    m.insert(QStringLiteral("stale"), stale);
    m.insert(QStringLiteral("awaitingRead"), awaitingRead);
    m.insert(QStringLiteral("changedAt"), changedAt);
    return m;
}

QVariantMap VariableTableModel::Entry::readingMap() const
{
    return {
        {QStringLiteral("value"), value},
        {QStringLiteral("age"), age},
        {QStringLiteral("updated"), updated},
        {QStringLiteral("observedAt"), observedAt},
        {QStringLiteral("lastReadAt"), lastReadAt},
        {QStringLiteral("lastReadValue"), lastReadValue},
        {QStringLiteral("error"), error},
        {QStringLiteral("stale"), stale},
        {QStringLiteral("awaitingRead"), awaitingRead},
        {QStringLiteral("changedAt"), changedAt}
    };
}

VariableTableModel::Entry VariableTableModel::Entry::fromVariantMap(const QVariantMap &map)
{
    Entry e;
    e.key = map.value(QStringLiteral("key")).toString();
    e.device = map.value(QStringLiteral("device"), -2).toInt();
    e.deviceId = map.value(QStringLiteral("deviceId")).toString();
    e.name = map.value(QStringLiteral("name")).toString();
    e.address = map.value(QStringLiteral("address")).toString();
    e.kind = map.value(QStringLiteral("kind"), QStringLiteral("UInt16")).toString();
    e.unit = map.value(QStringLiteral("unit")).toString();
    e.period = map.value(QStringLiteral("period"), 200).toInt();
    e.poll = map.value(QStringLiteral("poll"), false).toBool();
    e.access = map.value(QStringLiteral("access"), QStringLiteral("RW")).toString();
    e.note = map.value(QStringLiteral("note")).toString();
    e.category = map.value(QStringLiteral("category")).toString();
    e.decimals = map.value(QStringLiteral("decimals"), 0).toInt();
    e.templateName = map.value(QStringLiteral("templateName")).toString();
    e.templateId = map.value(QStringLiteral("templateId")).toString();
    e.slotId = map.value(QStringLiteral("slotId")).toString();
    e.byteLength = map.value(QStringLiteral("byteLength"), 2).toInt();
    e.rxStart = map.value(QStringLiteral("rxStart")).toString();
    e.rxEnd = map.value(QStringLiteral("rxEnd")).toString();
    e.txStart = map.value(QStringLiteral("txStart")).toString();
    e.txEnd = map.value(QStringLiteral("txEnd")).toString();
    e.rxHex = map.value(QStringLiteral("rxHex"), false).toBool();
    e.txHex = map.value(QStringLiteral("txHex"), false).toBool();
    e.split = map.contains(QStringLiteral("split")) ? map.value(QStringLiteral("split")).toBool() : true;
    e.payload = map.value(QStringLiteral("payload")).toString();
    e.orphan = map.value(QStringLiteral("orphan"), false).toBool();
    e.value = map.value(QStringLiteral("value")).toString();
    e.age = map.value(QStringLiteral("age"), QStringLiteral("—")).toString();
    e.updated = map.value(QStringLiteral("updated")).toString();
    e.observedAt = map.value(QStringLiteral("observedAt"), 0.0).toDouble();
    e.lastReadAt = map.value(QStringLiteral("lastReadAt"), 0.0).toDouble();
    e.lastReadValue = map.value(QStringLiteral("lastReadValue")).toString();
    e.error = map.value(QStringLiteral("error"), false).toBool();
    e.stale = map.value(QStringLiteral("stale"), false).toBool();
    e.awaitingRead = map.value(QStringLiteral("awaitingRead"), false).toBool();
    e.changedAt = map.value(QStringLiteral("changedAt"), 0.0).toDouble();
    e.nameLower = e.name.toLower();
    e.addressLower = e.address.toLower();
    return e;
}

VariableTableModel::VariableTableModel(QObject *parent)
    : QAbstractListModel(parent)
{
    m_flushTimer.setSingleShot(true);
    m_flushTimer.setInterval(33);
    connect(&m_flushTimer, &QTimer::timeout, this, &VariableTableModel::flushNow);
}

int VariableTableModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : m_entries.size();
}

QVariant VariableTableModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= m_entries.size())
        return {};
    const Entry &e = m_entries.at(index.row());
    switch (role) {
    case KeyRole: return e.key;
    case DeviceRole: return e.device;
    case DeviceIdRole: return e.deviceId;
    case NameRole: return e.name;
    case AddressRole: return e.address;
    case KindRole: return e.kind;
    case UnitRole: return e.unit;
    case PeriodRole: return e.period;
    case PollRole: return e.poll;
    case AccessRole: return e.access;
    case NoteRole: return e.note;
    case CategoryRole: return e.category;
    case DecimalsRole: return e.decimals;
    case TemplateNameRole: return e.templateName;
    case TemplateIdRole: return e.templateId;
    case SlotIdRole: return e.slotId;
    case ByteLengthRole: return e.byteLength;
    case RxStartRole: return e.rxStart;
    case RxEndRole: return e.rxEnd;
    case TxStartRole: return e.txStart;
    case TxEndRole: return e.txEnd;
    case RxHexRole: return e.rxHex;
    case TxHexRole: return e.txHex;
    case SplitRole: return e.split;
    case PayloadRole: return e.payload;
    case OrphanRole: return e.orphan;
    case ValueRole: return e.value;
    case AgeRole: return e.age;
    case UpdatedRole: return e.updated;
    case ObservedAtRole: return e.observedAt;
    case LastReadAtRole: return e.lastReadAt;
    case LastReadValueRole: return e.lastReadValue;
    case ErrorRole: return e.error;
    case StaleRole: return e.stale;
    case AwaitingReadRole: return e.awaitingRead;
    case ChangedAtRole: return e.changedAt;
    case RowMapRole: return e.toVariantMap();
    default: return {};
    }
}

QHash<int, QByteArray> VariableTableModel::roleNames() const
{
    return {
        {KeyRole, "key"},
        {DeviceRole, "device"},
        {DeviceIdRole, "deviceId"},
        {NameRole, "name"},
        {AddressRole, "address"},
        {KindRole, "kind"},
        {UnitRole, "unit"},
        {PeriodRole, "period"},
        {PollRole, "poll"},
        {AccessRole, "access"},
        {NoteRole, "note"},
        {CategoryRole, "category"},
        {DecimalsRole, "decimals"},
        {TemplateNameRole, "templateName"},
        {TemplateIdRole, "templateId"},
        {SlotIdRole, "slotId"},
        {ByteLengthRole, "byteLength"},
        {RxStartRole, "rxStart"},
        {RxEndRole, "rxEnd"},
        {TxStartRole, "txStart"},
        {TxEndRole, "txEnd"},
        {RxHexRole, "rxHex"},
        {TxHexRole, "txHex"},
        {SplitRole, "split"},
        {PayloadRole, "payload"},
        {OrphanRole, "orphan"},
        {ValueRole, "value"},
        {AgeRole, "age"},
        {UpdatedRole, "updated"},
        {ObservedAtRole, "observedAt"},
        {LastReadAtRole, "lastReadAt"},
        {LastReadValueRole, "lastReadValue"},
        {ErrorRole, "error"},
        {StaleRole, "stale"},
        {AwaitingReadRole, "awaitingRead"},
        {ChangedAtRole, "changedAt"},
        {RowMapRole, "rowMap"}
    };
}

void VariableTableModel::setFlushIntervalMs(int ms)
{
    const int clamped = qBound(1, ms, 500);
    if (m_flushTimer.interval() == clamped) return;
    m_flushTimer.setInterval(clamped);
    emit flushIntervalChanged();
}

const VariableTableModel::Entry *VariableTableModel::entryAt(int row) const
{
    return (row >= 0 && row < m_entries.size()) ? &m_entries.at(row) : nullptr;
}

void VariableTableModel::rebuildIndex()
{
    m_indexByKey.clear();
    m_indexByKey.reserve(m_entries.size());
    int errors = 0;
    for (int i = 0; i < m_entries.size(); ++i) {
        m_indexByKey.insert(m_entries.at(i).key, i);
        if (m_entries.at(i).error) ++errors;
    }
    if (errors != m_errorCount) {
        m_errorCount = errors;
        emit statsChanged();
    }
}

void VariableTableModel::resetRows(const QVariantList &rows)
{
    m_flushTimer.stop();
    m_dirtyRows.clear();
    m_errorChangedPending = false;
    beginResetModel();
    m_entries.clear();
    m_entries.reserve(rows.size());
    for (const auto &v : rows) {
        auto entry = Entry::fromVariantMap(v.toMap());
        if (!entry.key.isEmpty()) m_entries.push_back(std::move(entry));
    }
    rebuildIndex();
    endResetModel();
    emit countChanged();
    emit structureChanged();
    ++m_readingRevision;
    emit readingsFlushed(m_readingRevision);
}

void VariableTableModel::upsertRow(const QVariantMap &row)
{
    auto entry = Entry::fromVariantMap(row);
    if (entry.key.isEmpty()) return;
    const auto it = m_indexByKey.constFind(entry.key);
    if (it == m_indexByKey.constEnd()) {
        const int pos = m_entries.size();
        beginInsertRows(QModelIndex(), pos, pos);
        m_entries.push_back(entry);
        m_indexByKey.insert(entry.key, pos);
        if (entry.error) {
            ++m_errorCount;
            emit statsChanged();
        }
        endInsertRows();
        emit countChanged();
        emit structureChanged();
        return;
    }
    const int idx = it.value();
    const bool oldErr = m_entries[idx].error;
    m_entries[idx] = std::move(entry);
    if (oldErr != m_entries[idx].error) {
        m_errorCount += m_entries[idx].error ? 1 : -1;
        emit statsChanged();
    }
    const QModelIndex mi = index(idx, 0);
    emit dataChanged(mi, mi);
    emit structureChanged();
}

bool VariableTableModel::removeRow(const QString &key)
{
    const auto it = m_indexByKey.constFind(key);
    if (it == m_indexByKey.constEnd()) return false;
    const int idx = it.value();
    m_dirtyRows.remove(idx);
    beginRemoveRows(QModelIndex(), idx, idx);
    const bool hadErr = m_entries[idx].error;
    m_entries.removeAt(idx);
    endRemoveRows();
    if (hadErr) {
        --m_errorCount;
        emit statsChanged();
    }
    // Rebuild index & adjust any queued dirty indices
    m_dirtyRows.clear();
    rebuildIndex();
    emit countChanged();
    emit structureChanged();
    return true;
}

void VariableTableModel::updateReading(const QString &key, const QVariantMap &patch)
{
    const auto it = m_indexByKey.constFind(key);
    if (it == m_indexByKey.constEnd()) return;
    const int row = it.value();
    Entry &e = m_entries[row];
    bool changed = false;
    bool errorToggled = false;

    if (patch.contains(QStringLiteral("error"))) {
        const bool nextErr = patch.value(QStringLiteral("error")).toBool();
        if (nextErr != e.error) {
            e.error = nextErr;
            m_errorCount += nextErr ? 1 : -1;
            errorToggled = true;
            changed = true;
        }
    }
    if (patch.contains(QStringLiteral("value"))) {
        const QString nextVal = patch.value(QStringLiteral("value")).toString();
        if (nextVal != e.value) {
            if (!e.error && !nextVal.isEmpty() && !e.value.isEmpty())
                e.changedAt = double(QDateTime::currentMSecsSinceEpoch());
            e.value = nextVal;
            changed = true;
        }
    }
    if (patch.contains(QStringLiteral("age"))) {
        const QString v = patch.value(QStringLiteral("age")).toString();
        if (v != e.age) { e.age = v; changed = true; }
    }
    if (patch.contains(QStringLiteral("updated"))) {
        const QString v = patch.value(QStringLiteral("updated")).toString();
        if (v != e.updated) { e.updated = v; changed = true; }
    }
    if (patch.contains(QStringLiteral("observedAt"))) {
        const double v = patch.value(QStringLiteral("observedAt")).toDouble();
        if (v != e.observedAt) { e.observedAt = v; changed = true; }
    }
    if (patch.contains(QStringLiteral("lastReadAt"))) {
        const double v = patch.value(QStringLiteral("lastReadAt")).toDouble();
        if (v != e.lastReadAt) { e.lastReadAt = v; changed = true; }
    }
    if (patch.contains(QStringLiteral("lastReadValue"))) {
        const QString v = patch.value(QStringLiteral("lastReadValue")).toString();
        if (v != e.lastReadValue) { e.lastReadValue = v; changed = true; }
    }
    if (patch.contains(QStringLiteral("stale"))) {
        const bool v = patch.value(QStringLiteral("stale")).toBool();
        if (v != e.stale) { e.stale = v; changed = true; }
    }
    if (patch.contains(QStringLiteral("awaitingRead"))) {
        const bool v = patch.value(QStringLiteral("awaitingRead")).toBool();
        if (v != e.awaitingRead) { e.awaitingRead = v; changed = true; }
    }

    if (!changed) return;
    m_dirtyRows.insert(row);
    if (errorToggled) m_errorChangedPending = true;
    scheduleFlush();
}

void VariableTableModel::markDeviceOffline(const QString &deviceId, const QString &ageLabel)
{
    bool any = false;
    for (int i = 0; i < m_entries.size(); ++i) {
        Entry &e = m_entries[i];
        if (e.deviceId != deviceId) continue;
        const bool waitForSample = e.access != QLatin1String("WO");
        if (!e.stale || e.age != ageLabel || e.awaitingRead != waitForSample) {
            e.stale = true;
            e.age = ageLabel;
            e.awaitingRead = waitForSample;
            m_dirtyRows.insert(i);
            any = true;
        }
    }
    if (any) scheduleFlush();
}

QVariantList VariableTableModel::refreshAges(double nowMs, const QStringList &onlineDeviceIds)
{
    const QSet<QString> online(onlineDeviceIds.cbegin(), onlineDeviceIds.cend());
    QVariantList changes;
    for (int i = 0; i < m_entries.size(); ++i) {
        Entry &e = m_entries[i];
        if (!online.contains(e.deviceId)) continue;
        QString age;
        bool stale = false;
        if (e.awaitingRead) {
            age = e.kind == QStringLiteral("自由协议") ? QStringLiteral("等待报文") : QStringLiteral("等待读取");
            stale = true;
        } else if (e.access == QLatin1String("WO")) {
            age = QStringLiteral("—");
        } else {
            if (e.observedAt <= 0) continue;
            const qint64 delta = qint64(std::max(0.0, nowMs - e.observedAt));
            if (delta >= 3600000) age = QString::number(delta / 3600000) + QLatin1Char('h');
            else if (delta >= 60000) age = QString::number(delta / 60000) + QLatin1Char('m');
            else age = QString::number(delta / 1000.0, 'f', 1) + QLatin1Char('s');
            // A raw channel is event-driven. Disconnection still sets awaitingRead above.
            stale = e.kind != QStringLiteral("自由协议")
                && delta > (e.poll ? std::max<qint64>(10000, qint64(e.period) * 3) : 10000);
        }
        if (e.age == age && e.stale == stale) continue;
        e.age = age;
        e.stale = stale;
        m_dirtyRows.insert(i);
        changes.append(QVariantMap{{QStringLiteral("key"),e.key}, {QStringLiteral("age"),age},
                                   {QStringLiteral("stale"),stale}});
    }
    if (!changes.isEmpty()) scheduleFlush();
    return changes;
}

void VariableTableModel::scheduleFlush()
{
    if (!m_flushTimer.isActive())
        m_flushTimer.start();
}

void VariableTableModel::flushNow()
{
    m_flushTimer.stop();
    if (m_dirtyRows.isEmpty()) return;
    QVector<int> sorted(m_dirtyRows.cbegin(), m_dirtyRows.cend());
    m_dirtyRows.clear();
    std::sort(sorted.begin(), sorted.end());
    const bool errChanged = m_errorChangedPending;
    m_errorChangedPending = false;

    static const QList<int> readingRoles = {
        ValueRole, AgeRole, UpdatedRole, ObservedAtRole, LastReadAtRole,
        LastReadValueRole, ErrorRole, StaleRole, AwaitingReadRole, ChangedAtRole, RowMapRole
    };

    // Coalesce contiguous row spans into minimal dataChanged signals.
    int spanStart = sorted.first();
    int spanEnd = spanStart;
    for (int i = 1; i < sorted.size(); ++i) {
        const int r = sorted.at(i);
        if (r == spanEnd + 1) {
            spanEnd = r;
        } else {
            if (spanStart < m_entries.size())
                emit dataChanged(index(spanStart, 0), index(qMin(spanEnd, m_entries.size() - 1), 0), readingRoles);
            spanStart = spanEnd = r;
        }
    }
    if (spanStart < m_entries.size())
        emit dataChanged(index(spanStart, 0), index(qMin(spanEnd, m_entries.size() - 1), 0), readingRoles);

    if (errChanged) emit statsChanged();
    ++m_readingRevision;
    emit readingsFlushed(m_readingRevision);
}

int VariableTableModel::indexOfKey(const QString &key) const
{
    return m_indexByKey.value(key, -1);
}

QVariantMap VariableTableModel::rowByKey(const QString &key) const
{
    const int idx = indexOfKey(key);
    return idx >= 0 ? m_entries.at(idx).toVariantMap() : QVariantMap{};
}

QVariantMap VariableTableModel::readingOf(const QString &key) const
{
    const int idx = indexOfKey(key);
    return idx >= 0 ? m_entries.at(idx).readingMap() : QVariantMap{};
}

QVariantList VariableTableModel::snapshotRows() const
{
    QVariantList out;
    out.reserve(m_entries.size());
    for (const auto &e : m_entries) out.append(e.toVariantMap());
    return out;
}

QVariantMap VariableTableModel::readingsByKeys(const QStringList &keys) const
{
    QVariantMap out;
    for (const auto &k : keys) {
        const int idx = indexOfKey(k);
        if (idx >= 0) out.insert(k, m_entries.at(idx).readingMap());
    }
    return out;
}

// ============================================================================
// VariableFilterProxy
// ============================================================================

VariableFilterProxy::VariableFilterProxy(QObject *parent)
    : QSortFilterProxyModel(parent)
{
    // Dynamic filter only needed when filtering by live error status; keeping it off
    // otherwise prevents O(N) proxy rescans on every polled value update.
    setDynamicSortFilter(false);
    connect(this, &QAbstractItemModel::rowsInserted, this, &VariableFilterProxy::countChanged);
    connect(this, &QAbstractItemModel::rowsRemoved, this, &VariableFilterProxy::countChanged);
    connect(this, &QAbstractItemModel::modelReset, this, &VariableFilterProxy::countChanged);
    connect(this, &QAbstractItemModel::layoutChanged, this, &VariableFilterProxy::countChanged);
}

void VariableFilterProxy::setSourceModel(QAbstractItemModel *model)
{
    if (auto *old = qobject_cast<VariableTableModel *>(sourceModel()))
        disconnect(old, &VariableTableModel::structureChanged, this, nullptr);
    QSortFilterProxyModel::setSourceModel(model);
    if (auto *src = qobject_cast<VariableTableModel *>(model)) {
        connect(src, &VariableTableModel::structureChanged, this, [this] {
            invalidateFilter();
            emit countChanged();
        });
    }
    emit countChanged();
}

void VariableFilterProxy::setDeviceFilter(int value)
{
    if (m_deviceFilter == value) return;
    m_deviceFilter = value;
    invalidateFilter();
    emit filterChanged();
    emit countChanged();
}

void VariableFilterProxy::setOrphanDeviceId(const QString &value)
{
    if (m_orphanDeviceId == value) return;
    m_orphanDeviceId = value;
    if (m_deviceFilter == -2) {
        invalidateFilter();
        emit countChanged();
    }
    emit filterChanged();
}

void VariableFilterProxy::setModeFilter(const QString &value)
{
    if (m_modeFilter == value) return;
    m_modeFilter = value;
    setDynamicSortFilter(m_modeFilter == QLatin1String("error"));
    invalidateFilter();
    emit filterChanged();
    emit countChanged();
}

void VariableFilterProxy::setSearchText(const QString &value)
{
    if (m_searchText == value) return;
    m_searchText = value;
    m_searchLower = value.trimmed().toLower();
    invalidateFilter();
    emit filterChanged();
    emit countChanged();
}

bool VariableFilterProxy::filterAcceptsRow(int sourceRow, const QModelIndex &) const
{
    auto *src = qobject_cast<const VariableTableModel *>(sourceModel());
    if (!src) return true;
    const auto *e = src->entryAt(sourceRow);
    if (!e) return false;

    if (m_deviceFilter == -2) {
        if (e->device != -2 || e->deviceId != m_orphanDeviceId) return false;
    } else if (m_deviceFilter >= 0) {
        if (e->device != m_deviceFilter) return false;
    }

    if (m_modeFilter == QLatin1String("polling") && !e->poll) return false;
    if (m_modeFilter == QLatin1String("error") && !e->error) return false;

    if (!m_searchLower.isEmpty()) {
        if (!e->nameLower.contains(m_searchLower) && !e->addressLower.contains(m_searchLower))
            return false;
    }
    return true;
}

QString VariableFilterProxy::keyAt(int proxyRow) const
{
    if (proxyRow < 0 || proxyRow >= rowCount()) return {};
    return data(index(proxyRow, 0), VariableTableModel::KeyRole).toString();
}

QVariantMap VariableFilterProxy::rowAt(int proxyRow) const
{
    if (proxyRow < 0 || proxyRow >= rowCount()) return {};
    return data(index(proxyRow, 0), VariableTableModel::RowMapRole).toMap();
}

int VariableFilterProxy::proxyRowForKey(const QString &key) const
{
    auto *src = qobject_cast<const VariableTableModel *>(sourceModel());
    if (!src) return -1;
    const int srcRow = src->indexOfKey(key);
    if (srcRow < 0) return -1;
    const QModelIndex pIdx = mapFromSource(src->index(srcRow, 0));
    return pIdx.isValid() ? pIdx.row() : -1;
}

QVariantList VariableFilterProxy::visibleRowsSnapshot() const
{
    QVariantList out;
    const int n = rowCount();
    out.reserve(n);
    for (int i = 0; i < n; ++i)
        out.append(data(index(i, 0), VariableTableModel::RowMapRole).toMap());
    return out;
}
