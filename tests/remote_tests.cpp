#include <QtTest>
#include "accountsession.h"
#include <QLockFile>
#include <QNetworkAccessManager>
#include <QNetworkProxy>
#include <QNetworkReply>
#include <QProcess>
#include <QRegularExpression>
#include <QScopeGuard>
#include <QTcpServer>
#include <QTcpSocket>
#include <QtEndian>
#include <array>
#include "../src/remote/remoteaccess.h"

class RemoteTests : public QObject
{
    Q_OBJECT
private slots:
    void tunnelTokenMigration() {
#ifdef Q_OS_WIN
        QTemporaryDir dir;
        const auto path=dir.filePath("access.json");
        const auto secret=QStringLiteral("test-secret-123");
        auto put=[&](QString fileName,QByteArray bytes){
            QFile file(fileName);QVERIFY(file.open(QIODevice::WriteOnly));QCOMPARE(file.write(bytes),bytes.size());
        };
        put(path,QJsonDocument(QJsonObject{{"token",secret},{"enabled",false}}).toJson());
        put(path+".frpc.json",secret.toUtf8());
        RemoteAccess first(path);
        first.restore();
        QVERIFY(first.settings()["hasToken"].toBool());
        QVERIFY(!QFileInfo::exists(path+".frpc.json"));
        QFile saved(path);
        QVERIFY(saved.open(QIODevice::ReadOnly));
        const auto bytes=saved.readAll();
        saved.close();
        QVERIFY(!bytes.contains(secret.toUtf8()));
        QVERIFY(bytes.contains("tokenDpapi"));
        RemoteAccess restored(path);
        restored.restore();
        QVERIFY(restored.settings()["hasToken"].toBool());
        QVERIFY(!restored.settings().contains("tokenDpapi"));
        QVERIFY(!restored.settings().contains("token"));
        QCOMPARE(restored.apply({{"token",""}},{}),QString());
        RemoteAccess cleared(path);
        cleared.restore();
        QVERIFY(!cleared.settings()["hasToken"].toBool());
        put(path,R"({"tokenDpapi":"broken"})");
        RemoteAccess damaged(path);
        damaged.restore();
        QVERIFY(!damaged.isListening());
        QVERIFY(!damaged.apply({},{}).isEmpty());
        QCOMPARE(damaged.apply({{"token","new-test-secret"}},{}),QString());
#endif
    }

