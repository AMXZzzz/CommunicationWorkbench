#include "appupdater.h"

#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkRequest>
#include <QProcess>
#include <QRegularExpression>
#include <QSettings>
#include <QStandardPaths>
#include <QUrl>
#include <QHostAddress>
#include <QUuid>
#include <QVersionNumber>

#ifndef WORKBENCH_APP_VERSION
#define WORKBENCH_APP_VERSION "1.0.55"
#endif

namespace {
bool trustedTransport(const QUrl &url)
{
    if (!url.isValid() || url.host().isEmpty() || !url.userInfo().isEmpty() || url.hasFragment()) return false;
    return url.scheme()=="https" || (url.scheme()=="http" && QHostAddress(url.host()).isLoopback());
}
bool validDigest(const QString &digest)
{
    static const QRegularExpression pattern("^[a-f0-9]{64}$");
    return digest.size()==64 && pattern.match(digest).hasMatch();
}
QString cleanVersionString(QString v)
{
    v = v.trimmed();
    if (v.startsWith(QLatin1Char('v'), Qt::CaseInsensitive))
        v.remove(0, 1);
    const int dash = v.indexOf(QLatin1Char('-'));
    if (dash > 0) v = v.left(dash);
    return v;
}
}

AppUpdater::AppUpdater(const QString &settingsPath, const QString &currentVersion, QObject *parent)
    : QObject(parent),
      m_settingsPath(settingsPath),
      m_currentVersion(currentVersion.isEmpty() ? QStringLiteral(WORKBENCH_APP_VERSION) : currentVersion)
{
    m_timeout.setSingleShot(true);
    connect(&m_timeout, &QTimer::timeout, this, [this] {
        if (!m_reply) return;
        abortActive();
        cleanupTempFile();
        setState(QStringLiteral("error"), QStringLiteral("下载安装包超时，请重试"));
    });
    loadSettings();
}

AppUpdater::~AppUpdater()
{
    abortActive();
}

void AppUpdater::loadSettings()
{
    if (m_settingsPath.isEmpty()) return;
    QSettings s(m_settingsPath, QSettings::IniFormat);
    if (s.contains(QStringLiteral("updater/feedUrl")))
        m_feedUrl = s.value(QStringLiteral("updater/feedUrl")).toString().trimmed();
    m_autoCheck = s.value(QStringLiteral("updater/autoCheck"), false).toBool();
}

void AppUpdater::persistSettings()
{
    if (m_settingsPath.isEmpty()) return;
    QSettings s(m_settingsPath, QSettings::IniFormat);
    s.setValue(QStringLiteral("updater/feedUrl"), m_feedUrl);
    s.setValue(QStringLiteral("updater/autoCheck"), m_autoCheck);
}

void AppUpdater::setFeedUrl(const QString &url)
{
    const QString trimmed = url.trimmed();
    if (m_feedUrl == trimmed) return;
    m_feedUrl = trimmed;
    resetRelease();
    setState("idle",{});
    persistSettings();
    emit configChanged();
}

void AppUpdater::setAutoCheck(bool enabled)
{
    if (m_autoCheck == enabled) return;
    m_autoCheck = enabled;
    persistSettings();
    emit configChanged();
}

void AppUpdater::saveSettings(const QString &feedUrl, bool autoCheck)
{
    const QString trimmed = feedUrl.trimmed();
    const bool sourceChanged = m_feedUrl != trimmed;
    const bool changed = sourceChanged || m_autoCheck != autoCheck;
    m_feedUrl = trimmed;
    m_autoCheck = autoCheck;
    if (sourceChanged) {
        resetRelease();
        setState("idle",{});
    }
    persistSettings();
    if (changed) emit configChanged();
}

bool AppUpdater::isNewerVersion(const QString &candidate, const QString &current)
{
    const auto a = QVersionNumber::fromString(cleanVersionString(candidate));
    const auto b = QVersionNumber::fromString(cleanVersionString(current));
    if (a.isNull() || b.isNull()) return false;
    return QVersionNumber::compare(a, b) > 0;
}

