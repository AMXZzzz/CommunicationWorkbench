#include "projectstore.h"
#include "singleinstance.h"
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QSettings>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QtTest>

class ProjectTests final : public QObject {
    Q_OBJECT
    const QVariantMap device{{"id","plc1"},{"name","台架"},{"protocol","modbus-tcp"},{"endpoint","127.0.0.1:1502"}};
    const QVariantMap variable{{"key","point1"},{"deviceId","plc1"},{"name","计数"},{"kind","UInt16"},{"address","40001"}};
    QVariantMap project() const {
        return {{"format","CommunicationWorkbench"},{"version",1},{"devices",QVariantList{device}},
            {"variables",QVariantList{variable}},{"lines",QVariantList{}},{"templates",QVariantList{}}};
    }
private slots:
    void restartAndBackup() {
        QTemporaryDir dir;
        const auto path=dir.filePath("工程.json");
        const auto out=QUrl::fromLocalFile(dir.filePath("备份.json"));
        ProjectStore first(path);
        QVERIFY(first.load().value("missing").toBool());
        QCOMPARE(first.exportFile(out,project()),QString());
        QVERIFY(!first.exportFile(QUrl::fromLocalFile(path),project()).isEmpty());
        QCOMPARE(first.save(project()),QString());
        ProjectStore second(path);
        QCOMPARE(second.load().value("project").toMap(),project());
        QCOMPARE(second.exportFile(out,project()),QString());
        QCOMPARE(second.importFile(out).value("project").toMap(),project());
        QSettings legacy(path + ".ini",QSettings::IniFormat);
        legacy.setValue("light",true);
        legacy.setValue("live",false);
        legacy.sync();
        QCOMPARE(first.preferences().value("theme").toString(),QString("light"));
        second.setPreferences(true,"iris");
        QCOMPARE(first.preferences().value("theme").toString(),QString("iris"));
        QVERIFY(!first.preferences().contains("live"));
        QVERIFY(first.preferences().value("light").toBool());
    }
    void dailyBackupsAndLogs() {
        QTemporaryDir dir;
        const auto path=dir.filePath("车间.json");
        ProjectStore store(path);
        store.load();
        QCOMPARE(store.save(project()),QString());
        // Nothing to back up before the first save.
        QVERIFY(!QDir(store.backupDirectory()).exists());
        auto next=project();
        next["variables"]=QVariantList{};
        QCOMPARE(store.save(next),QString());
        QDir backups(store.backupDirectory());
        auto copies=backups.entryList({"车间-*.json"},QDir::Files);
        QCOMPARE(copies.size(),1);
        // The copy holds the state before the save.
        QFile copy(backups.filePath(copies.first()));
        QVERIFY(copy.open(QIODevice::ReadOnly));
        QCOMPARE(QJsonDocument::fromJson(copy.readAll()).toVariant().toMap(),project());
        copy.close();
        // Only the first save of a day is copied.
        QCOMPARE(store.save(project()),QString());
        QCOMPARE(backups.entryList({"车间-*.json"},QDir::Files).size(),1);
        // Old copies beyond the newest 10 are removed.
        for (int day=1;day<=12;++day) {
            QFile old(backups.filePath(QString("车间-200001%1-000000.json").arg(day,2,10,QChar('0'))));
            QVERIFY(old.open(QIODevice::WriteOnly));
        }
        QFile::remove(backups.filePath(copies.first()));
        QCOMPARE(store.save(next),QString());
        QCOMPARE(backups.entryList({"车间-*.json"},QDir::Files).size(),10);
        QVERIFY(!backups.entryList({"车间-*.json"},QDir::Files).contains("车间-20000101-000000.json"));

        QCOMPARE(store.appendLog("ERR","通讯","PLC · 连接失败\n第二行"),QString());
        QCOMPARE(store.appendLog("INF","MES 控制","工站命令"),QString());
        QDir logs(store.logDirectory());
        const auto files=logs.entryList({"车间-*.log"},QDir::Files);
        QCOMPARE(files.size(),1);
        QFile log(logs.filePath(files.first()));
        QVERIFY(log.open(QIODevice::ReadOnly|QIODevice::Text));
        const auto lines=QString::fromUtf8(log.readAll()).split('\n',Qt::SkipEmptyParts);
        QCOMPARE(lines.size(),2);
        QVERIFY(lines[0].endsWith("\tERR\t通讯\tPLC · 连接失败 第二行"));
        QVERIFY(lines[1].endsWith("\tINF\tMES 控制\t工站命令"));
    }
    void detectConcurrentSave() {
        QTemporaryDir dir;
        const auto path=dir.filePath("shared.json");
        ProjectStore a(path), b(path);
        a.load();b.load();
        QCOMPARE(a.save(project()),QString());
        QVERIFY(!b.save(project()).isEmpty());
        b.load();
        auto next=project();
        next["variables"]=QVariantList{};
        QCOMPARE(b.save(next),QString());
        QVERIFY(!a.save(project()).isEmpty());
        QCOMPARE(a.load().value("project").toMap(),next);
    }
    void validateAndKeepWorkingCopy() {
        QTemporaryDir dir;
        const auto path=dir.filePath("active.json");
        ProjectStore store(path);
        store.load();
        QCOMPARE(store.save(project()),QString());
        auto invalid=project();
        invalid["devices"]=QVariantList{device,device};
        QVERIFY(!store.save(invalid).isEmpty());
        auto raw=variable;raw["kind"]="自由协议";
        auto other=raw;other["key"]="second";
        invalid=project();invalid["variables"]=QVariantList{raw,other};
        QVERIFY(!store.save(invalid).isEmpty());
        QFile bad(dir.filePath("损坏.json"));
        QVERIFY(bad.open(QIODevice::WriteOnly));bad.write("{");bad.close();
        QVERIFY(!store.importFile(QUrl::fromLocalFile(bad.fileName())).value("error").toString().isEmpty());
        QCOMPARE(store.load().value("project").toMap(),project());
    }
    void legacyWorkspaceIsLeftUntouched() {
        QTemporaryDir dir;
        const auto field = dir.filePath("field.json");
        const auto legacy = QUrl::fromLocalFile(field + ".demo.json");
        auto sample = project();
        sample["format"] = "CommunicationWorkbench.Demo";
        const auto bytes = QJsonDocument::fromVariant(sample).toJson();
        QFile original(legacy.toLocalFile());
        QVERIFY(original.open(QIODevice::WriteOnly));
        QCOMPARE(original.write(bytes), bytes.size());
        original.close();

        ProjectStore store(field);
        QVERIFY(store.load().value("missing").toBool());
        auto empty = project();
        empty["devices"] = empty["variables"] = QVariantList{};
        QCOMPARE(store.save(empty), QString());
        QCOMPARE(store.load().value("project").toMap(), empty);
        QVERIFY(store.importFile(legacy).contains("error"));
        QVERIFY(!store.save(sample).isEmpty());
        QVERIFY(!store.exportFile(legacy, project()).isEmpty());
        QVERIFY(!store.exportLines(legacy, {}).isEmpty());
        QVERIFY(!store.writeText(legacy, "text").isEmpty());
        QVERIFY(original.open(QIODevice::ReadOnly));
        QCOMPARE(original.readAll(), bytes);
    }
    void unreadableFieldNeedsExplicitReplacement() {
        QTemporaryDir dir;
        const auto path = dir.filePath("field.json");
        QFile original(path);
        const QByteArray damaged("{broken");
        QVERIFY(original.open(QIODevice::WriteOnly));
        QCOMPARE(original.write(damaged), damaged.size());
        original.close();

        ProjectStore store(path);
        QVERIFY(store.load().contains("error"));
        QVERIFY(!store.save(project()).isEmpty());
        QVERIFY(original.open(QIODevice::ReadOnly));
        QCOMPARE(original.readAll(), damaged);
        original.close();
        QCOMPARE(store.save(project(), true), QString());
        QCOMPARE(store.load().value("project").toMap(), project());
        const QDir backups(store.backupDirectory());
        const auto files = backups.entryList({"*.json"}, QDir::Files);
        QCOMPARE(files.size(), 1);
        QFile copy(backups.filePath(files.first()));
        QVERIFY(copy.open(QIODevice::ReadOnly));
        QCOMPARE(copy.readAll(), damaged);
    }
    void rejectInvalidLineConfiguration() {
        QTemporaryDir dir;
        ProjectStore store(dir.filePath("现场.json"));
        store.load();
        const QVariantMap variableKpi{{"id","output"},{"name","产量"},{"source","variable"}};
        const QVariantMap targetKpi{{"id","target"},{"name","目标"},{"source","constant"}};
        const QVariantMap yieldKpi{{"id","yield"},{"name","良率"},{"source","variable"}};
        QVariantMap line{{"name","线1"},{"stations",QVariantList{}},{"kpis",QVariantList{variableKpi,targetKpi,yieldKpi}}};
        auto valid = project(); valid["lines"] = QVariantList{line};
        QCOMPARE(store.save(valid),QString());
        for (const auto &invalidKpis : QVariantList{QString("wrong"), QVariantList{42},
                QVariantList{QVariantMap{{"name"," "},{"source","variable"}}},
                QVariantList{QVariantMap{{"name","产量"},{"source","wrong"}}}}) {
            auto bad = line; bad["kpis"] = invalidKpis;
            auto candidate = valid; candidate["lines"] = QVariantList{bad};
            QVERIFY(!store.save(candidate).isEmpty());
            QVERIFY(!store.exportLines(QUrl::fromLocalFile(dir.filePath("bad.json")),QVariantList{bad}).isEmpty());
        }
        for (const auto &key : {"rules","params","solos","stations"}) {
            auto bad=line; bad[key]=QVariantList{false};
            auto candidate=valid; candidate["lines"]=QVariantList{bad};
            QVERIFY(!store.save(candidate).isEmpty());
        }
        auto repeated=line; repeated["id"]="line-id";
        auto candidate=valid; candidate["lines"]=QVariantList{repeated,repeated};
        QVERIFY(!store.save(candidate).isEmpty());
        const QVariantMap sameStation{{"id","station-id"},{"name","单元"}};
        repeated["stations"]=QVariantList{sameStation,sameStation};
        candidate["lines"]=QVariantList{repeated};
        QVERIFY(!store.save(candidate).isEmpty());
        QCOMPARE(store.load().value("project").toMap(),valid);
    }
    void lineOrderSurvivesExport() {
        QTemporaryDir dir;
        ProjectStore store(dir.filePath("工程.json"));
        const QVariantList stations{QVariantMap{{"id","b"},{"name","印刷机"}},QVariantMap{{"id","a"},{"name","上板机"}}};
        const QVariantList lines{QVariantMap{{"id","smt"},{"name","SMT-1 线"},{"stations",stations}}};
        const auto out=QUrl::fromLocalFile(dir.filePath("产线.json"));
        QCOMPARE(store.exportLines(out,lines),QString());
        QCOMPARE(store.importLines(out).value("lines").toList(),lines);
    }
    void importHistoricalLineFormats() {
        QTemporaryDir dir;
        ProjectStore store(dir.filePath("current.json"));
        const QVariantMap line{{"name","旧线"},{"stations",QVariantList{}}};
        const QVariantList lines{line};
        const QVariantMap legacy{{"schema","communicationkernel.lines.v1"},{"lines",lines}};
        QFile input(dir.filePath("lines.json"));
        const auto url=QUrl::fromLocalFile(input.fileName());
        const QVariantList web{QVariantMap{{"Id","line-1"},{"Name","车间 A"},{"Stations",QVariantList{QVariantMap{{"RouteId","PLC-1"}}}}}};
        QVERIFY(input.open(QIODevice::WriteOnly|QIODevice::Truncate));
        input.write(QJsonDocument::fromVariant(web).toJson()); input.close();
        QCOMPARE(store.importLines(url).value("lines").toList(),web);
        for (const auto &shape : QVariantList{line,lines,legacy}) {
            QVERIFY(input.open(QIODevice::WriteOnly|QIODevice::Truncate));
            input.write(QJsonDocument::fromVariant(shape).toJson()); input.close();
            QCOMPARE(store.importLines(url).value("lines").toList(),lines);
        }
        for (const auto &invalid : QVariantList{QVariantMap{{"format","unknown"},{"name","线"},{"stations",QVariantList{}}},
                QVariantMap{{"format","CommunicationWorkbench.Lines"},{"version",2},{"lines",lines}},
                QVariantMap{{"schema","communicationkernel.lines.v1"},{"lines",QVariantList{123}}}}) {
            QVERIFY(input.open(QIODevice::WriteOnly|QIODevice::Truncate));
            input.write(QJsonDocument::fromVariant(invalid).toJson()); input.close();
            QVERIFY(store.importLines(url).contains("error"));
        }
    }
    void webHistoryAndConfigurationCommitTogether() {
        QTemporaryDir dir;
        ProjectStore store(dir.filePath("native.json"));
        store.load();
        auto baseline=project();
        QCOMPARE(store.save(baseline),QString());
        QFile lines(dir.filePath("web-lines.json"));
        QVERIFY(lines.open(QIODevice::WriteOnly)); lines.write("[]"); lines.close();
        QFile history(dir.filePath("web-alarm-log.json"));
        QVERIFY(history.open(QIODevice::WriteOnly)); history.write("{"); history.close();
        QVERIFY(store.readWebDirectory(QUrl::fromLocalFile(dir.path())).contains("error"));
        QCOMPARE(store.load().value("project").toMap(),baseline);
        const QVariantMap event{{"key","web/r"},{"name","旧警报"},{"raisedAt",1000},{"endedAt",1100},{"source","Web"}};
        auto merged=baseline; merged["importedAlarmHistory"]=QVariantList{event};
        auto invalid=merged; invalid["lines"]=QVariantList{false};
        QVERIFY(!store.save(invalid).isEmpty());
        QCOMPARE(store.load().value("project").toMap(),baseline);
        QCOMPARE(store.save(merged),QString());
        QCOMPARE(store.load().value("project").toMap(),merged);
    }
    void quarantineCorruptProject() {
        QTemporaryDir dir;
        const auto path=dir.filePath("bad.json");
        QFile corrupt(path);
        QVERIFY(corrupt.open(QIODevice::WriteOnly));
        const QByteArray broken("{ not valid json");
        corrupt.write(broken);
        corrupt.close();
        ProjectStore store(path);
        QVERIFY(store.load().contains("error"));
        QVERIFY(!store.save(project()).isEmpty());
        const auto moved=store.quarantineCurrent();
        QVERIFY(!moved.contains("error"));
        const QString archived=moved.value("movedTo").toString();
        QVERIFY(!archived.isEmpty() && QFileInfo::exists(archived));
        QVERIFY(!QFileInfo::exists(path));
        QFile verifyFile(archived);
        QVERIFY(verifyFile.open(QIODevice::ReadOnly));
        QCOMPARE(verifyFile.readAll(),broken);
        QCOMPARE(store.save(project()),QString());
        QCOMPARE(store.load().value("project").toMap(),project());
    }
    void singleInstanceGuardActivatesExisting() {
        QTemporaryDir dir;
        const auto pathA=dir.filePath("lineA.json");
        const auto pathB=dir.filePath("lineB.json");
        {
            SingleInstanceGuard primary(pathA);
            QSignalSpy activated(&primary,&SingleInstanceGuard::activateRequested);
            QVERIFY(primary.tryAcquire());
            QVERIFY(primary.isPrimary());
            // A second launch on the same project is rejected and activates the primary.
            SingleInstanceGuard duplicate(pathA);
            QVERIFY(!duplicate.tryAcquire());
            QVERIFY(!duplicate.isPrimary());
            QTRY_COMPARE_WITH_TIMEOUT(activated.size(),1,2000);
            // A different project file can still open independently.
            SingleInstanceGuard other(pathB);
            QVERIFY(other.tryAcquire());
        }
        // Once primary exits, a new instance on the same project can acquire cleanly.
        SingleInstanceGuard restarted(pathA);
        QVERIFY(restarted.tryAcquire());
    }
};
QTEST_GUILESS_MAIN(ProjectTests)
#include "project_tests.moc"