    void localAndRemoteSessions()
    {
        QTemporaryDir folder;
        QVERIFY(folder.isValid());
        QTcpServer reserve;
        QVERIFY(reserve.listen(QHostAddress::LocalHost));
        const int port=reserve.serverPort();
        const QString primary=QString("http://127.0.0.1:%1/").arg(port);
        reserve.close();
        const auto file=folder.filePath("isolated.access.json");
        RemoteAccess web(file);
        AccountSession accounts(folder.filePath("accounts.json"));
        web.setAccounts(&accounts);
        accounts.setup("Admin","test-only-345");
        QTRY_VERIFY(accounts.administrator());
        accounts.saveAccount("shift","操作员","test-only-456",true,true);
        QTRY_COMPARE(accounts.accounts().size(),2);
        accounts.saveAccount("tech","工程师","test-only-789",true,true);
        QTRY_COMPARE(accounts.accounts().size(),3);
        QNetworkAccessManager client;
        client.setProxy(QNetworkProxy::NoProxy);
        int status=0;
        auto call=[&](const QString &base,QString path="session",QJsonObject body={},QByteArray csrf={},bool forwarded=false){
            QNetworkRequest req{QUrl(base+"api/"+path)};
            req.setTransferTimeout(3000);
            req.setAttribute(QNetworkRequest::RedirectPolicyAttribute,QNetworkRequest::ManualRedirectPolicy);
            req.setRawHeader("X-Workbench-Client","session");
            if(forwarded)req.setRawHeader("X-Forwarded-Proto","https");
            if(!csrf.isEmpty())req.setRawHeader("X-Workbench-CSRF",csrf);
            req.setHeader(QNetworkRequest::ContentTypeHeader,"application/json");
            auto *reply=body.isEmpty()?client.get(req):client.post(req,QJsonDocument(body).toJson());
            QSignalSpy done(reply,&QNetworkReply::finished);
            if(!reply->isFinished())done.wait(4000);
            status=reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            const auto result=QJsonDocument::fromJson(reply->readAll()).object();
            reply->deleteLater();
            return result;
        };

        QVERIFY(web.apply({{"enabled",true},{"port",port}},{}).isEmpty());
        QCOMPARE(web.addresses(),QStringList{primary});
        const auto direct=call(primary);
        QCOMPARE(status,200);
        QVERIFY(direct["localSession"].toBool());
        const auto csrf=direct["csrf"].toString().toLatin1();
        QVERIFY(!csrf.isEmpty());
        call(primary,"events");
        QCOMPARE(status,403);
        call(primary,"settings",{{"section","password"}},csrf);
        QCOMPARE(status,403);
        call(primary,"session",{},{},true);
        QCOMPARE(status,403);
        QVERIFY(web.apply({{"bind","192.0.2.1"}},{}).contains("口令"));
        QVERIFY(web.apply({{"proxyEnabled",true}},{}).contains("口令"));
        QVERIFY(web.apply({{"tunnel",true}},{}).contains("口令"));
        QVERIFY(web.apply({},"temporary-one").isEmpty());
        QCOMPARE(call(primary)["csrf"].toString().toLatin1(),csrf);

        // Both requests come from loopback. The configured backend must still require
        // authentication for a raw TCP relay with no forwarded headers.
        QVERIFY(web.apply({{"proxyEnabled",true},{"proxy","127.0.0.1"}},{}).isEmpty());
        QVERIFY(web.isListening());
        const QString local=web.addresses().first();
        QVERIFY(local!=primary);
        QVERIFY(QHostAddress(QUrl(local).host()).isLoopback());
        const auto localInfo=call(local);
        QVERIFY(localInfo["localSession"].toBool());
        client.clearConnectionCache();
        call(primary);
        QCOMPARE(status,401);
        call(primary,"login",{{"password","wrong"}});
        QCOMPARE(status,401);
        const auto remote=call(primary,"login",{{"password","temporary-one"}});
        QCOMPARE(status,200);
        QCOMPARE(remote["localSession"],QJsonValue(false));
        QVERIFY(!remote["csrf"].toString().isEmpty());
        QCOMPARE(call(primary)["csrf"],remote["csrf"]);
        QCOMPARE(remote["canOperate"].toBool(),false);
        call(primary,"action",{{"kind","write"},{"role","管理员"}},remote["csrf"].toString().toLatin1());
        QCOMPARE(status,403);
        auto login=[&](QString name,QString password) {
            return call(primary,"login",{{"account",name},{"password",password}});
        };
        auto shift=login("shift","test-only-456");
        QCOMPARE(status,200);
        QCOMPARE(shift["role"].toString(),"操作员");
        QVERIFY(shift["canOperate"].toBool() && !shift["canConfigure"].toBool());
        call(primary,"action",{{"kind","configure"}},shift["csrf"].toString().toLatin1());
        QCOMPARE(status,403);
        call(primary,"action",{{"kind","rawSend"}},shift["csrf"].toString().toLatin1());
        QCOMPARE(status,403);
        call(primary,"action",{{"kind","command"}},shift["csrf"].toString().toLatin1());
        QCOMPARE(status,409); // Passed authorization. No project bridge in this test.
        auto tech=login("tech","test-only-789");
        QCOMPARE(status,200);
        QVERIFY(tech["canConfigure"].toBool());
        call(primary,"settings",{{"section","password"}},tech["csrf"].toString().toLatin1());
        QCOMPARE(status,403);
        accounts.saveAccount("tech","员工","",false,false);
        QTRY_VERIFY(!accounts.busy());
        call(primary);
        QCOMPARE(status,401);
        login("tech","test-only-789");
        QCOMPARE(status,401);
        QCOMPARE(accounts.user(),"Admin");
        auto admin=login("Admin","test-only-345");
        QCOMPARE(admin["role"].toString(),"管理员");
        QCOMPARE(status,200);
        QCOMPARE(call(local)["csrf"],localInfo["csrf"]);
        QVERIFY(!web.apply({{"clearPassword",true}},{}).isEmpty());
        QVERIFY(web.apply({},"temporary-two").isEmpty());
        call(primary);
        QCOMPARE(status,401);
        QCOMPARE(call(local)["csrf"],localInfo["csrf"]);

        QVERIFY(web.apply({{"https",true},{"publicOrigin","https://example.test"}},{}).isEmpty());
        QVERIFY(call(local)["localSession"].toBool());
        call(primary);
        QCOMPARE(status,307);
        call(primary,"session",{},{},true);
        QCOMPARE(status,401);
        call(primary,"login",{{"password","temporary-two"}},{},true);
        QCOMPARE(status,200);
        QVERIFY(web.apply({{"proxyEnabled",false},{"https",false}},{}).isEmpty());
        client.clearConnectionCache();
        QCOMPARE(web.addresses(),QStringList{primary});
        QVERIFY(call(primary)["localSession"].toBool());
        QVERIFY(web.apply({{"clearPassword",true}},{}).isEmpty());
        QVERIFY(!web.settings().value("hasPassword").toBool());
        QVERIFY(call(primary)["localSession"].toBool());
    }