QUrl AppUpdater::resolveFeedUrl(const QString &raw)
{
    const QString s = raw.trimmed();
    if (s.isEmpty()) return {};
    if (s.startsWith(QLatin1String("github:"), Qt::CaseInsensitive)) {
        const QString repo = s.mid(7).trimmed();
        static const QRegularExpression repoPattern(QStringLiteral("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"));
        if (!repoPattern.match(repo).hasMatch()) return {};
        // Prefer the Release download CDN latest.json: avoids GitHub REST API's 60/hr IP 403 rate limit
        // and includes the installer's SHA-256 digest.
        return QUrl(QStringLiteral("https://github.com/") + repo + QStringLiteral("/releases/latest/download/latest.json"));
    }
    const QUrl url(s, QUrl::StrictMode);
    if (!trustedTransport(url))
        return {};
    return url;
}

bool AppUpdater::updateAvailable() const
{
    return !m_latestVersion.isEmpty() && !m_downloadUrl.isEmpty() && isNewerVersion(m_latestVersion, m_currentVersion);
}

void AppUpdater::setState(const QString &next, const QString &message)
{
    m_state = next;
    m_statusMessage = message;
    emit stateChanged();
}

void AppUpdater::abortActive()
{
    m_timeout.stop();
    if (m_reply) {
        auto *r = m_reply.data();
        m_reply = nullptr;
        QObject::disconnect(r, nullptr, this, nullptr);
        r->abort();
        r->deleteLater();
    }
    if (m_downloadFile.isOpen())
        m_downloadFile.close();
}

void AppUpdater::cleanupTempFile()
{
    if (!m_tempFilePath.isEmpty()) {
        QFile::remove(m_tempFilePath);
        m_tempFilePath.clear();
    }
}

void AppUpdater::cancel()
{
    if (m_state != QLatin1String("checking") && m_state != QLatin1String("downloading")) return;
    abortActive();
    cleanupTempFile();
    m_progress = 0.0;
    m_bytesReceived = 0;
    m_bytesTotal = 0;
    emit progressChanged();
    setState(updateAvailable() ? QStringLiteral("available") : QStringLiteral("idle"), QStringLiteral("已取消"));
}

void AppUpdater::resetRelease()
{
    abortActive();
    cleanupTempFile();
    m_latestVersion.clear();
    m_publishedAt.clear();
    m_releaseNotes.clear();
    m_downloadUrl.clear();
    m_expectedSha256.clear();
    m_downloadedPath.clear();
    emit releaseChanged();
}

void AppUpdater::checkForUpdates(bool silent)
{
    resetRelease();
    const QUrl url = resolveFeedUrl(m_feedUrl);
    if (!url.isValid()) {
        if (!silent)
            setState(QStringLiteral("error"), QStringLiteral("请填写有效的更新地址（HTTPS 清单链接，或 github:用户名/仓库名）"));
        return;
    }
    QUrl fallbackUrl;
    const QString raw = m_feedUrl.trimmed();
    if (raw.startsWith(QLatin1String("github:"), Qt::CaseInsensitive)) {
        const QString repo = raw.mid(7).trimmed();
        fallbackUrl = QUrl(QStringLiteral("https://api.github.com/repos/") + repo + QStringLiteral("/releases/latest"));
    }
    setState(QStringLiteral("checking"), QStringLiteral("正在检查更新…"));
    fetchFeed(url, fallbackUrl, silent);
}

