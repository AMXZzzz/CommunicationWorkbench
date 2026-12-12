#pragma once

#include <QFileSystemWatcher>
#include <QFutureWatcher>
#include <QMap>
#include <QSet>
#include <QTimer>
#include <QUrl>
#include <QVariantList>

class WallpaperCatalog final : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList pictures READ pictures NOTIFY picturesChanged)
    Q_PROPERTY(QUrl directory READ directory CONSTANT)
public:
    explicit WallpaperCatalog(const QString &directory, QObject *parent = nullptr);
    QVariantList pictures() const { return m_pictures; }
    QUrl directory() const { return QUrl::fromLocalFile(m_directory); }
    bool ready() const { return m_ready; }

signals:
    void picturesChanged();
    void initialScanFinished();

private:
    struct Entry {
        qint64 size;
        qint64 modified;
        QVariantMap picture;
    };
    using Entries = QMap<QString, Entry>;
    void scan();
    void publish();

    QString m_directory;
    QFileSystemWatcher m_files;
    QTimer m_debounce;
    QFutureWatcher<Entries> m_job;
    QSet<QString> m_modified;
    Entries m_cache;
    QVariantList m_pictures;
    quint64 m_revision = 0;
    bool m_busy = false;
    bool m_pending = false;
    bool m_ready = false;
};
