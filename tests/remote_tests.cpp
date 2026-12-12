#include <QtTest>
#include <QLockFile>
#include <QNetworkAccessManager>
#include <QNetworkProxy>
#include <QNetworkReply>
#include <QProcess>
#include <QScopeGuard>
#include <QTcpServer>
#include <QTcpSocket>
#include <QtEndian>
#include <array>

class RemoteTests : public QObject
{
    Q_OBJECT
private slots:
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
        const auto initial=call("state");
        QCOMPARE(status,200);
        QVERIFY(initial["config"].toObject()["devices"].toArray().isEmpty());
        const auto profiles=initial["protocolOptions"].toObject();
        QCOMPARE(profiles["siemens-s7-1200"].toObject()["slot"].toInt(-1),1);
        QCOMPARE(profiles["siemens-s7-200smart"].toObject()["slot"].toInt(-1),0);
        QCOMPARE(profiles["panasonic-mewtocol"].toObject()["order"].toString(),"CDAB");
        QCOMPARE(profiles["modbus-tcp"].toObject()["port"].toInt(),502);
        QCOMPARE(profiles["raw-tcp"].toObject()["port"].toInt(),-1);
        QVERIFY(!cursor.isEmpty() && !etag.isEmpty());
        call("state",{},true);
        QCOMPARE(status,304);
        const QJsonArray routes{
            QJsonObject{{"RouteId","s7"},{"ProtocolId","siemens-s7-1200"},{"Address","127.0.0.1"}},
            QJsonObject{{"RouteId","mew"},{"ProtocolId","panasonic-mewtocol"},{"Address","127.0.0.1"}},
            QJsonObject{{"RouteId","ascii"},{"ProtocolId","modbus-ascii"},{"TransportKind","Serial"},{"SerialPort","COM5"}}};
        const auto imported=call("action",{{"kind","parseConfigPack"},{"section","devices"},
            {"revision",initial["revision"]},{"text",QString::fromUtf8(QJsonDocument(routes).toJson())}});
        const auto parsed=imported["records"].toArray();
        QCOMPARE(parsed.size(),3);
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
        int answered=0;
        peer->setSocketOption(QAbstractSocket::LowDelayOption,1);
        const auto responder=connect(peer,&QTcpSocket::readyRead,peer,[&]{
            while(peer->bytesAvailable()>=12){
                const auto request=peer->read(12);
                const int address=qFromBigEndian<quint16>(request.data()+8);
                QVERIFY(address<count);
                QCOMPARE(request.mid(6,2).toHex(),"0103");
                QCOMPARE(request.mid(10,2).toHex(),"0001");
                // The counter cycles in the high byte. The low byte identifies the register.
                auto reply=request.left(4)+QByteArray::fromHex("0005010302");
                reply.append(char(++visits[address])).append(char(address));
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
        const int start=answered;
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
              count,answered-start,elapsed.elapsed(),(answered-start)*1000.0/elapsed.elapsed());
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