void AppUpdater::fetchFeed(const QUrl &url, const QUrl &fallbackUrl, bool silent)
{
    QNetworkRequest req(url);
    req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, url.scheme()=="http" ? QNetworkRequest::SameOriginRedirectPolicy : QNetworkRequest::NoLessSafeRedirectPolicy);
    req.setRawHeader("User-Agent", ("CommunicationWorkbench/" + m_currentVersion).toUtf8());
    req.setRawHeader("Accept", "application/vnd.github+json, application/json");

    m_reply = m_nam.get(req);
    connect(m_reply,&QNetworkReply::readyRead,this,[this] {
        if (m_reply && m_reply->bytesAvailable()>2*1024*1024) {
            abortActive();
            setState("error","更新清单过大，已停止读取");
        }
    });
    QTimer::singleShot(15000, m_reply.data(), [this, reply=m_reply] {
        if (reply && reply == m_reply) reply->abort();
    });
    connect(m_reply, &QNetworkReply::finished, this, [this, url, fallbackUrl, silent] {
        m_timeout.stop();
        auto *r = m_reply.data();
        m_reply = nullptr;
        if (!r) return;
        const auto err = r->error();
        const int httpStatus = r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QByteArray payload = r->readAll();
        const QString errStr = r->errorString();
        const QUrl finalUrl = r->url().isValid() ? r->url() : url;
        r->deleteLater();

        if (err != QNetworkReply::NoError || httpStatus!=200 || !trustedTransport(finalUrl) || payload.size()>2*1024*1024) {
            if (fallbackUrl.isValid()) {
                fetchFeed(fallbackUrl, {}, silent);
                return;
            }
            if (silent) {
                setState(QStringLiteral("idle"), {});
            } else if (err == QNetworkReply::OperationCanceledError || err == QNetworkReply::TimeoutError) {
                setState(QStringLiteral("error"), QStringLiteral("检查更新超时，请检查网络后重试"));
            } else if (httpStatus == 403) {
                setState(QStringLiteral("error"), QStringLiteral("更新源拒绝访问或被限流 (HTTP 403)，请稍后重试或改用内网 latest.json 地址"));
            } else if (httpStatus == 404) {
                setState(QStringLiteral("error"), QStringLiteral("未找到更新清单 (HTTP 404)，请确认仓库已公开且已发布 Release"));
            } else {
                setState(QStringLiteral("error"), QStringLiteral("检查更新失败：") + (httpStatus ? QStringLiteral("HTTP %1 · ").arg(httpStatus) : QString()) + errStr);
            }
            return;
        }
        parseManifest(payload, finalUrl, silent);
    });
}

void AppUpdater::parseManifest(const QByteArray &data, const QUrl &sourceUrl, bool silent)
{
    QJsonParseError pe;
    const auto doc = QJsonDocument::fromJson(data, &pe);
    if (pe.error != QJsonParseError::NoError || !doc.isObject()) {
        if (!silent)
            setState(QStringLiteral("error"), QStringLiteral("更新清单 JSON 格式无效：") + pe.errorString());
        else
            setState(QStringLiteral("idle"), {});
        return;
    }

    const QJsonObject obj = doc.object();
    QString version;
    QString notes;
    QString published;
    QString urlStr;
    QString sha256;

    if (obj.contains(QStringLiteral("tag_name")) && obj.contains(QStringLiteral("assets"))) {
        // GitHub Releases API format
        version = cleanVersionString(obj.value(QStringLiteral("tag_name")).toString());
        notes = obj.value(QStringLiteral("body")).toString().trimmed();
        published = obj.value(QStringLiteral("published_at")).toString().left(10);
        const auto assets = obj.value(QStringLiteral("assets")).toArray();

        for (const auto &v : assets) {
            const auto a = v.toObject();
            const QString name = a.value(QStringLiteral("name")).toString();
            const QString dl = a.value(QStringLiteral("browser_download_url")).toString();
            if (name.endsWith(QLatin1String(".exe"), Qt::CaseInsensitive)) {
                const bool setup = name.contains(QLatin1String("Setup"), Qt::CaseInsensitive);
                if (!setup && !urlStr.isEmpty()) continue;
                urlStr = dl;
                const auto digest = a.value(QStringLiteral("digest")).toString().toLower();
                sha256 = digest.startsWith(QLatin1String("sha256:")) ? digest.mid(7) : QString();
                if (setup) break;
            }
        }
    } else {
        // Standard latest.json manifest format
        version = cleanVersionString(obj.value(QStringLiteral("version")).toString());
        notes = obj.value(QStringLiteral("notes")).toString().trimmed();
        published = obj.value(QStringLiteral("publishedAt")).toString().trimmed();
        urlStr = obj.value(QStringLiteral("url")).toString().trimmed();
        sha256 = obj.value(QStringLiteral("sha256")).toString().trimmed().toLower();
    }

    static const QRegularExpression releaseNumber(R"(^[0-9]+(?:\.[0-9]+){1,3}$)");
    if (!releaseNumber.match(version).hasMatch() || QVersionNumber::fromString(version).isNull()) {
        if (!silent) setState(QStringLiteral("error"), QStringLiteral("更新清单缺少有效的版本号"));
        else setState(QStringLiteral("idle"), {});
        return;
    }

    // Resolve relative installer URLs against the manifest URL (great for LAN static hosting!)
    QUrl resolved = sourceUrl.resolved(QUrl(urlStr));
    if (!urlStr.isEmpty() && (!trustedTransport(resolved) || (sourceUrl.scheme()=="https" && resolved.scheme()!="https")
        || !resolved.path().endsWith(".exe",Qt::CaseInsensitive))) {
        if (!silent) setState(QStringLiteral("error"), QStringLiteral("安装包下载地址无效"));
        else setState(QStringLiteral("idle"), {});
        return;
    }

    if (!urlStr.isEmpty() && isNewerVersion(version,m_currentVersion) && !validDigest(sha256)) {
        setState("error","更新清单缺少有效的 SHA-256，已停止下载");
        return;
    }
    m_latestVersion = version;
    m_publishedAt = published;
    m_releaseNotes = notes;
    m_downloadUrl = urlStr.isEmpty() ? QString() : resolved.toString();
    m_expectedSha256 = sha256;
    m_downloadedPath.clear();
    emit releaseChanged();

    if (!isNewerVersion(m_latestVersion, m_currentVersion)) {
        setState(QStringLiteral("upToDate"), QStringLiteral("当前已是最新版本 v") + m_currentVersion);
        return;
    }
    if (m_downloadUrl.isEmpty()) {
        if (!silent) setState(QStringLiteral("error"), QStringLiteral("发现新版本 v") + m_latestVersion + QStringLiteral("，但清单中未包含 .exe 安装包链接"));
        else setState(QStringLiteral("idle"), {});
        return;
    }

    setState(QStringLiteral("available"), QStringLiteral("发现新版本 v") + m_latestVersion);
    emit updateDiscovered(m_latestVersion, m_releaseNotes);
}

