#include "appupdater.h"
#include "logbuffermodel.h"
#include "variabletablemodel.h"

#include <QCryptographicHash>
#include <QElapsedTimer>
#include <QFile>
#include <QSignalSpy>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTemporaryDir>
#include <QtTest>

class ModelTests final : public QObject
{
    Q_OBJECT
private slots:
    void variableModelCoalescedUpdatesAndProxy()
    {
        VariableTableModel model;
        model.setFlushIntervalMs(20);
        VariableFilterProxy proxy;
        proxy.setSourceModel(&model);

        QVariantList initial;
        for (int i = 0; i < 100; ++i) {
            initial.append(QVariantMap{
                {"key", QString("k%1").arg(i)},
                {"device", i % 2},
                {"deviceId", i % 2 == 0 ? "devA" : "devB"},
                {"name", QString("温度 %1").arg(i)},
                {"address", QString("40%1").arg(i, 3, 10, QChar('0'))},
                {"kind", "Int16"},
                {"poll", i % 3 == 0},
                {"period", 200},
                {"access", "RW"}
            });
        }
        model.resetRows(initial);
        QCOMPARE(model.rowCount(), 100);
        QCOMPARE(proxy.rowCount(), 100);

        // Coalesce 50 rapid reading updates into a single batched flush
        QSignalSpy flushed(&model, &VariableTableModel::readingsFlushed);
        QSignalSpy dataChanged(&model, &QAbstractItemModel::dataChanged);
        for (int i = 0; i < 50; ++i) {
            model.updateReading(QString("k%1").arg(i), {{"value", QString::number(i + 1)}, {"age", "0.0s"}, {"observedAt", 1000.0}});
        }
        QCOMPARE(flushed.size(), 0);
        QTRY_COMPARE_WITH_TIMEOUT(flushed.size(), 1, 500);
        // Contiguous 0..49 coalesces into a single range signal!
        QCOMPARE(dataChanged.size(), 1);
        QCOMPARE(model.readingOf("k10").value("value").toString(), "11");

        // Changing a value records changedAt for micro-flash feedback
        model.updateReading("k10", {{"value", "22"}});
        model.flushNow();
        QVERIFY(model.readingOf("k10").value("changedAt").toDouble() > 0);

        // Filter by device, mode, search
        proxy.setDeviceFilter(0);
        QCOMPARE(proxy.rowCount(), 50);
        proxy.setModeFilter("polling");
        QVERIFY(proxy.rowCount() > 0 && proxy.rowCount() < 50);
        proxy.setModeFilter("all");
        proxy.setSearchText("40010");
        QCOMPARE(proxy.rowCount(), 1);
        QCOMPARE(proxy.keyAt(0), "k10");

        // Error mode dynamically picks up error toggles
        proxy.setDeviceFilter(-1);
        proxy.setSearchText({});
        proxy.setModeFilter("error");
        QCOMPARE(proxy.rowCount(), 0);
        model.updateReading("k7", {{"error", true}, {"value", "通讯超时"}});
        model.flushNow();
        QCOMPARE(model.errorCount(), 1);
        QCOMPARE(proxy.rowCount(), 1);
        QCOMPARE(proxy.keyAt(0), "k7");
        model.updateReading("k7", {{"error", false}, {"value", "88"}});
        model.flushNow();
        QCOMPARE(model.errorCount(), 0);
        QCOMPARE(proxy.rowCount(), 0);

        // Offline marking & C++ age refresh
        model.markDeviceOffline("devA");
        model.flushNow();
        QVERIFY(model.readingOf("k0").value("stale").toBool());
        QCOMPARE(model.readingOf("k0").value("age").toString(), "离线");

        model.updateReading("k1", {{"observedAt", 1000.0}, {"stale", false}, {"age", "0.0s"}});
        model.flushNow();
        const auto refreshed = model.refreshAges(15000.0, {"devB"});
        QVERIFY(!refreshed.isEmpty());
        QVERIFY(model.refreshAges(15000.0, {"devB"}).isEmpty());
        model.flushNow();
        QCOMPARE(model.readingOf("k1").value("age").toString(), "14.0s");
        QVERIFY(model.readingOf("k1").value("stale").toBool());
        model.refreshAges(15000.0, {"devA"});
        QCOMPARE(model.readingOf("k0").value("age").toString(), "等待读取");
        QVERIFY(model.readingOf("k0").value("awaitingRead").toBool());
    }

