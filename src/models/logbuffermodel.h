#pragma once

#include <QAbstractListModel>
#include <QSortFilterProxyModel>
#include <QVariantList>
#include <QVariantMap>
#include <deque>

// O(1) 2000-entry ring buffer log model with freeze snapshot and zero-copy C++ filtering.
class LogBufferModel : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(int capacity READ capacity CONSTANT)
    Q_PROPERTY(int count READ rowCount NOTIFY countsChanged)
    Q_PROPERTY(int totalCount READ totalCount NOTIFY countsChanged)
    Q_PROPERTY(int issueCount READ issueCount NOTIFY countsChanged)
    Q_PROPERTY(int sequence READ sequence NOTIFY sequenceChanged)
    Q_PROPERTY(bool frozen READ frozen WRITE setFrozen NOTIFY frozenChanged)
    Q_PROPERTY(int pausedArrivalCount READ pausedArrivalCount NOTIFY pausedArrivalCountChanged)
public:
    enum Role {
        StampRole = Qt::UserRole + 1,
        SeverityRole,
        SourceRole,
        MessageRole,
        DayRole,
        FreshRole
    };
    Q_ENUM(Role)

    struct Entry {
        QString stamp;
        QString severity;
        QString source;
        QString message;
        QString day;
        QString sourceLower;
        QString messageLower;
        bool fresh = false;
    };

    explicit LogBufferModel(QObject *parent = nullptr);

    int capacity() const { return m_capacity; }
    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role = Qt::DisplayRole) const override;
    QHash<int, QByteArray> roleNames() const override;

    int totalCount() const { return int(m_live.size()); }
    int issueCount() const { return m_issueCount; }
    int sequence() const { return m_sequence; }
    bool frozen() const { return m_frozen; }
    void setFrozen(bool value);
    int pausedArrivalCount() const { return m_frozen ? qMax(0, m_sequence - m_pauseSequence) : 0; }

    const Entry *activeEntryAt(int row) const;

    Q_INVOKABLE void record(const QString &message, const QString &level = QStringLiteral("INF"), const QString &source = QStringLiteral("现场工程"));
    Q_INVOKABLE void reset(const QVariantList &initial = {});
    Q_INVOKABLE void clear();
    Q_INVOKABLE QVariantMap severityCounts(const QString &category, const QString &search) const;
    Q_INVOKABLE QString exportText(bool all, const QString &level, const QString &category, const QString &search) const;
    Q_INVOKABLE QVariantList copyEntries() const;

signals:
    void countsChanged();
    void sequenceChanged();
    void frozenChanged();
    void pausedArrivalCountChanged();
    void rowAppended(int row);

private:
    static Entry makeEntry(const QString &stamp, const QString &level, const QString &source, const QString &message, bool fresh);
    const std::deque<Entry> &activeList() const { return m_frozen ? m_frozenSnapshot : m_live; }

    static constexpr int m_capacity = 2000;
    std::deque<Entry> m_live;
    std::deque<Entry> m_frozenSnapshot;
    int m_issueCount = 0;
    int m_sequence = 0;
    int m_pauseSequence = 0;
    bool m_frozen = false;
};

class LogFilterProxy : public QSortFilterProxyModel
{
    Q_OBJECT
    Q_PROPERTY(QString levelFilter READ levelFilter WRITE setLevelFilter NOTIFY filterChanged)
    Q_PROPERTY(QString categoryFilter READ categoryFilter WRITE setCategoryFilter NOTIFY filterChanged)
    Q_PROPERTY(QString searchText READ searchText WRITE setSearchText NOTIFY filterChanged)
    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)
public:
    explicit LogFilterProxy(QObject *parent = nullptr);

    QString levelFilter() const { return m_levelFilter; }
    void setLevelFilter(const QString &value);
    QString categoryFilter() const { return m_categoryFilter; }
    void setCategoryFilter(const QString &value);
    QString searchText() const { return m_searchText; }
    void setSearchText(const QString &value);

signals:
    void filterChanged();
    void countChanged();

protected:
    bool filterAcceptsRow(int sourceRow, const QModelIndex &sourceParent) const override;

private:
    QString m_levelFilter = QStringLiteral("ALL");
    QString m_categoryFilter;
    QString m_searchText;
    QString m_searchLower;
};
