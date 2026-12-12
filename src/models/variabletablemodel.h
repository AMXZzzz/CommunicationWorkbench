#pragma once

#include <QAbstractListModel>
#include <QHash>
#include <QSet>
#include <QSortFilterProxyModel>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <QVector>

// Coalesced, O(1)-indexed variable table model.
// High-frequency protocol replies mutate rows in place and flush at most once per
// flushIntervalMs (default 33 ms) via minimal dataChanged notifications instead of
// copying the entire QML JS array on every reply.
class VariableTableModel : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)
    Q_PROPERTY(int errorCount READ errorCount NOTIFY statsChanged)
    Q_PROPERTY(int readingRevision READ readingRevision NOTIFY readingsFlushed)
    Q_PROPERTY(int flushIntervalMs READ flushIntervalMs WRITE setFlushIntervalMs NOTIFY flushIntervalChanged)
public:
    enum Role {
        KeyRole = Qt::UserRole + 1,
        DeviceRole,
        DeviceIdRole,
        NameRole,
        AddressRole,
        KindRole,
        UnitRole,
        PeriodRole,
        PollRole,
        AccessRole,
        NoteRole,
        CategoryRole,
        DecimalsRole,
        TemplateNameRole,
        TemplateIdRole,
        SlotIdRole,
        ByteLengthRole,
        RxStartRole,
        RxEndRole,
        TxStartRole,
        TxEndRole,
        RxHexRole,
        TxHexRole,
        SplitRole,
        PayloadRole,
        OrphanRole,
        ValueRole,
        AgeRole,
        UpdatedRole,
        ObservedAtRole,
        LastReadAtRole,
        LastReadValueRole,
        ErrorRole,
        StaleRole,
        AwaitingReadRole,
        ChangedAtRole,
        RowMapRole
    };
    Q_ENUM(Role)

    struct Entry {
        QString key;
        int device = -2;
        QString deviceId;
        QString name;
        QString address;
        QString kind = QStringLiteral("UInt16");
        QString unit;
        int period = 200;
        bool poll = false;
        QString access = QStringLiteral("RW");
        QString note;
        QString category;
        int decimals = 0;
        QString templateName;
        QString templateId;
        QString slotId;
        int byteLength = 2;
        QString rxStart;
        QString rxEnd;
        QString txStart;
        QString txEnd;
        bool rxHex = false;
        bool txHex = false;
        bool split = true;
        QString payload;
        bool orphan = false;

        // Live runtime reading state (updated in-place without rebuilding config)
        QString value;
        QString age = QStringLiteral("—");
        QString updated;
        double observedAt = 0;
        double lastReadAt = 0;
        QString lastReadValue;
        bool error = false;
        bool stale = false;
        bool awaitingRead = false;
        double changedAt = 0;

        // Cached lowercase search strings for zero-allocation proxy filtering
        QString nameLower;
        QString addressLower;

        QVariantMap toVariantMap() const;
        QVariantMap readingMap() const;
        static Entry fromVariantMap(const QVariantMap &map);
    };

    explicit VariableTableModel(QObject *parent = nullptr);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role = Qt::DisplayRole) const override;
    QHash<int, QByteArray> roleNames() const override;

    int errorCount() const { return m_errorCount; }
    int readingRevision() const { return m_readingRevision; }
    int flushIntervalMs() const { return m_flushTimer.interval(); }
    void setFlushIntervalMs(int ms);

    const Entry *entryAt(int row) const;

    Q_INVOKABLE void resetRows(const QVariantList &rows);
    Q_INVOKABLE void upsertRow(const QVariantMap &row);
    Q_INVOKABLE bool removeRow(const QString &key);
    Q_INVOKABLE void updateReading(const QString &key, const QVariantMap &patch);
    Q_INVOKABLE void markDeviceOffline(const QString &deviceId, const QString &ageLabel = QStringLiteral("离线"));
    // Returns the changed ages for the session's non-visual snapshot.
    Q_INVOKABLE QVariantList refreshAges(double nowMs, const QStringList &onlineDeviceIds);
    Q_INVOKABLE void flushNow();

    Q_INVOKABLE int indexOfKey(const QString &key) const;
    Q_INVOKABLE QVariantMap rowByKey(const QString &key) const;
    Q_INVOKABLE QVariantMap readingOf(const QString &key) const;
    Q_INVOKABLE QVariantList snapshotRows() const;
    Q_INVOKABLE QVariantMap readingsByKeys(const QStringList &keys) const;

signals:
    void countChanged();
    void statsChanged();
    void readingsFlushed(int revision);
    void flushIntervalChanged();
    void structureChanged();

private:
    void scheduleFlush();
    void rebuildIndex();

    QVector<Entry> m_entries;
    QHash<QString, int> m_indexByKey;
    QSet<int> m_dirtyRows;
    bool m_errorChangedPending = false;
    int m_errorCount = 0;
    int m_readingRevision = 0;
    QTimer m_flushTimer;
};

class VariableFilterProxy : public QSortFilterProxyModel
{
    Q_OBJECT
    Q_PROPERTY(int deviceFilter READ deviceFilter WRITE setDeviceFilter NOTIFY filterChanged)
    Q_PROPERTY(QString orphanDeviceId READ orphanDeviceId WRITE setOrphanDeviceId NOTIFY filterChanged)
    Q_PROPERTY(QString modeFilter READ modeFilter WRITE setModeFilter NOTIFY filterChanged)
    Q_PROPERTY(QString searchText READ searchText WRITE setSearchText NOTIFY filterChanged)
    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)
public:
    explicit VariableFilterProxy(QObject *parent = nullptr);
    void setSourceModel(QAbstractItemModel *sourceModel) override;

    int deviceFilter() const { return m_deviceFilter; }
    void setDeviceFilter(int value);
    QString orphanDeviceId() const { return m_orphanDeviceId; }
    void setOrphanDeviceId(const QString &value);
    QString modeFilter() const { return m_modeFilter; }
    void setModeFilter(const QString &value);
    QString searchText() const { return m_searchText; }
    void setSearchText(const QString &value);

    Q_INVOKABLE QString keyAt(int proxyRow) const;
    Q_INVOKABLE QVariantMap rowAt(int proxyRow) const;
    Q_INVOKABLE int proxyRowForKey(const QString &key) const;
    Q_INVOKABLE QVariantList visibleRowsSnapshot() const;

signals:
    void filterChanged();
    void countChanged();

protected:
    bool filterAcceptsRow(int sourceRow, const QModelIndex &sourceParent) const override;

private:
    int m_deviceFilter = -1;
    QString m_orphanDeviceId;
    QString m_modeFilter = QStringLiteral("all");
    QString m_searchText;
    QString m_searchLower;
};
