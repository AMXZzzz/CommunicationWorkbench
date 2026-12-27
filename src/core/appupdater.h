#pragma once

#include <functional>
#include <QCryptographicHash>
#include <QFile>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QObject>
#include <QPointer>
#include <QString>
#include <QTimer>

// Online updater supporting both custom latest.json manifests (LAN / intranet / CDN)
// and GitHub Releases ("github:owner/repo" or api.github.com URL).
// Downloads streams directly to disk while computing SHA-256, then hands off to
// the Inno Setup installer for silent upgrade + automatic restart.
class AppUpdater : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString currentVersion READ currentVersion CONSTANT)
    Q_PROPERTY(QString feedUrl READ feedUrl WRITE setFeedUrl NOTIFY configChanged)
    Q_PROPERTY(bool autoCheck READ autoCheck WRITE setAutoCheck NOTIFY configChanged)
    Q_PROPERTY(QString state READ state NOTIFY stateChanged)
    Q_PROPERTY(QString latestVersion READ latestVersion NOTIFY releaseChanged)
    Q_PROPERTY(QString publishedAt READ publishedAt NOTIFY releaseChanged)
    Q_PROPERTY(QString releaseNotes READ releaseNotes NOTIFY releaseChanged)
    Q_PROPERTY(QString downloadUrl READ downloadUrl NOTIFY releaseChanged)
    Q_PROPERTY(QString expectedSha256 READ expectedSha256 NOTIFY releaseChanged)
    Q_PROPERTY(QString downloadedPath READ downloadedPath NOTIFY stateChanged)
    Q_PROPERTY(QString statusMessage READ statusMessage NOTIFY stateChanged)
    Q_PROPERTY(double progress READ progress NOTIFY progressChanged)
    Q_PROPERTY(qint64 bytesReceived READ bytesReceived NOTIFY progressChanged)
    Q_PROPERTY(qint64 bytesTotal READ bytesTotal NOTIFY progressChanged)
    Q_PROPERTY(bool updateAvailable READ updateAvailable NOTIFY releaseChanged)
public:
    explicit AppUpdater(const QString &settingsPath = {}, const QString &currentVersion = {}, QObject *parent = nullptr);
    ~AppUpdater() override;

    QString currentVersion() const { return m_currentVersion; }
    QString feedUrl() const { return m_feedUrl; }
    void setFeedUrl(const QString &url);
    bool autoCheck() const { return m_autoCheck; }
    void setAutoCheck(bool enabled);

    QString state() const { return m_state; }
    QString latestVersion() const { return m_latestVersion; }
    QString publishedAt() const { return m_publishedAt; }
    QString releaseNotes() const { return m_releaseNotes; }
    QString downloadUrl() const { return m_downloadUrl; }
    QString expectedSha256() const { return m_expectedSha256; }
    QString downloadedPath() const { return m_downloadedPath; }
    QString statusMessage() const { return m_statusMessage; }
    double progress() const { return m_progress; }
    qint64 bytesReceived() const { return m_bytesReceived; }
    qint64 bytesTotal() const { return m_bytesTotal; }
    bool updateAvailable() const;

    static bool isNewerVersion(const QString &candidate, const QString &current);
    static QUrl resolveFeedUrl(const QString &raw);

    Q_INVOKABLE void saveSettings(const QString &feedUrl, bool autoCheck);
    Q_INVOKABLE void checkForUpdates(bool silent = false);
    Q_INVOKABLE void downloadUpdate();
    Q_INVOKABLE void cancel();
    std::function<QString()> installGuard;
    Q_INVOKABLE QString installAndRestart();

signals:
    void installationStarted();
    void configChanged();
    void stateChanged();
    void releaseChanged();
    void progressChanged();
    void updateDiscovered(QString version, QString notes);

private:
    void setState(const QString &next, const QString &message);
    void persistSettings();
    void loadSettings();
    void fetchFeed(const QUrl &url, const QUrl &fallbackUrl, bool silent);
    void parseManifest(const QByteArray &data, const QUrl &sourceUrl, bool silent);
    void abortActive();
    void cleanupTempFile();
    void resetRelease();

    QString m_settingsPath;
    QString m_currentVersion;
    QString m_feedUrl = QStringLiteral("github:AMXZzzz/CommunicationWorkbench");
    bool m_autoCheck = false;

    QString m_state = QStringLiteral("idle");
    QString m_latestVersion;
    QString m_publishedAt;
    QString m_releaseNotes;
    QString m_downloadUrl;
    QString m_expectedSha256;
    QString m_downloadedPath;
    QString m_statusMessage;

    double m_progress = 0.0;
    qint64 m_bytesReceived = 0;
    qint64 m_bytesTotal = 0;

    QNetworkAccessManager m_nam;
    QPointer<QNetworkReply> m_reply;
    QFile m_downloadFile;
    QString m_tempFilePath;
    QCryptographicHash m_hasher{QCryptographicHash::Sha256};
    QTimer m_timeout;
};
