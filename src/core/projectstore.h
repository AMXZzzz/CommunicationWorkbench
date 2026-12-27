#pragma once

#include <QObject>
#include <QUrl>
#include "trendstore.h"
#include <QVariantMap>

class ProjectStore final : public QObject {
    Q_OBJECT
    Q_PROPERTY(TrendStore *trends READ trends CONSTANT)
    Q_PROPERTY(QString filePath READ filePath CONSTANT)
    Q_PROPERTY(QString logDirectory READ logDirectory CONSTANT)
    Q_PROPERTY(QString backupDirectory READ backupDirectory CONSTANT)
    Q_PROPERTY(QString quarantineDirectory READ quarantineDirectory CONSTANT)
    Q_PROPERTY(QVariantMap preferences READ preferences NOTIFY preferencesChanged)
public:
    explicit ProjectStore(const QString &path = {}, QObject *parent = nullptr);
    TrendStore *trends();
    QString filePath() const { return m_path; }
    QString preferencesPath() const { return m_preferencesPath; }
    QString logDirectory() const;
    QString backupDirectory() const;
    QString quarantineDirectory() const;
    // Moves an unreadable/corrupt project file into quarantine/ with timestamp so evidence is kept
    // and the workbench can cleanly start a fresh project.
    Q_INVOKABLE QVariantMap quarantineCurrent();
    // Field-project log, one file per day next to the project, kept for 30 days.
    Q_INVOKABLE QString appendLog(const QString &level, const QString &source, const QString &message);
    Q_INVOKABLE QString stageActions(const QVariantList &rows);
    Q_INVOKABLE QString recoverActions();
    Q_INVOKABLE QString appendActions(const QVariantList &rows);
    Q_INVOKABLE QVariantList recentActions() const;
    Q_INVOKABLE QVariantMap auditCsv(const QString &day) const;
    QVariantMap preferences() const;
    Q_INVOKABLE void setPreferences(bool light, const QString &theme = {});
    Q_INVOKABLE void setWallpaperDarkLocked(bool locked);
    Q_INVOKABLE void setWallpaperTransparency(int percent);
    // "ask" (default) | "tray" | "exit"
    Q_INVOKABLE void setCloseAction(const QString &action);
    Q_INVOKABLE QVariantMap load();
    Q_INVOKABLE QString checkConfiguration(const QVariantMap &document) const;
    Q_INVOKABLE QString save(const QVariantMap &project, bool replaceUnreadable = false);
    Q_INVOKABLE QVariantMap importFile(const QUrl &url) const;
    Q_INVOKABLE QString exportFile(const QUrl &url, const QVariantMap &project) const;
    Q_INVOKABLE QVariantMap importLines(const QUrl &url) const;
    Q_INVOKABLE QString exportLines(const QUrl &url, const QVariantList &lines) const;
    Q_INVOKABLE QVariantMap readText(const QUrl &url) const;
    Q_INVOKABLE QString writeText(const QUrl &url, const QString &text) const;
    Q_INVOKABLE QVariantMap readWebDirectory(const QUrl &url) const;
    Q_INVOKABLE QVariantList loadAlarmHistory() const;
    Q_INVOKABLE QString saveAlarmHistory(const QVariantList &events) const;
signals:
    void preferencesChanged();
private:
    bool isExportDestination(const QUrl &url) const;
    TrendStore *m_trends=nullptr;
    QString m_path;
    QString m_legacyWorkspacePath;
    QByteArray m_revision;
    bool m_loaded = false;
    bool m_readable = false;
    QString m_preferencesPath;
    QString m_lastLogDay;
    QString m_lastActionDay;
};