    void rawChannelIsEventDriven()
    {
        VariableTableModel model;
        model.resetRows({QVariantMap{{"key","rx"},{"deviceId","dev"},{"kind","自由协议"},
                                    {"access","RAW"},{"value","last"},{"observedAt",1000.0}}});
        model.refreshAges(121000.0, {"dev"});
        QVERIFY(!model.readingOf("rx").value("stale").toBool());
        model.markDeviceOffline("dev");
        model.refreshAges(122000.0, {"dev"});
        const auto previous = model.readingOf("rx");
        QVERIFY(previous.value("stale").toBool());
        QCOMPARE(previous.value("value").toString(), "last");
        QCOMPARE(previous.value("age").toString(), "等待报文");
    }

    void fourThousandPointPerformanceGate()
    {
        // Time bulk ingestion and age refresh separately across 20 devices.
        VariableTableModel model;
        VariableFilterProxy proxy;
        proxy.setSourceModel(&model);

        QVariantList initial;
        initial.reserve(4000);
        QStringList onlineIds;
        for (int d = 0; d < 20; ++d) {
            const QString devId = QString("plc-%1").arg(d);
            onlineIds.append(devId);
            for (int i = 0; i < 200; ++i) {
                initial.append(QVariantMap{
                    {"key", QString("%1-%2").arg(devId).arg(i)},
                    {"device", d},
                    {"deviceId", devId},
                    {"name", QString("点位 %1").arg(i)},
                    {"address", QString::number(40001 + i)},
                    {"kind", "Int16"},
                    {"poll", true},
                    {"period", 200},
                    {"access", "RW"}
                });
            }
        }
        model.resetRows(initial);
        QCOMPARE(proxy.rowCount(), 4000);

        QElapsedTimer timer;
        timer.start();
        for (int i = 0; i < 4000; ++i) {
            const int d = i / 200;
            const int p = i % 200;
            model.updateReading(QString("plc-%1-%2").arg(d).arg(p),
                {{"value", QString::number(i)}, {"age", "0.0s"}, {"observedAt", 10000.0}, {"error", false}, {"stale", false}});
        }
        model.flushNow();
        const qint64 ingestMs = timer.elapsed();

        timer.restart();
        model.refreshAges(25000.0, onlineIds);
        model.flushNow();
        const qint64 ageMs = timer.elapsed();

        qInfo("Perf Gate (4000 pts): ingest+flush=%lld ms, ageRefresh=%lld ms", ingestMs, ageMs);
        QVERIFY2(ingestMs < 150, qPrintable(QString("4000-pt ingest took %1 ms (>150ms budget)").arg(ingestMs)));
        QVERIFY2(ageMs < 100, qPrintable(QString("4000-pt age refresh took %1 ms (>100ms budget)").arg(ageMs)));
    }

    void logBufferRingAndFreeze()
    {
        LogBufferModel log;
        LogFilterProxy proxy;
        proxy.setSourceModel(&log);

        // Overflow ring buffer (2000 cap)
        for (int i = 0; i < 2050; ++i)
            log.record(QString("msg %1").arg(i), i % 10 == 0 ? "ERR" : "INF", i % 2 == 0 ? "通讯" : "MES 控制");

        QCOMPARE(log.rowCount(), 2000);
        QCOMPARE(log.issueCount(), 200);
        QCOMPARE(log.data(log.index(0, 0), LogBufferModel::MessageRole).toString(), "msg 50");

        // Freeze snapshot isolates visible list while live buffer keeps recording
        log.setFrozen(true);
        log.record("while frozen", "WRN", "轮询");
        QCOMPARE(log.pausedArrivalCount(), 1);
        QCOMPARE(log.rowCount(), 2000);
        QCOMPARE(log.data(log.index(1999, 0), LogBufferModel::MessageRole).toString(), "msg 2049");

        log.setFrozen(false);
        QCOMPARE(log.pausedArrivalCount(), 0);
        QCOMPARE(log.data(log.index(1999, 0), LogBufferModel::MessageRole).toString(), "while frozen");

        // Filter proxy
        proxy.setLevelFilter("WRN");
        QCOMPARE(proxy.rowCount(), 1);
        proxy.setLevelFilter("ALL");
        proxy.setSearchText("while frozen");
        QCOMPARE(proxy.rowCount(), 1);

        const auto exported = log.exportText(false, "ALL", {}, "while frozen");
        QVERIFY(exported.contains("while frozen"));
    }