void AppUpdater::downloadUpdate()
{
    if (!updateAvailable()) {
        setState(QStringLiteral("error"), QStringLiteral("当前没有可下载的新版本"));
        return;
    }
    const QUrl url(m_downloadUrl);
    if (!trustedTransport(url) || !validDigest(m_expectedSha256)) {
        setState(QStringLiteral("error"), QStringLiteral("下载地址或 SHA-256 无效"));
        return;
    }

    abortActive();
    cleanupTempFile();

    const QDir tempDir(QDir(QStandardPaths::writableLocation(QStandardPaths::TempLocation)).filePath(QStringLiteral("CommunicationWorkbench-Updates")));
    if (!tempDir.mkpath(QStringLiteral("."))) {
        setState(QStringLiteral("error"), QStringLiteral("无法创建临时下载目录"));
        return;
    }
    const QString finalPath = tempDir.filePath("CommunicationWorkbench-"+m_latestVersion+"-"+
            QUuid::createUuid().toString(QUuid::Id128)+".exe");
    m_tempFilePath = finalPath + ".part";
    m_downloadFile.setFileName(m_tempFilePath);
    if (!m_downloadFile.open(QIODevice::WriteOnly | QIODevice::NewOnly)) {
        setState(QStringLiteral("error"), QStringLiteral("无法写入临时安装包：") + m_downloadFile.errorString());
        return;
    }

    m_hasher.reset();
    m_progress = 0.0;
    m_bytesReceived = 0;
    m_bytesTotal = 0;
    m_downloadedPath.clear();
    emit progressChanged();
    setState(QStringLiteral("downloading"), QStringLiteral("正在下载 v") + m_latestVersion + QStringLiteral("…"));

    QNetworkRequest req(url);
    req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, url.scheme()=="http" ? QNetworkRequest::SameOriginRedirectPolicy : QNetworkRequest::NoLessSafeRedirectPolicy);
    req.setRawHeader("User-Agent", ("CommunicationWorkbench/" + m_currentVersion).toUtf8());

    m_reply = m_nam.get(req);
    m_timeout.start(30000);

    connect(m_reply, &QNetworkReply::readyRead, this, [this] {
        if (!m_reply) return;
        m_timeout.start(30000);
        const QByteArray chunk = m_reply->readAll();
        if (chunk.isEmpty()) return;
        if (m_downloadFile.size()+chunk.size()>1024LL*1024*1024) {
            abortActive();
            cleanupTempFile();
            setState("error","安装包超过 1 GiB，已停止下载");
            return;
        }
        if (m_downloadFile.write(chunk) != chunk.size()) {
            const QString err = m_downloadFile.errorString();
            abortActive();
            cleanupTempFile();
            setState(QStringLiteral("error"), QStringLiteral("写入安装包失败：") + err);
            return;
        }
        m_hasher.addData(chunk);
    });

    connect(m_reply, &QNetworkReply::downloadProgress, this, [this](qint64 received, qint64 total) {
        m_bytesReceived = received;
        m_bytesTotal = total;
        m_progress = total > 0 ? qBound(0.0, double(received) / double(total), 1.0) : 0.0;
        emit progressChanged();
    });

    connect(m_reply, &QNetworkReply::finished, this, [this, finalPath] {
        m_timeout.stop();
        auto *r = m_reply.data();
        m_reply = nullptr;
        if (!r) return;
        const auto err = r->error();
        const int httpStatus = r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QString errStr = r->errorString();
        const QByteArray tail = r->readAll();
        r->deleteLater();

        bool saved=m_downloadFile.isOpen();
        if (saved && !tail.isEmpty()) {
            saved=m_downloadFile.write(tail)==tail.size();
            m_hasher.addData(tail);
        }
        if (m_downloadFile.isOpen()) {
            saved=m_downloadFile.flush() && saved && m_downloadFile.size()>0 && m_downloadFile.size()<=1024LL*1024*1024;
            m_downloadFile.close();
        }

        if (err != QNetworkReply::NoError || (httpStatus >= 400 && httpStatus != 0)) {
            cleanupTempFile();
            setState(QStringLiteral("error"), QStringLiteral("下载安装包失败：") + (httpStatus ? QStringLiteral("HTTP %1 · ").arg(httpStatus) : QString()) + errStr);
            return;
        }

        if (!saved || httpStatus!=200) {
            cleanupTempFile();
            setState("error","安装包下载或保存不完整");
            return;
        }
        const QString actualSha = QString::fromLatin1(m_hasher.result().toHex()).toLower();
        if (!validDigest(m_expectedSha256) || actualSha != m_expectedSha256) {
            cleanupTempFile();
            setState(QStringLiteral("error"), QStringLiteral("安装包 SHA-256 校验失败，已删除损坏文件"));
            return;
        }

        if (!QFile::rename(m_tempFilePath, finalPath)) {
            cleanupTempFile();
            setState(QStringLiteral("error"), QStringLiteral("无法重命名已下载的安装包"));
            return;
        }
        m_tempFilePath.clear();
        m_downloadedPath = finalPath;
        m_progress = 1.0;
        emit progressChanged();
        setState(QStringLiteral("ready"),
                 QStringLiteral("v") + m_latestVersion + QStringLiteral(" 下载并通过 SHA-256 校验，可立即安装更新"));
    });
}

