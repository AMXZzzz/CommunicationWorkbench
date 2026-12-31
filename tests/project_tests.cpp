#include "projectstore.h"
#include "singleinstance.h"
#include "accountsession.h"
#include <QStandardPaths>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QSettings>
#include <QSqlDatabase>
#include <QSqlQuery>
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
    void directDevicePointTypes() {
        QTemporaryDir root;
        ProjectStore store(root.filePath("direct.json"));
        store.load();
        for (const auto &protocol:QStringList{"mitsubishi-mc","omron-fins","opc-ua"}) {
            auto data=project(),d=device,v=variable;
            d["protocol"]=protocol;
            v["address"]=protocol=="opc-ua"?"ns=1;s=Counter":"D100";
            data["devices"]=QVariantList{d};
            data["variables"]=QVariantList{v};
            QCOMPARE(store.save(data),QString());
            for (const auto &kind:QStringList{"自由协议","StringFp"}) {
                v["kind"]=kind;
                data["variables"]=QVariantList{v};
                QVERIFY(store.save(data).contains("不支持该变量类型"));
            }
        }
    }
    void bracketNamesStayLiteral() {
        QTemporaryDir root;
        ProjectStore a(root.filePath("line1.json")),b(root.filePath("line[1].json"));
        const auto today=QDate::currentDate().toString(Qt::ISODate);
        auto row=[](QString id){return QVariantMap{{"auditId",id},{"message",id}};};
        QCOMPARE(a.stageActions({row("original")}),QString());
        QCOMPARE(b.stageActions({row("copy-1")}),QString());
        QCOMPARE(b.stageActions({row("copy-2")}),QString());
        QCOMPARE(b.appendActions({row("copy-3")}),QString());
        QCOMPARE(b.recentActions().size(),3);
        QVERIFY(!b.auditCsv(today)["csv"].toString().contains("original"));
        QCOMPARE(a.recoverActions(),QString());
        QCOMPARE(a.auditCsv(today)["count"].toInt(),1);
        QVERIFY(a.auditCsv(today)["csv"].toString().contains("original"));
    }
    void damagedHistoryCheckpointDoesNotStopNewSamples() {
        QTemporaryDir dir;
        const auto path=dir.filePath("archive.sqlite");
        QFile broken(path+".pending");
        QVERIFY(broken.open(QIODevice::WriteOnly));
        broken.write("{");
        broken.close();
        TrendStore store(path);
        const auto now=QDateTime::currentMSecsSinceEpoch();
        store.push("A",now,"123","",0);
        store.inspect();
        QTRY_COMPARE(store.usage()["latest"].toLongLong(),now);
        QVERIFY(store.problem().contains("已保留"));
        QCOMPARE(store.pendingRetry(),0);
        QCOMPARE(store.dropped(),0);
        QCOMPARE(QDir(dir.path()).entryList({"*.pending.invalid-*"}).size(),1);
    }
    void archiveRecoversLockAndOutOfOrderExtrema() {
        QTemporaryDir root;
        const auto path=root.filePath("transient.sqlite");
        TrendStore store(path);
        const auto t=QDateTime::currentMSecsSinceEpoch()-10000;
        store.push("A",t,"10","",0);
        store.inspect();
        QTRY_COMPARE(store.usage()["latest"].toLongLong(),t);
        const QString connection="archive-observer";
        {
            auto db=QSqlDatabase::addDatabase("QSQLITE",connection);
            db.setDatabaseName(path);
            QVERIFY(db.open());
            QSqlQuery query(db);
            QVERIFY(query.exec("BEGIN IMMEDIATE"));
            store.push("A",t+100,"11","",0);
            store.push("A",t+200,"12","write",2);
            store.flush();
            QTRY_COMPARE_WITH_TIMEOUT(store.pendingRetry(),2,6000);
            QVERIFY(!store.problem().isEmpty());
            QVERIFY(query.exec("ROLLBACK"));
            store.push("A",t+300,"13","",0);
            store.flush();
            QTRY_COMPARE_WITH_TIMEOUT(store.pendingRetry(),0,6000);
            QCOMPARE(store.problem(),QString());
            QCOMPARE(store.dropped(),0);
            QVERIFY(query.exec("SELECT v,k FROM samples ORDER BY t"));
            for(int i=0;i<4;++i) {
                QVERIFY(query.next());
                QCOMPARE(query.value(0).toInt(),10+i);
                QCOMPARE(query.value(1).toInt(),i==2 ? 2:0);
            }
            QVERIFY(!query.next());
        }
        QSqlDatabase::removeDatabase(connection);
        QCOMPARE(store.configure({{"intervalMs",5000},{"capacityMiB",64},{"onChange",true},{"heartbeatMs",60000}}),QString());
        store.push("B",t+1000,"10","",0);
        store.push("B",t+1010,"99","",0);
        store.push("C",t+5000,"200","",0);
        store.push("B",t+6100,"99","",0);
        store.inspect();
        QTRY_COMPARE(store.usage()["latest"].toLongLong(),t+5000);
    }
    void stagedAuditSurvivesRestartAndTornAppend() {
        QTemporaryDir root;
        const auto path=root.filePath("test.json");
        const auto today=QDate::currentDate().toString(Qt::ISODate);
        const auto yesterday=QDate::currentDate().addDays(-1).toString(Qt::ISODate);
        auto row=[](QString day,QString key) {return QVariantMap{{"auditId",key},{"stamp",day+" 01:00:00.001"},{"message",key}};};
        QString tail;
        {
            ProjectStore first(path);
            const auto a=row(today,"A"),b=row(today,"B");
            QVERIFY(first.stageActions({row(yesterday,"old"),a,b}).isEmpty());
            tail=QDir(first.logDirectory()).filePath("test.json.tasks-"+today+".jsonl");
            QVERIFY(QDir().mkpath(tail)); // Simulate a file-open failure after staging.
            QVERIFY(!first.recoverActions().isEmpty());
            QVERIFY(QDir().rmdir(tail));
            QVERIFY(first.stageActions({row(today,"C")}).isEmpty());
            QFile file(tail);
            QVERIFY(file.open(QIODevice::WriteOnly));
            file.write(QJsonDocument::fromVariant(a).toJson(QJsonDocument::Compact)+'\n');
            file.write(QJsonDocument::fromVariant(b).toJson(QJsonDocument::Compact).left(17));
        }
        ProjectStore next(path);
        QCOMPARE(next.recoverActions(),QString());
        QCOMPARE(next.recoverActions(),QString());
        QCOMPARE(next.auditCsv(yesterday)["count"].toInt(),1);
        QCOMPARE(next.auditCsv(today)["count"].toInt(),3);
        const auto rows=next.recentActions();
        QCOMPARE(rows.size(),4);
        QCOMPARE(rows[0].toMap()["message"].toString(),"C");
        QCOMPARE(rows[1].toMap()["message"].toString(),"B");
        QCOMPARE(rows[2].toMap()["message"].toString(),"A");
    }

    void archiveFinishesWhenPollingStops() {
        QTemporaryDir dir;
        TrendStore store(dir.filePath("paused.sqlite"));
        auto policy=store.policy();
        policy["intervalMs"]=1000;
        QCOMPARE(store.configure(policy),QString());
        const auto start=QDateTime::currentMSecsSinceEpoch()-5000;
        store.push("wire",start,"4","",0);
        store.push("wire",start+100,"7","",0);
        store.push("wire",start+200,"6","",0);
        // No more samples arrive. The pending window must still reach the database.
        QTRY_VERIFY_WITH_TIMEOUT(([&]{
            store.inspect();
            return store.usage()["latest"].toLongLong()==start+200;
        }()),3500);
    }

    void archivePolicyKeepsPeaksAndQualityTransitions() {
        QTemporaryDir dir;
        const auto path=dir.filePath("history.sqlite");
        const auto now=QDateTime::currentMSecsSinceEpoch();
        QVariantMap policy{{"capacityMiB",128},{"intervalMs",1000},{"onChange",true},{"heartbeatMs",5000}};
        {
            TrendStore store(path);
            QVERIFY(!store.configure({{"capacityMiB",-1}}).isEmpty());
            QCOMPARE(store.configure(policy),QString());
            auto push=[&](int t,QString v,int kind=0){store.push("wire",now-10000+t,v,"",kind);};
            push(0,"2");push(100,"2");push(200,"99");push(300,"-1");push(1000,"2");
            push(1300,"2");push(2500,"2");push(6000,"2");
            push(6100,"",1);push(6200,"2");push(6300,"1",2);push(6400,"",3);
        }
        TrendStore store(path);
        QCOMPARE(store.policy(),policy);
        store.inspect();
        QTRY_VERIFY(store.usage()["bytes"].toLongLong()>0);
        QCOMPARE(store.usage()["oldest"].toLongLong(),now-10000);
        const auto out=dir.filePath("range.csv");
        const auto id=store.request("desktop",{QVariantMap{{"wire","wire"}}},600,now,true,QUrl::fromLocalFile(out));
        QVariantMap result;
        for (int i=0;i<100;++i) {
            QTest::qWait(20);
            result=store.take("desktop",id);
            if (!result["pending"].toBool()) break;
        }
        QCOMPARE(result["count"].toInt(),9);
        QFile file(out);
        QVERIFY(file.open(QIODevice::ReadOnly));
        const auto csv=file.readAll();
        for(int t:{0,200,300,1000,6000,6100,6200,6300,6400})QVERIFY(csv.contains(QByteArray::number(now-10000+t)));
    }

    void trendPersistenceAndAudit() {
        QTemporaryDir dir;
        const auto path=dir.filePath("test.json");
        const auto now=QDateTime::currentMSecsSinceEpoch();
        const QVariantMap channel{{"name","目标宽度"},{"unit","mm"},{"wire","test-1"},{"period",200}};
        {
            ProjectStore store(path);
            auto *db=store.trends();
            for(int i=0;i<2000;++i)
                db->push("test-1",now-450000+i*200,i==50?"455.3":"160.0",{},0);
            db->push("test-1",now-4000,"","丢失",1);
            db->push("test-1",now-3000,"0","写入",2);
            db->push("test-1",now-2000,"","温度报警",3);
            db->push("test-1",now-1000,"ON","",0);
            db->push("other",now-1000,"90","",0);
            QVERIFY(store.appendActions({QVariantMap{{"actor","Alpha"},{"ip","127.0.0.1"},{"message","=BAD()"},
                {"oldValue","110.0"},{"newValue","122.3"}}}).isEmpty());
            const auto audit=store.auditCsv(QDate::currentDate().toString(Qt::ISODate))["csv"].toString();
            QVERIFY(audit.contains("Alpha") && audit.contains("'=BAD()") && audit.contains("122.3"));
            QVERIFY(store.auditCsv("../backup").contains("error"));
        }
        ProjectStore store(path);
        auto *db=store.trends();
        auto load=[&](const QString &id,const QString &owner){
            QVariantMap result;
            for (int i=0;i<150;++i) {
                QTest::qWait(20);
                result=db->take(owner,id);
                if(!result["pending"].toBool())break;
            }
            return result;
        };
        auto id=db->request("a",{channel},600,now,false,{});
        QVERIFY(db->take("b",id).contains("error"));
        const auto reply=load(id,"a");
        QVERIFY2(reply.contains("series"),qPrintable(reply["error"].toString()));
        const auto series=reply["series"].toList().first().toMap();
        QCOMPARE(series["count"].toInt(),2001);
        QCOMPARE(series["markers"].toList().size(),3);
        const auto points=series["points"].toList();
        QVERIFY(points.size()<2001);
        bool peak=false,gap=false;
        for(const auto &p:points) {
            const auto y=p.toList().last();
            peak|=y.toDouble()==455.3;
            gap|=y.isNull();
        }
        QVERIFY(peak && gap);
        QCOMPARE(points.last().toList().last().toDouble(),1.);
        const auto out=dir.filePath("test.csv");
        id=db->request("desktop",{channel},86400,now,true,QUrl::fromLocalFile(out));
        QCOMPARE(load(id,"desktop")["count"].toInt(),2004);
        QFile file(out);
        QVERIFY(file.open(QIODevice::ReadOnly));
        const auto data=file.readAll();
        QVERIFY(data.contains("455.3") && data.contains("ON") && data.count('\n')==2005);
        id=db->request("web",{channel},86400,now,true,{});
        QByteArray saved;
        QVariantMap block;
        do {
            block=load(id,"web");
            saved+=QByteArray::fromBase64(block["chunk"].toByteArray());
        }while(block["more"].toBool());
        QCOMPARE(saved.size(),data.size());
        QVERIFY(saved==data);
        const auto ticket=db->request("web",{channel},600,now,false,{});
        db->discard("other",ticket);
        QVERIFY(!db->take("web",ticket).contains("error"));
        db->discard("web",ticket);
        QVERIFY(db->take("web",ticket).contains("error"));
        for(int i=0;i<10000;++i)
            db->push("gaps",now-20000+i*2,i%2?"":"80",i%2?"失联":"",i%2);
        const auto interrupted=load(db->request("test",{QVariantMap{{"wire","gaps"}}},600,now,false,{}),"test");
        QCOMPARE(interrupted["count"].toInt(),10000);
        const auto group=interrupted["series"].toList().first().toMap();
        QVERIFY(group["points"].toList().size()<200);
        QCOMPARE(group["markers"].toList().size(),120);
    }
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
        QStandardPaths::setTestModeEnabled(true);
        {
            SingleInstanceGuard primary;
            QSignalSpy activated(&primary,&SingleInstanceGuard::activateRequested);
            QVERIFY(primary.tryAcquire());
            QVERIFY(primary.isPrimary());
            // All launches share the user lock regardless of the requested project.
            SingleInstanceGuard duplicate;
            QVERIFY(!duplicate.tryAcquire());
            QVERIFY(!duplicate.isPrimary());
            QTRY_COMPARE_WITH_TIMEOUT(activated.size(),1,2000);
            SingleInstanceGuard other;
            QVERIFY(!other.tryAcquire());
        }
        // Exiting releases the lock for the next launch.
        SingleInstanceGuard restarted;
        QVERIFY(restarted.tryAcquire());
    }
    void accountRoles() {
        QTemporaryDir dir;
        const auto file=dir.filePath("accounts.json");
        AccountSession auth(file);
        QSignalSpy done(&auth,&AccountSession::result);
        auto result=[&]() -> QString {
            if(done.isEmpty()&&!done.wait(15000))return "timeout";
            return done.takeFirst().first().toString();
        };
        QVERIFY(!auth.configured());
        QVERIFY(!auth.resetAvatar().isEmpty());
        auth.saveAccount("other","管理员","12345678",true,true);
        QVERIFY(!result().isEmpty());
        auth.setup("管理员","test-only-pass");
        QCOMPARE(result(),QString());
        QVERIFY(auth.administrator() && auth.canConfigure() && auth.canOperate());
        auth.removeAccount("管理员"); QVERIFY(!result().isEmpty());
        auth.saveAccount("管理员","员工","",false,false); QVERIFY(!result().isEmpty());
        auth.saveAccount("Line1","员工","test-only-pass",true,true);
        QCOMPARE(result(),QString());
        auth.saveAccount("line1","管理员","test-only-pass",true,true); QVERIFY(!result().isEmpty());
        QCOMPARE(auth.accounts().size(),2);
        QCOMPARE(auth.recentUsers(),QStringList{"管理员"});
        const auto png=QByteArray::fromBase64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=");
        QCOMPARE(auth.updateAvatar(png),QString());
        const QString avatar=auth.avatar();
        QVERIFY(avatar.startsWith("data:image/png;base64,"));
        QVERIFY(!auth.accounts().last().toMap().contains("hash"));
        QFile f(file);QVERIFY(f.open(QIODevice::ReadOnly));
        auto data=f.readAll();f.close();
        QVERIFY(!data.contains("test-only-pass"));
        QVERIFY(data.contains("员工"));
        auto legacyDoc=QJsonDocument::fromJson(data).object();
        legacyDoc.remove("recentUsers");
        const auto oldFile=dir.filePath("legacy.json");
        QFile legacyFile(oldFile);
        QVERIFY(legacyFile.open(QIODevice::WriteOnly));
        legacyFile.write(QJsonDocument(legacyDoc).toJson());
        legacyFile.close();
        AccountSession legacy(oldFile);
        legacy.restoreLoginHistory({"missing","管理员","管理员"});
        QCOMPARE(legacy.recentUsers(),QStringList{"管理员"});
        QVERIFY(legacy.user().isEmpty() && !legacy.canOperate());
        // An existing account file must still load after renaming the read-only role.
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write(data.replace("员工","查看员"));f.close();
        auth.logout();
        QVERIFY(!auth.canOperate() && auth.accounts().isEmpty());
        QVERIFY(auth.avatar().isEmpty());
        AccountSession persisted(file);
        QVERIFY(persisted.configured() && persisted.user().isEmpty());
        persisted.login("管理员","test-only-pass");
        QTRY_VERIFY_WITH_TIMEOUT(persisted.administrator(),10000);
        QCOMPARE(persisted.avatar(),avatar);
        QCOMPARE(persisted.recentUsers(),QStringList{"管理员"});
        QCOMPARE(persisted.accounts().last().toMap()["role"].toString(),QString("员工"));
        persisted.logout();
        auth.setup("other","12345678"); QVERIFY(!result().isEmpty());
        auth.login("line1","not correct"); QVERIFY(!result().isEmpty());
        QCOMPARE(auth.recentUsers(),QStringList{"管理员"});
        auth.login("line1","test-only-pass"); QCOMPARE(result(),QString());
        QCOMPARE(auth.recentUsers(),(QStringList{"Line1","管理员"}));
        QCOMPARE(AccountSession(file).recentUsers(),auth.recentUsers());
        QCOMPARE(auth.user(),QString("Line1"));
        QCOMPARE(auth.role(),QString("员工"));
        QVERIFY(auth.avatar().isEmpty());
        QVERIFY(!auth.canOperate() && !auth.canConfigure());
        auth.saveAccount("Line1","管理员","",true,false); QVERIFY(!result().isEmpty());
        auth.changePassword("wrong","new-password"); QVERIFY(!result().isEmpty());
        auth.changePassword("test-only-pass","new-password"); QCOMPARE(result(),QString());
        auth.logout();
        auth.login("Line1","test-only-pass"); QVERIFY(!result().isEmpty());
        for(const auto &role:QStringList{"操作员","工程师","停用"}){
            auth.login("管理员","test-only-pass"); QCOMPARE(result(),QString());
            auth.saveAccount("Line1",role=="停用"?QString("工程师"):role,"",role!="停用",false);
            QCOMPARE(result(),QString());
            QCOMPARE(auth.recentUsers().first(),QString("管理员"));
            QCOMPARE(auth.recentUsers().contains("Line1"),role!="停用");
            auth.logout();
            auth.login("Line1","new-password");
            QCOMPARE(result().isEmpty(),role!="停用");
            QCOMPARE(auth.canOperate(),role!="停用");
            QCOMPARE(auth.canConfigure(),role=="工程师");
            QVERIFY(!auth.administrator());
            auth.removeAccount("管理员"); QVERIFY(!result().isEmpty());
            auth.logout();
        }
        auth.login("管理员","test-only-pass"); QCOMPARE(result(),QString());
        auth.removeAccount("Line1"); QCOMPARE(result(),QString());
        QCOMPARE(AccountSession(file).recentUsers(),QStringList{"管理员"});
        QCOMPARE(auth.avatar(),avatar);
        QCOMPARE(auth.resetAvatar(),QString());
        QVERIFY(auth.avatar().isEmpty());
        QCOMPARE(auth.accounts().size(),1);
        QVERIFY(f.open(QIODevice::WriteOnly));f.write("broken");f.close();
        AccountSession broken(file);
        QVERIFY(broken.configured() && !broken.problem().isEmpty());
    }
    void passwordRecovery() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const auto file=dir.filePath("accounts.json");
        AccountSession session(file);
        QSignalSpy done(&session,&AccountSession::result);
        QSignalSpy issued(&session,&AccountSession::recoveryCodeIssued);
        QSignalSpy audit(&session,&AccountSession::audit);
        auto result=[&]() -> QString {
            if(done.isEmpty()&&!done.wait(15000))return "timeout";
            return done.takeFirst().first().toString();
        };
        auto takeCode=[&]{return issued.isEmpty()?QString():issued.takeFirst().first().toString();};
        auto read=[&]{
            QFile f(file);
            return f.open(QIODevice::ReadOnly)?f.readAll():QByteArray{};
        };
        session.recoverPassword("Admin","unknown","replacement");
        QCOMPARE(result(),QString("当前账号无权执行此操作"));
        QVERIFY(!QFile::exists(file));
        session.setup("Admin","local-old-password");
        QCOMPARE(result(),QString());
        const auto first=takeCode();
        QCOMPARE(first.size(),39);
        QVERIFY(session.hasRecoveryCode());
        QVERIFY(!session.accounts().first().toMap().contains("recovery"));
        session.recoverPassword("Admin",first,"new-password");
        QCOMPARE(result(),QString("当前账号无权执行此操作"));
        session.generateRecoveryCode("wrong");
        QCOMPARE(result(),QString("当前密码不正确"));
        QVERIFY(issued.isEmpty());
        session.generateRecoveryCode("local-old-password");
        QCOMPARE(result(),QString());
        const auto code=takeCode();
        QVERIFY(code.size()==39 && code!=first);
        session.saveAccount("Line1","操作员","test-line-pass",true,true);
        QCOMPARE(result(),QString());
        QVERIFY(issued.isEmpty());
        QCOMPARE(session.updateAvatar("test-png"),QString());
        const auto avatar=session.avatar();
        session.logout();
        QVERIFY(!session.hasRecoveryCode());
        session.generateRecoveryCode("local-old-password");
        QCOMPARE(result(),QString("当前账号无权执行此操作"));
        const auto before=read();
        QVERIFY(!before.isEmpty());
        QVERIFY(!before.contains(code.toUtf8()));
        QVERIFY(!before.contains(QString(code).remove('-').toUtf8()));
        const QString invalid="账号或恢复码无效，或账号已停用";
        session.recoverPassword("Admin",first,"new-password");
        QCOMPARE(result(),invalid);
        session.recoverPassword("Line1",code,"new-password");
        QCOMPARE(result(),invalid);
        session.recoverPassword("not-found",code,"new-password");
        QCOMPARE(result(),invalid);
        session.recoverPassword("admin",code,"short");
        QCOMPARE(result(),QString("新密码至少 8 个字符"));
        QCOMPARE(read(),before);
        QVERIFY(issued.isEmpty());
        // A failed commit must not consume the code or display a replacement.
        const auto saved=dir.filePath("saved.json");
        QVERIFY(QFile::rename(file,saved));
        QVERIFY(QDir().mkdir(file));
        session.recoverPassword("admin",code,"not-persisted");
        QCOMPARE(result(),QString("账号保存失败，请检查本机目录权限"));
        QVERIFY(issued.isEmpty());
        QVERIFY(session.user().isEmpty());
        QVERIFY(QDir().rmdir(file));
        QVERIFY(QFile::rename(saved,file));
        QCOMPARE(read(),before);
        session.recoverPassword("admin",code.toLower().replace('-',' '),"new-password");
        QCOMPARE(result(),QString());
        const auto next=takeCode();
        QVERIFY(next.size()==39 && next!=code);
        QVERIFY(session.user().isEmpty() && !session.canOperate());
        QCOMPARE(session.recentUsers(),QStringList{"Admin"});
        QVERIFY(!read().contains("new-password"));
        for(const auto &entry:audit){
            const auto line=entry[1].toString();
            QVERIFY(!line.contains(first) && !line.contains(code) && !line.contains(next));
            QVERIFY(!line.contains("new-password"));
        }
        AccountSession restarted(file);
        QSignalSpy ready(&restarted,&AccountSession::result);
        QSignalSpy fresh(&restarted,&AccountSession::recoveryCodeIssued);
        restarted.recoverPassword("Admin",code,"another-pass");
        QVERIFY(ready.wait(12000));
        QCOMPARE(ready.takeFirst().first().toString(),invalid);
        restarted.login("admin","local-old-password");
        QVERIFY(ready.wait(12000));
        QVERIFY(!ready.takeFirst().first().toString().isEmpty());
        restarted.login("admin","new-password");
        QVERIFY(ready.wait(12000));
        QCOMPARE(ready.takeFirst().first().toString(),QString());
        QVERIFY(restarted.administrator());
        QCOMPARE(restarted.avatar(),avatar);
        QCOMPARE(restarted.accounts().size(),2);
        restarted.changePassword("new-password","final-password");
        QVERIFY(ready.wait(15000));
        QCOMPARE(ready.takeFirst().first().toString(),QString());
        QCOMPARE(fresh.size(),1);
        restarted.logout();
        restarted.recoverPassword("Admin",next,"another-pass");
        QVERIFY(ready.wait(12000));
        QCOMPARE(ready.takeFirst().first().toString(),invalid);
    }
    void recoveryInvalidation() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const auto file=dir.filePath("accounts.json");
        AccountSession auth(file);
        QSignalSpy done(&auth,&AccountSession::result);
        QSignalSpy issued(&auth,&AccountSession::recoveryCodeIssued);
        auto result=[&]() -> QString {
            if(done.isEmpty()&&!done.wait(15000))return "timeout";
            return done.takeFirst().first().toString();
        };
        auth.setup("owner","test-owner-pass");
        QCOMPARE(result(),QString());
        issued.clear();
        auth.saveAccount("worker","员工","local-pass",true,true);
        QCOMPARE(result(),QString());
        auth.logout();
        const QString invalid="账号或恢复码无效，或账号已停用";
        for(int i=0;i<3;++i){
            auth.login("worker","local-pass");
            QCOMPARE(result(),QString());
            QVERIFY(!auth.hasRecoveryCode());
            auth.generateRecoveryCode("local-pass");
            QCOMPARE(result(),QString());
            QCOMPARE(issued.size(),1);
            const auto code=issued.takeFirst().first().toString();
            auth.logout();
            auth.login("owner","test-owner-pass");
            QCOMPARE(result(),QString());
            auth.saveAccount("worker",i==2?"工程师":"员工",i==0?"local-pass":"",i!=1,false);
            QCOMPARE(result(),QString());
            if(i==1){
                auth.saveAccount("worker","员工","",true,false);
                QCOMPARE(result(),QString());
            }
            QVERIFY(issued.isEmpty());
            auth.logout();
            auth.recoverPassword("worker",code,"new-worker-pass");
            QCOMPARE(result(),invalid);
        }
        for(int i=0;i<4;++i){
            auth.recoverPassword("owner","incorrect","new-owner-pass");
            QCOMPARE(result(),i==3?QString("连续验证失败，请 30 秒后重试"):invalid);
        }
        auth.login("owner","test-owner-pass");
        QCOMPARE(result(),QString("尝试次数过多，请稍后再试"));
        auth.recoverPassword("owner","incorrect","new-owner-pass");
        QCOMPARE(result(),QString("尝试次数过多，请稍后再试"));
    }
    void actionLog() {
        QTemporaryDir dir;
        ProjectStore a(dir.filePath("field.json")), other(dir.filePath("second.json"));
        QVERIFY(a.appendActions({QVariantMap{{"message","first"}},QVariantMap{{"message","second"}}}).isEmpty());
        QCOMPARE(a.recentActions().first().toMap().value("message").toString(),QString("second"));
        QVERIFY(other.recentActions().isEmpty());
    }
};
QTEST_GUILESS_MAIN(ProjectTests)
#include "project_tests.moc"