    void serveWithIsolatedProject()
    {
        QTemporaryDir folder;
        QVERIFY(folder.isValid());
        const auto file=folder.filePath("project.json");
        QTcpServer reserve;
        QVERIFY(reserve.listen(QHostAddress::LocalHost));
        const auto port=reserve.serverPort();
        QFile settings(file+".access.json");
        QVERIFY(settings.open(QIODevice::WriteOnly));
        settings.write(QJsonDocument(QJsonObject{{"enabled",true},{"localOnly",true},{"bind","127.0.0.1"},{"port",port}}).toJson());
        settings.close();
        reserve.close();
        QProcess host;
        host.setProcessChannelMode(QProcess::MergedChannels);
        auto environment=QProcessEnvironment::systemEnvironment();
        // Even without a usable GUI platform plugin, --serve must start and process commands.
        environment.insert("QT_QPA_PLATFORM","no-display-in-this-test");
        host.setProcessEnvironment(environment);
        host.start(QString::fromUtf8(WORKBENCH_TEST_APP),{"--serve","--project",file});
        QVERIFY(host.waitForStarted());
        const auto cleanup=qScopeGuard([&]{
            if (host.state()!=QProcess::NotRunning) { host.kill();host.waitForFinished(); }
        });
        QNetworkAccessManager client;
        client.setProxy(QNetworkProxy::NoProxy);
        const QString base=QString("http://127.0.0.1:%1/api/").arg(port);
        QByteArray csrf, etag, cursor;
        int status=0;
        auto call=[&](QString path,QJsonObject body=QJsonObject{},bool reuse=false){
            QNetworkRequest request{QUrl(base+path)};
            request.setTransferTimeout(3000);
            request.setRawHeader("X-Workbench-Client","session");
            if(reuse){
                request.setRawHeader("If-None-Match",etag);
                request.setRawHeader("X-Workbench-Cursor",cursor);
            }
            request.setRawHeader("X-Workbench-CSRF",csrf);
            request.setHeader(QNetworkRequest::ContentTypeHeader,"application/json");
            auto *reply=body.isEmpty()?client.get(request):client.post(request,QJsonDocument(body).toJson());
            QSignalSpy finished(reply,&QNetworkReply::finished);
            if(!reply->isFinished())finished.wait(4000);
            status=reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            const auto result=QJsonDocument::fromJson(reply->readAll()).object();
            if(path=="state" && status==200){
                etag=reply->rawHeader("ETag");
                cursor=result["cursor"].toString().toLatin1();
            }
            reply->deleteLater();
            return result;
        };
        QElapsedTimer start;
        start.start();
        while(host.state()!=QProcess::NotRunning && csrf.isEmpty() && start.elapsed()<8500){
            csrf=call("session")["csrf"].toString().toLatin1();
            if(csrf.isEmpty())QTest::qWait(80);
        }
        QVERIFY2(!csrf.isEmpty(),host.readAll().constData());
        checkBrowserScripts(QUrl(base));
        const auto initial=call("state");
        QCOMPARE(status,200);
        QVERIFY(initial["config"].toObject()["devices"].toArray().isEmpty());
        const auto profiles=initial["protocolOptions"].toObject();
        QCOMPARE(profiles["siemens-s7-1200"].toObject()["slot"].toInt(-1),1);
        QCOMPARE(profiles["siemens-s7-200smart"].toObject()["slot"].toInt(-1),0);
        QCOMPARE(profiles["panasonic-mewtocol"].toObject()["order"].toString(),"CDAB");
        QCOMPARE(profiles["mitsubishi-mc"].toObject()["port"].toInt(),5000);
        QCOMPARE(profiles["omron-fins"].toObject()["port"].toInt(),9600);
        QCOMPARE(profiles["opc-ua"].toObject()["port"].toInt(),4840);
        QVERIFY(profiles["opc-ua"].toObject()["opcUa"].toBool());
        for(const auto &key:{"mitsubishi-mc","omron-fins","opc-ua"})
            QCOMPARE(profiles[key].toObject()["modes"].toArray(),QJsonArray{"tcp"});
        QCOMPARE(profiles["modbus-tcp"].toObject()["port"].toInt(),502);
        QCOMPARE(profiles["raw-tcp"].toObject()["port"].toInt(),-1);
        QVERIFY(!cursor.isEmpty() && !etag.isEmpty());
        call("state",{},true);
        QCOMPARE(status,304);
        const QJsonArray routes{
            QJsonObject{{"RouteId","s7"},{"ProtocolId","siemens-s7-1200"},{"Address","127.0.0.1"}},
            QJsonObject{{"RouteId","mew"},{"ProtocolId","panasonic-mewtocol"},{"Address","127.0.0.1"}},
            QJsonObject{{"RouteId","ascii"},{"ProtocolId","modbus-ascii"},{"TransportKind","Serial"},{"SerialPort","COM5"}},
            QJsonObject{{"RouteId","mc"},{"ProtocolId","mitsubishi-mc"},{"Address","127.0.0.1"}},
            QJsonObject{{"RouteId","fins"},{"ProtocolId","omron-fins"},{"Address","127.0.0.1"}},
            QJsonObject{{"RouteId","ua"},{"ProtocolId","opc-ua"},{"Address","127.0.0.1"},{"EndpointPath","/UA/Line"}}};
        const auto imported=call("action",{{"kind","parseConfigPack"},{"section","devices"},
            {"revision",initial["revision"]},{"text",QString::fromUtf8(QJsonDocument(routes).toJson())}});
        const auto parsed=imported["records"].toArray();
        QCOMPARE(parsed.size(),6);
        QCOMPARE(parsed.at(3).toObject()["endpoint"].toString(),"127.0.0.1:5000");
        QCOMPARE(parsed.at(4).toObject()["endpoint"].toString(),"127.0.0.1:9600");
        QCOMPARE(parsed.at(5).toObject()["endpoint"].toString(),"127.0.0.1:4840/UA/Line");
        QCOMPARE(parsed.at(0).toObject()["slot"].toInt(),1);
        QCOMPARE(parsed.at(0).toObject()["endpoint"].toString(),"127.0.0.1:102");
        QCOMPARE(parsed.at(1).toObject()["order"].toString(),"CDAB");
        QCOMPARE(parsed.at(1).toObject()["endpoint"].toString(),"127.0.0.1:9094");
        QCOMPARE(parsed.at(2).toObject()["endpoint"].toString(),"COM5 · 9600 7N1");
        QTcpServer slave;
        QVERIFY(slave.listen(QHostAddress::LocalHost));
        const auto endpoint=QString("127.0.0.1:%1").arg(slave.serverPort());
        const QJsonObject device{{"id","local"},{"protocol","modbus-tcp"},{"endpoint",endpoint},{"station",1},
                                 {"name","回环"},{"autoConnect",false}};
        const QJsonObject edit{{"kind","configure"},{"section","devices"},{"revision",initial["revision"]},
                               {"records",QJsonArray{device}}};
        QLockFile lock(file+".lock");
        QVERIFY(lock.tryLock());
        QVERIFY(!call("action",edit)["error"].toString().isEmpty());
        QCOMPARE(status,409);
        lock.unlock();
        const auto unchanged=call("state");
        QCOMPARE(unchanged["revision"],initial["revision"]);
        QCOMPARE(unchanged["devices"].toArray().size(),0);
        QVERIFY(call("action",edit)["ok"].toBool());
        const auto delta=call("state",{},true);
        QCOMPARE(status,200);
        QVERIFY(delta["partial"].toBool());
        QVERIFY(delta.contains("devices") && !delta.contains("logs"));
        QCOMPARE(delta["config"].toObject()["devices"].toArray().size(),1);
        QFile saved(file);
        QVERIFY(saved.open(QIODevice::ReadOnly));
        QCOMPARE(QJsonDocument::fromJson(saved.readAll()).object()["devices"].toArray().size(),1);
        saved.close();
        call("action",edit);
        QCOMPARE(status,409);

        // The headless host must poll independently and expose the result via the same session.
        const QJsonObject point{{"key","counter"},{"name","计数"},{"deviceId","local"},{"kind","UInt16"},
                                {"address","40001"},{"byteLength",2},{"period",30000},{"poll",true},{"access","RW"}};
        const auto configured=call("action",{{"kind","configure"},{"section","variables"},
                                             {"revision",delta["revision"]},{"records",QJsonArray{point}}});
        QVERIFY2(configured["ok"].toBool(),qPrintable(configured["error"].toString()));
        const auto before=call("state");
        QCOMPARE(before["config"].toObject()["variables"].toArray().size(),1);
        const auto open=call("action",{{"kind","connect"},{"id","local"},{"revision",before["revision"]}});
        QVERIFY2(open["ok"].toBool(),qPrintable(open["error"].toString()));
        QTRY_VERIFY(slave.hasPendingConnections());
        auto *peer=slave.nextPendingConnection();
        QTRY_VERIFY(peer->bytesAvailable()>=12);
        const auto request=peer->read(12);
        QCOMPARE(request.mid(2).toHex(),"00000006010300000001");
        peer->write(request.left(4)+QByteArray::fromHex("0005010302002a"));
        QJsonObject reading;
        auto received=[&]{
            if(!reading.isEmpty())return true;
            const auto update=call("state",{},true);
            if(!update.contains("readings"))return false;
            const auto sample=update["readings"].toArray().at(0).toObject();
            if(!update["partial"].toBool() || update.contains("config") || sample["value"].toString()!="42")return false;
            reading=sample;
            return true;
        };
        QTRY_VERIFY(received());
        QCOMPARE(reading["key"].toString(),"counter");
        QVERIFY(!reading["error"].toBool());
        // Connecting also persists autoConnect, so the pre-connect revision is obsolete.
        exercisePolling(peer,point,call("state")["revision"],call);
    }

private:
    static void checkBrowserScripts(QUrl url)
    {
        // The login page and its scripts must load before the browser has a session.
        QNetworkAccessManager browser;
        browser.setProxy(QNetworkProxy::NoProxy);
        auto get=[&](const QString &path){
            url.setPath(path);
            QNetworkRequest request{url};
            request.setTransferTimeout(3000);
            request.setAttribute(QNetworkRequest::RedirectPolicyAttribute,QNetworkRequest::ManualRedirectPolicy);
            auto *reply=browser.get(request);
            QSignalSpy finished(reply,&QNetworkReply::finished);
            if(!reply->isFinished())finished.wait(4000);
            return reply;
        };
        auto *page=get("/");
        QCOMPARE(page->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt(),200);
        QVERIFY(page->rawHeader("Content-Type").startsWith("text/html"));
        const auto html=QString::fromUtf8(page->readAll());
        const QRegularExpression script("<script\\b[^>]*\\ssrc\\s*=\\s*[\"']([^\"']+)[\"']",
                                        QRegularExpression::CaseInsensitiveOption);
        auto missing=QString::fromUtf8(WORKBENCH_TEST_SCRIPTS).split(',');
        auto matches=script.globalMatch(html);
        while(matches.hasNext()){
            const auto name=matches.next().captured(1);
            QVERIFY2(missing.removeOne(name),qPrintable("Unexpected or duplicate script: "+name));
            auto *reply=get("/"+name);
            QVERIFY2(reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt()==200,qPrintable(name));
            QVERIFY2(reply->rawHeader("Content-Type").startsWith("text/javascript"),qPrintable(name));
            QVERIFY2(!reply->readAll().trimmed().isEmpty(),qPrintable(name));
        }
        QVERIFY2(missing.isEmpty(),qPrintable("Missing script tags: "+missing.join(", ")));
        // index.html exists in the resources but is only served through the root path.
        QCOMPARE(get("/index.html")->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt(),401);
    }