    void appUpdaterHttpAndSha256()
    {
        QVERIFY(AppUpdater::isNewerVersion("1.0.10", "1.0.2"));
        QVERIFY(AppUpdater::isNewerVersion("v1.1.0", "1.0.0"));
        QVERIFY(!AppUpdater::isNewerVersion("1.0.0", "1.0.0"));
        QCOMPARE(AppUpdater::resolveFeedUrl("github:acme/workbench").toString(),
                 "https://github.com/acme/workbench/releases/latest/download/latest.json");

        // Spin up a real local HTTP/1.1 test server serving latest.json, GitHub format, and a payload.
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost, 0));
        const QByteArray goodPayload("MZ_FAKE_SETUP_PAYLOAD_1234567890_ABCDEF");
        const QString goodSha = QString::fromLatin1(QCryptographicHash::hash(goodPayload, QCryptographicHash::Sha256).toHex());
        const QString badSha(64, QLatin1Char('0'));
        QByteArray manifestBody;
        QByteArray binBody = goodPayload;

        QObject::connect(&server, &QTcpServer::newConnection, &server, [&] {
            while (auto *sock = server.nextPendingConnection()) {
                QObject::connect(sock, &QTcpSocket::readyRead, sock, [sock, &manifestBody, &binBody] {
                    const QByteArray req = sock->readAll();
                    const QByteArray body = req.startsWith("GET /latest.json") || req.startsWith("GET /github.json")
                                            ? manifestBody : binBody;
                    const QByteArray ctype = req.startsWith("GET /latest.json") || req.startsWith("GET /github.json")
                                             ? "application/json" : "application/octet-stream";
                    const QByteArray resp = "HTTP/1.1 200 OK\r\nContent-Type: " + ctype
                        + "\r\nContent-Length: " + QByteArray::number(body.size())
                        + "\r\nConnection: close\r\n\r\n" + body;
                    sock->write(resp);
                    sock->flush();
                    sock->disconnectFromHost();
                });
                QObject::connect(sock, &QTcpSocket::disconnected, sock, &QObject::deleteLater);
            }
        });

        QTemporaryDir dir;
        const QString ini = dir.filePath("prefs.ini");
        const QString base = QString("http://127.0.0.1:%1").arg(server.serverPort());
        AppUpdater updater(ini, "1.0.0");
        QCOMPARE(updater.feedUrl(), "github:AMXZzzz/CommunicationWorkbench");
        QCOMPARE(updater.autoCheck(), false);

        // Explicitly clearing the feed URL (e.g., air-gapped PC) persists across reload.
        updater.saveSettings("", false);
        {
            AppUpdater reloaded(ini, "1.0.0");
            QCOMPARE(reloaded.feedUrl(), "");
        }

        // 1. Valid latest.json with relative URL + matching SHA-256 -> download succeeds & enters ready
        manifestBody = QString(R"({"version":"1.1.0","publishedAt":"2026-12-12","notes":"测试更新","url":"Test-Setup-1.1.0.exe","sha256":"%1"})")
                           .arg(goodSha).toUtf8();
        updater.saveSettings(base + "/latest.json", true);
        QSignalSpy discovered(&updater, &AppUpdater::updateDiscovered);
        updater.checkForUpdates(false);
        QTRY_COMPARE_WITH_TIMEOUT(updater.state(), "available", 3000);
        QCOMPARE(discovered.size(), 1);
        QCOMPARE(updater.latestVersion(), "1.1.0");
        QCOMPARE(updater.downloadUrl(), base + "/Test-Setup-1.1.0.exe");

        updater.downloadUpdate();
        QTRY_COMPARE_WITH_TIMEOUT(updater.state(), "ready", 3000);
        QVERIFY(!updater.downloadedPath().isEmpty() && QFile::exists(updater.downloadedPath()));
        updater.installGuard=[] {return QStringLiteral("脉冲复位尚未确认");};
        QSignalSpy started(&updater,&AppUpdater::installationStarted);
        QCOMPARE(updater.installAndRestart(),QStringLiteral("脉冲复位尚未确认"));
        QCOMPARE(started.size(),0);
        QCOMPARE(updater.state(),"ready");
        const auto packagePath=updater.downloadedPath();
        QFile changed(packagePath);
        QVERIFY(changed.open(QIODevice::Append));
        changed.write("changed");
        changed.close();
        updater.installGuard={};
        QVERIFY(updater.installAndRestart().contains("SHA-256"));
        QCOMPARE(started.count(),0);
        QFile::remove(packagePath);
        for (const auto digest:QStringList{"","00","not-a-digest"}) {
            manifestBody=QString(R"({"version":"1.1.1","url":"Setup.exe","sha256":"%1"})").arg(digest).toUtf8();
            updater.checkForUpdates(false);
            QTRY_COMPARE_WITH_TIMEOUT(updater.state(),"error",3000);
            QVERIFY(!updater.updateAvailable());
            QVERIFY(updater.statusMessage().contains("SHA-256"));
        }
        QVERIFY(!AppUpdater::resolveFeedUrl("http://example.org/release.json").isValid());

        // 2. SHA-256 mismatch -> rejected and temp file deleted
        manifestBody = QString(R"({"version":"1.1.1","url":"Test-Setup-1.1.1.exe","sha256":"%1"})").arg(badSha).toUtf8();
        updater.checkForUpdates(false);
        QTRY_COMPARE_WITH_TIMEOUT(updater.state(), "available", 3000);
        updater.downloadUpdate();
        QTRY_COMPARE_WITH_TIMEOUT(updater.state(), "error", 3000);
        QVERIFY(updater.statusMessage().contains("SHA-256"));
        QVERIFY(updater.downloadedPath().isEmpty());

        // 3. GitHub Releases API JSON format
        manifestBody = QString(R"({"tag_name":"v1.2.0","published_at":"2026-12-12T00:00:00Z","body":"GH Notes","assets":[{"name":"notes.txt","browser_download_url":"%1/notes.txt"},{"name":"App-Setup-1.2.0.exe","digest":"sha256:%2","browser_download_url":"%1/App-Setup-1.2.0.exe"}]})")
                           .arg(base,badSha).toUtf8();
        updater.setFeedUrl(base + "/github.json");
        updater.checkForUpdates(false);
        QTRY_COMPARE_WITH_TIMEOUT(updater.state(), "available", 3000);
        QCOMPARE(updater.latestVersion(), "1.2.0");
        QVERIFY(updater.downloadUrl().endsWith("App-Setup-1.2.0.exe"));

        QCOMPARE(updater.expectedSha256(),badSha);
        updater.saveSettings(base+"/other-feed.json",true);
        QVERIFY(!updater.updateAvailable() && updater.state()=="idle");
        QVERIFY(updater.latestVersion().isEmpty() && updater.expectedSha256().isEmpty());
        updater.setFeedUrl(base + "/github.json");
        manifestBody = "invalid";
        updater.checkForUpdates(false);
        QTRY_COMPARE_WITH_TIMEOUT(updater.state(), "error", 3000);
        QVERIFY(!updater.updateAvailable() && updater.latestVersion().isEmpty());
        QVERIFY(updater.downloadUrl().isEmpty() && updater.expectedSha256().isEmpty());

        // 4. Already up to date
        manifestBody = R"({"version":"1.0.0","url":"Test-Setup-1.0.0.exe"})";
        updater.setFeedUrl(base + "/latest.json");
        updater.checkForUpdates(false);
        QTRY_COMPARE_WITH_TIMEOUT(updater.state(), "upToDate", 3000);
        QVERIFY(!updater.updateAvailable());
    }
};

QTEST_MAIN(ModelTests)
#include "model_tests.moc"