QString AppUpdater::installAndRestart()
{
    if (m_state != QLatin1String("ready") || m_downloadedPath.isEmpty() || !QFileInfo::exists(m_downloadedPath))
        return QStringLiteral("尚未下载可执行的安装包");

    if (installGuard) {
        const auto problem = installGuard();
        if (!problem.isEmpty()) return problem;
    }
    QFile installer(m_downloadedPath);
    QCryptographicHash check(QCryptographicHash::Sha256);
    if (!validDigest(m_expectedSha256) || QFileInfo(installer).isSymLink() ||
        !installer.open(QIODevice::ReadOnly) || !check.addData(&installer) ||
        QString::fromLatin1(check.result().toHex())!=m_expectedSha256) {
        m_downloadedPath.clear();
        setState("error","安装前 SHA-256 复核失败，请重新下载");
        return m_statusMessage;
    }
    // Launch Inno Setup silently with /RESTARTAPP so the upgraded version relaunches automatically.
    const QStringList args{
        QStringLiteral("/SILENT"),
        QStringLiteral("/SP-"),
        QStringLiteral("/NORESTART"),
        QStringLiteral("/RESTARTAPP")
    };
    if (!QProcess::startDetached(m_downloadedPath, args))
        return QStringLiteral("无法启动安装程序：") + m_downloadedPath;

    emit installationStarted();
    QTimer::singleShot(150, qApp, &QCoreApplication::quit);
    return {};
}