    // Count completed requests at the wire while a client consumes incremental snapshots.
    // Only correctness is gated; host scheduling and machine speed vary across CI workers.
    template<typename Call>
    static void exercisePolling(QTcpSocket *peer,QJsonObject point,const QJsonValue &revision,Call &call)
    {
        constexpr int count=256;
        QJsonArray plan;
        point["period"]=200;
        for(int i=0;i<count;++i){
            point["key"]=QString::number(i);
            point["address"]=QString::number(40001+i);
            point["name"]=QStringLiteral("计数 %1").arg(i);
            plan.append(point);
        }

        std::array<int,count> visits{};
        int answered=0,observations=0;
        peer->setSocketOption(QAbstractSocket::LowDelayOption,1);
        const auto responder=connect(peer,&QTcpSocket::readyRead,peer,[&]{
            while(peer->bytesAvailable()>=12){
                const auto request=peer->read(12);
                const int address=qFromBigEndian<quint16>(request.data()+8);
                QVERIFY(address<count);
                QCOMPARE(request.mid(6,2).toHex(),"0103");
                const int words=qFromBigEndian<quint16>(request.data()+10);
                QCOMPARE(words,qMin(120,count-address));
                QVERIFY(address==0 || address==120 || address==240);
                auto reply=request.left(4);
                reply.append(char(0)).append(char(3+2*words)).append(char(1)).append(char(3)).append(char(2*words));
                for(int i=address;i<address+words;++i)
                    reply.append(char(++visits[i])).append(char(i));
                observations+=words;
                peer->write(reply);
                ++answered;
            }
        });
        const auto stopResponder=qScopeGuard([&]{disconnect(responder);});
        const auto applied=call("action",{{"kind","configure"},{"section","variables"},
                                          {"revision",revision},{"records",plan}});
        QVERIFY2(applied["ok"].toBool(),qPrintable(applied["error"].toString()));
        QEventLoop loop;
        auto runFor=[&](int ms){
            QTimer::singleShot(ms,&loop,&QEventLoop::quit);
            loop.exec();
        };
        runFor(1000);
        const auto first=call("state");
        QCOMPARE(first["readings"].toArray().size(),count);
        const int start=answered,baseline=observations;
        QElapsedTimer elapsed;
        elapsed.start();
        QJsonArray readings;
        for(int i=0;i<8;++i){
            runFor(500);
            const auto update=call("state",{},true);
            if(!update.contains("readings"))continue;
            QVERIFY(update["partial"].toBool() && !update.contains("config"));
            readings=update["readings"].toArray();
        }
        qInfo("Loopback Modbus TCP: %d points, 200 ms, %d responses, %lld ms, %.1f points/s",
              count,answered-start,elapsed.elapsed(),(observations-baseline)*1000.0/elapsed.elapsed());
        QVERIFY(observations-baseline>(answered-start)*60);
        const auto metrics=call("state")["diagnostics"].toObject()["local"].toObject();
        QVERIFY(metrics["frames"].toInt()>0);
        QVERIFY(metrics["p95"].toDouble()>=metrics["p50"].toDouble());
        QCOMPARE(readings.size(),count);
        for(int i=0;i<count;++i){
            const auto sample=readings.at(i).toObject();
            QVERIFY(visits[i]>=2);
            QCOMPARE(sample["key"].toString(),QString::number(i));
            QVERIFY(!sample["value"].toString().isEmpty() && !sample["error"].toBool());
            QCOMPARE(sample["value"].toString().toInt() & 255,i);
        }
    }
};

QTEST_GUILESS_MAIN(RemoteTests)
#include "remote_tests.moc"
