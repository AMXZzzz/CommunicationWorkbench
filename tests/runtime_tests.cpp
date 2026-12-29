#include "modbuscodec.h"
#include "plcprotocol.h"
#include "workbenchruntime.h"
#include "fieldservice.h"
#include "fieldscheduler.h"
#include "pulseguard.h"
#include <QTemporaryDir>
#include <QSignalSpy>
#include <QProcess>
#include <QScopeGuard>
#include <QElapsedTimer>
#include <QNetworkProxyFactory>
#include <QSerialPort>
#include <QTcpServer>
#include <QTcpSocket>
#include <QtTest>
#include <cstring>

// Keep the runtime's serial arbitration, timers and codecs, replacing only the OS port.
class MemorySerialPort final : public QSerialPort {
public:
    using QSerialPort::QSerialPort;
    bool open(OpenMode mode) override { return QIODevice::open(mode); }
    void close() override { QIODevice::close(); }
    qint64 bytesAvailable() const override { return inbound.size()+QIODevice::bytesAvailable(); }
    void deliver(const QByteArray &bytes) { inbound+=bytes; emit readyRead(); }
    QList<QByteArray> sent;
protected:
    qint64 readData(char *data,qint64 maxSize) override {
        const auto n=qMin<qint64>(maxSize,inbound.size());
        std::memcpy(data,inbound.constData(),size_t(n));
        inbound.remove(0,n);
        return n;
    }
    qint64 writeData(const char *data,qint64 size) override {
        sent.append(QByteArray(data,size));
        return size;
    }
private:
    QByteArray inbound;
};

class RuntimeTests : public QObject
{
    Q_OBJECT
private slots:
    void uncertainPulseSurvivesRenameAndRestart()
    {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const auto path=dir.filePath("pulse.json");
        const QVariantMap device{{"protocol","modbus-tcp"},{"endpoint","127.0.0.1:1502"},{"station",1}};
        QVariantMap bit{{"kind","Bool"},{"address","400031.3"},{"byteLength",1}};
        {
            PulseGuard guard;
            guard.open(path);
            guard.route("old",device);
            guard.uncertain("old",bit);
            QVERIFY(!guard.status("old").isEmpty());
        }
        PulseGuard guard;
        guard.open(path);
        guard.route("new",device);
        auto neighbor=bit;
        neighbor["address"]="400031.2";
        QVERIFY(guard.blocked("new",neighbor).isEmpty());
        QVERIFY(!guard.blocked("new",{{"kind","UInt16"},{"address","holding:30"}}).isEmpty());
        guard.observe("new",neighbor,"OFF");
        guard.observe("new",bit,"ON");
        QVERIFY(!guard.blocked("new",bit).isEmpty());
        bit["address"]="holding:30.3";
        QVERIFY(!guard.blocked("new",bit).isEmpty());
        guard.observe("new",bit,"OFF");
        QVERIFY(guard.blocked("new",bit).isEmpty());
        PulseGuard recovered;
        recovered.open(path);
        QVERIFY(!recovered.active());
    }

    void transientBlockFailureRecoversAndReportsIntervals()
    {
        FieldScheduler scheduler;
        scheduler.configureRoute("D","modbus-tcp","ABCD");
        QSignalSpy reads(&scheduler,&FieldScheduler::readRequested);
        auto row=[](QString a) {
            return QVariantMap{{"deviceId","D"},{"address",a},{"key",a},{"kind","UInt16"},{"period",120},{"poll",true}};
        };
        scheduler.replacePolling({row("400031"),row("400032")},1);
        scheduler.linkState("D","online");
        QTRY_COMPARE(reads.size(),1);
        scheduler.complete("D",reads.last()[1].toString(),"read",{},"通讯超时");
        QVariantMap links{{"D",QVariantMap()}},stats;
        scheduler.diagnostics(links,stats);
        QVERIFY(links["D"].toMap().contains("degraded"));
        for (int i=0;i<2;++i) {
            QTRY_COMPARE(reads.size(),i+2);
            QCOMPARE(reads.last()[2].toMap()["kind"].toString(),"UInt16");
            scheduler.complete("D",reads.last()[1].toString(),"read","1",{});
        }
        QTRY_COMPARE(reads.size(),4);
        QCOMPARE(reads.last()[2].toMap()["byteLength"].toInt(),4);
        scheduler.complete("D",reads.last()[1].toString(),"read","00010002",{});
        links["D"]=QVariantMap();
        scheduler.diagnostics(links,stats);
        QVERIFY(!links["D"].toMap().contains("degraded"));
        QCOMPARE(links["D"].toMap()["mergeRate"].toDouble(),20.);
        QCOMPARE(stats["400032"].toMap()["count"].toInt(),1);
    }

    void continuousReadPlan()
    {
        auto row=[](QString a,QString kind="UInt16",int period=200) {
            return QVariantMap{{"deviceId","D"},{"address",a},{"key",a},{"kind",kind},{"period",period},{"poll",true}};
        };
        const QVariantList separated{row("400001"),row("400003"),row("400006")};
        QCOMPARE(Polling::plan(separated,"modbus-tcp","ABCD").size(),3);
        QCOMPARE(Polling::plan(separated,"modbus-tcp","ABCD",1).size(),2);
        const auto merged=Polling::plan(separated,"modbus-tcp","ABCD",2);
        QCOMPARE(merged.size(),1);
        QCOMPARE(merged.first().parts.last().decode(QByteArray::fromHex("000100020003000400050006")),"6");
        QCOMPARE(Polling::plan({row("400001"),row("400003","UInt16",500),row("300002")},"modbus-rtu","ABCD",2).size(),3);
        auto target=row("432481","Int32");
        target["decimals"]=1;
        const auto blocks=Polling::plan({row("400031.4","Bool"),row("400031"),target,row("432483","Int32"),
            row("432485","Int32"),row("432487","UInt16",2400),row("300031"),row("400035")},"modbus-tcp","CDAB");
        QCOMPARE(blocks.size(),5);
        for (const auto &block:blocks) {
            if (block.parts.size()==2) {
                QCOMPARE(block.row["address"].toString(),"holding:30");
                QCOMPARE(block.parts[0].decode(QByteArray::fromHex("0011")),"ON");
                QCOMPARE(block.parts[1].decode(QByteArray::fromHex("0011")),"17");
            }
            if (block.parts.size()==3) {
                QCOMPARE(block.row["byteLength"].toInt(),12);
                QCOMPARE(block.parts[0].decode(QByteArray::fromHex("064000000000000000000000")),"160.0");
            }
        }
        QVariantList points;
        for(int i=0;i<150;++i) points.append(row(QString::number(400001+i)));
        const auto ranges=Polling::plan(points,"modbus-rtu","ABCD");
        QCOMPARE(ranges.size(),2);
        QCOMPARE(ranges.first().parts.size(),120);
        QCOMPARE(Polling::plan({row("DT10"),row("DT11"),row("LD12")},"panasonic-mewtocol","ABCD").size(),2);
        const auto s7=Polling::plan({row("DB3.DBW0"),row("DB3.DBX1.7","Bool"),row("DB4.DBW2")},"siemens-s7-1200","ABCD");
        QCOMPARE(s7.size(),2);
        QCOMPARE(s7[0].parts.at(1).decode(QByteArray::fromHex("0080")),"ON");

        FieldScheduler scheduler;
        scheduler.configureRoute("D","modbus-tcp","ABCD");
        QSignalSpy reads(&scheduler,&FieldScheduler::readRequested);
        QSignalSpy samples(&scheduler,&FieldScheduler::pollResult);
        auto paused=row("400033");
        paused["poll"]=false;
        scheduler.replacePolling({row("400031"),row("400032"),paused},1);
        scheduler.linkState("D","online");
        QTRY_COMPARE(reads.size(),1);
        QCOMPARE(reads[0][2].toMap()["byteLength"].toInt(),4);
        scheduler.complete("D",reads[0][1].toString(),"read","00 01 00 02",{});
        QCOMPARE(samples.size(),2);
        QCOMPARE(samples[1][3].toString(),"2");
        QCOMPARE(samples[0][5],samples[1][5]);
        QTRY_COMPARE(reads.size(),2);
        scheduler.complete("D",reads[1][1].toString(),"read",{},"unsupported");
        QTRY_COMPARE(reads.size(),3);
        QCOMPARE(reads[2][2].toMap()["address"].toString(),"400031");
        scheduler.complete("D",reads[2][1].toString(),"read","1",{});
        QTRY_COMPARE(reads.size(),4);
        QCOMPARE(reads[3][2].toMap()["address"].toString(),"400032");
        scheduler.replacePolling({row("400034")},1);
        scheduler.complete("D",reads[3][1].toString(),"read","old",{});
        QCOMPARE(samples.size(),3);
        QTRY_COMPARE(reads.size(),5);
        QCOMPARE(reads.last()[2].toMap()["address"].toString(),"400034");
    }

    void trafficQuantiles()
    {
        TrafficWindow stats;
        for(int i=1;i<=100;++i) stats.record(i*1000,false,false,3);
        stats.record(2000000,true,true,0);
        auto data=stats.snapshot();
        QCOMPARE(data["p50"].toDouble(),50.);
        QCOMPARE(data["p95"].toDouble(),95.);
        QCOMPARE(data["frames"].toInt(),101);
        QCOMPARE(data["timeouts"].toInt(),1);
        QCOMPARE(data["rps"].toDouble(),300.);
    }

    void largePollingPlanAndGenerationFence()
    {
        FieldScheduler scheduler;
        QVariantList plan;
        for (int i=0; i<4000; ++i) {
            plan.append(QVariantMap{{"deviceId","D"},{"address",QString::number(40001+i)},
                {"key",QString::number(i)},{"poll",true},{"period",60000}});
        }
        QSignalSpy reads(&scheduler,&FieldScheduler::readRequested);
        QSignalSpy samples(&scheduler,&FieldScheduler::pollResult);
        scheduler.replacePolling(plan,1);
        scheduler.linkState("D","online");
        QTRY_COMPARE(reads.size(),1);
        // In-flight replies from an obsolete project may never populate the new table.
        scheduler.replacePolling(plan,2);
        scheduler.complete("D",reads.first()[1].toString(),"read","stale",{});
        QCOMPARE(samples.size(),0);
        QTRY_COMPARE(reads.size(),2);
        QElapsedTimer elapsed;
        elapsed.start();
        for (int i=0; i<4000; ++i) {
            while (reads.size()<i+2 && elapsed.elapsed()<10000)
                QCoreApplication::processEvents();
            QCOMPARE(reads.size(),i+2);
            QCOMPARE(reads.last()[2].toMap().value("key").toInt(),i);
            scheduler.complete("D",reads.last()[1].toString(),"read","7",{});
        }
        QCOMPARE(samples.size(),4000);
        QCOMPARE(samples.last()[2].toInt(),2);
        QTest::qWait(10);
        QCOMPARE(reads.size(),4001);
    }

    void hexPulsePreflightAndReset()
    {
        FieldService service;
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost));
        QSignalSpy results(&service,&FieldService::variableResult);
        QSignalSpy status(&service,&FieldService::deviceStateChanged);
        service.connectDevice("d",{{"protocol","modbus-tcp"},{"endpoint",QString("127.0.0.1:%1").arg(server.serverPort())},{"station",1}});
        QTRY_VERIFY(server.hasPendingConnections());
        const auto peer=server.nextPendingConnection();
        QTRY_VERIFY(!status.isEmpty() && status.last()[1].toString()=="online");
        QVariantMap row{{"kind","Hex"},{"address","400032"},{"access","RW"},{"byteLength",2}};
        service.pulseVariable("d","bad",row,"1",40);
        QTRY_COMPARE(results.size(),1);
        QVERIFY(!results.last()[4].toString().isEmpty());
        row["_desktopCommand"]=true;
        QSignalSpy notices(&service,&FieldService::pulseNotice);
        service.pulseVariable("d","valid",row,"0001",200);
        for(const auto &pdu:{"06001f0001","06001f0000"}){
            QTRY_VERIFY(peer->bytesAvailable()>=12);
            const auto request=peer->read(12);
            QCOMPARE(request.mid(7),QByteArray::fromHex(pdu));
            peer->write(request);
            if (notices.isEmpty()) {
                QTRY_VERIFY(!notices.isEmpty());
                service.revokeDesktopWrites(); // Logout must not cancel the already acknowledged reset.
            }
        }
        QTRY_COMPARE(results.size(),2);
        QVERIFY(results.last()[4].toString().isEmpty());
        row["kind"]="String";
        service.pulseVariable("d","text",row,"x",40);
        QTRY_COMPARE(results.size(),3);
        QVERIFY(!results.last()[4].toString().isEmpty());
        QCOMPARE(peer->bytesAvailable(),0);
    }

    void pulseReconnectOnlyResets()
    {
        FieldScheduler engine;
        QSignalSpy writes(&engine,&FieldScheduler::writeRequested);
        QSignalSpy results(&engine,&FieldScheduler::variableResult);
        engine.linkState("x","online");
        engine.pulse("x","ticket",{{"kind","Hex"},{"byteLength",4}},"AABBCCDD",100);
        QCOMPARE(writes.size(),1);
        engine.complete("x",writes[0][1].toString(),"write","",{});
        engine.linkState("x","reconnecting");
        QTest::qWait(120);
        QCOMPARE(writes.size(),1);
        engine.linkState("x","online");
        QTRY_COMPARE(writes.size(),2);
        QCOMPARE(writes.last().last().toString(),"00000000");
        engine.complete("x",writes[1][1].toString(),"write","","未应答");
        QTRY_COMPARE(writes.size(),3);
        QCOMPARE(writes.last().last().toString(),"00000000");
        engine.complete("x",writes[2][1].toString(),"write","",{});
        QCOMPARE(results.size(),1);
    }

    void fieldThreadPollAndResetWhileClientThreadIsBusy()
    {
        FieldService service;
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost));
        QSignalSpy states(&service,&FieldService::deviceStateChanged);
        QSignalSpy samples(&service,&FieldService::pollResult);
        QSignalSpy results(&service,&FieldService::variableResult);
        QSignalSpy notices(&service,&FieldService::pulseNotice);
        const QVariantMap row{{"deviceId","d"},{"key","v"},{"address","A"},{"kind","UInt16"},{"access","RW"},{"poll",true},{"period",60000}};
        service.replacePolling({row},17);
        service.connectDevice("d",{{"protocol","test-echo-codec"},{"endpoint",QString("127.0.0.1:%1").arg(server.serverPort())}});
        QTRY_VERIFY(server.hasPendingConnections());
        auto peer=server.nextPendingConnection();
        QTRY_VERIFY(!states.isEmpty() && states.last()[1].toString()=="online");
        QTRY_VERIFY(peer->canReadLine());
        QCOMPARE(peer->readLine(),QByteArray("1 R A \n"));
        peer->write("1 25\n");
        QTRY_COMPARE(samples.size(),1);
        QCOMPARE(samples.first()[3].toString(),"25");
        service.pulseVariable("d","client-ticket",row,"1",80);
        QTRY_VERIFY(peer->canReadLine());
        QCOMPARE(peer->readLine(),QByteArray("2 W A 1\n"));
        peer->write("2 1\n");
        peer->flush();
        // No event processing in the UI/client thread until the reset arrives.
        QVERIFY(peer->waitForReadyRead(1500));
        QCOMPARE(peer->readLine(),QByteArray("3 W A 0\n"));
        QCOMPARE(results.size(),0);
        peer->write("3 0\n");
        QTRY_COMPARE(results.size(),1);
        QCOMPARE(results.first()[1].toString(),"client-ticket");
        QVERIFY(results.first()[4].toString().isEmpty());
        QCOMPARE(notices.size(),1);
        service.disconnectDevice("d");
        QTRY_COMPARE(states.last()[1].toString(),"offline");
    }

    void externalCodecRoundTrip()
    {
        WorkbenchRuntime runtime;
        QVERIFY(runtime.supportedProtocols().contains("test-echo-codec"));
        QCOMPARE(runtime.protocolTransports("test-echo-codec"),QStringList{"tcp"});
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost));
        QSignalSpy state(&runtime,&WorkbenchRuntime::deviceStateChanged);
        QSignalSpy results(&runtime,&WorkbenchRuntime::variableResult);
        runtime.connectDevice("ext",{{"protocol","test-echo-codec"},{"endpoint",QString("127.0.0.1:%1").arg(server.serverPort())}});
        QTRY_VERIFY(server.hasPendingConnections());
        auto peer=server.nextPendingConnection();
        QTRY_COMPARE(state.last()[1].toString(),"online");
        QVariantMap row{{"address","A"},{"access","RW"}};
        runtime.readVariable("ext","tag",row);
        QTRY_VERIFY(peer->canReadLine());
        QCOMPARE(peer->readLine(),QByteArray("1 R A \n"));
        peer->write("99 unrelated\n1 par");
        QTest::qWait(25);
        QCOMPARE(results.size(),0);
        peer->write("tial\n");
        QTRY_COMPARE(results.size(),1);
        QCOMPARE(results.last()[3].toString(),"partial");
        runtime.writeVariable("ext","tag",row,"55");
        QTRY_VERIFY(peer->canReadLine());
        QCOMPARE(peer->readLine(),QByteArray("2 W A 55\n"));
        peer->write("2 55\n");
        QTRY_COMPARE(results.size(),2);
        QCOMPARE(results.last()[4].toString(),QString());
    }
    void vendorFrames()
    {
        Plc::Request mew;
        QVERIFY(Plc::prepareMew({{"kind","Bool"},{"address","X12"}},1,"CDAB",true,"ON",mew).size());
        QCOMPARE(Plc::prepareMew({{"kind","Bool"},{"address","R10A"}},23,"CDAB",true,"ON",mew),QString());
        QVERIFY(mew.wire.startsWith("%23#WCSR010A1"));
        QString value;
        QVERIFY(!Plc::decodeMew(mew,"%23$WC00",value).isEmpty());
        Plc::Request s7;
        QCOMPARE(Plc::prepareS7({{"kind","Bool"},{"address","DB3.DBX2.6"}},"ABCD",true,"ON",240,s7),QString());
        const auto frame=Plc::s7Wire(s7,32);
        QCOMPARE(frame.mid(17).toHex(),"0501120a100100010003840000160003000101");
        QCOMPARE(Plc::s7Connect(2,3).right(2).toHex(),"0343");
        QCOMPARE(Plc::s7Connect(0,0,true).right(2).toHex(),"0200");
        for (const auto &pair : QList<QPair<QString,QString>>{
                 {"VB0","DB1.DBB0"},{"VW124","DB1.DBW124"},{"VD36","DB1.DBD36"},{"V7.3","DB1.DBX7.3"}}) {
            Plc::Request v,db;
            const QString kind=pair.first.contains('.')?"Bool":"UInt16";
            QCOMPARE(Plc::prepareS7({{"kind",kind},{"address",pair.first}},"ABCD",false,{},240,v),QString());
            QCOMPARE(Plc::prepareS7({{"kind",kind},{"address",pair.second}},"ABCD",false,{},240,db),QString());
            QCOMPARE(v.wire,db.wire);
        }
        Plc::Request counter,timer;
        QCOMPARE(Plc::prepareS7({{"kind","UInt16"},{"address","C42"}},"ABCD",false,{},240,counter),QString());
        QCOMPARE(counter.wire.mid(17).toHex(),"0401120a101c000100001c00002a");
        QCOMPARE(Plc::prepareS7({{"kind","UInt16"},{"address","T12"}},"ABCD",true,"25",240,timer),QString());
        QCOMPARE(timer.wire.mid(17).toHex(),"0501120a101d000100001d00000c000900020019");
        QCOMPARE(Plc::decodeS7(counter,QByteArray::fromHex("0300001b02f0803203000000010002000600000401ff0900020039"),1,value),QString());
        QCOMPARE(value,"57");
        QVERIFY(!Plc::s7Confirm(QByteArray::fromHex("0300000702f080")).isEmpty());
        QVERIFY(!Plc::prepareS7({{"kind","Bool"},{"address","I0.1"}},"ABCD",true,"ON",240,s7).isEmpty());
        Plc::Request wide;
        QCOMPARE(Plc::prepareS7({{"kind","UInt64"},{"address","DB1.DBB20"}},"ABCD",false,{},240,wide),QString());
        QCOMPARE(Plc::s7Wire(wide,1).mid(17).toHex(),"0401120a100200080001840000a0");
        auto response=QByteArray::fromHex("0300002102f0803203000000010002000c00000401ff0400401122334455667788");
        QCOMPARE(Plc::decodeS7(wide,response,1,value),QString());
        QCOMPARE(value,"1234605616436508552");
        QVERIFY(!Plc::decodeS7(wide,response.chopped(1),1,value).isEmpty());
    }
    void missingSerialPort()
    {
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        runtime.connectDevice("missing",{{"protocol","modbus-rtu"},{"endpoint","COM987654 · 19200 8N1"}});
        QTRY_VERIFY(states.size()>=2);
        // A USB adapter may come back, so a missing port is retried rather than given up.
        QCOMPARE(states.last()[1].toString(),"reconnecting");
        QVERIFY(states.last()[2].toString().contains("自动重连"));
        runtime.connectDevice("once",{{"protocol","modbus-rtu"},{"endpoint","COM987655 · 19200 8N1"},{"autoReconnect",false}});
        QTRY_COMPARE(states.last()[0].toString(),"once");
        QTRY_COMPARE(states.last()[1].toString(),"error");
        QVERIFY(!states.last()[2].toString().isEmpty());
        runtime.disconnectAll();
        QTRY_COMPARE(states.last()[1].toString(),"offline");
    }
    void reconnect()
    {
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost,0));
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        const QVariantMap device{{"protocol","modbus-tcp"},{"reconnectMs",150},
                                 {"endpoint","127.0.0.1:"+QString::number(server.serverPort())}};
        runtime.connectDevice("plc",device);
        QTRY_VERIFY(server.hasPendingConnections());
        auto *peer=server.nextPendingConnection();
        QTRY_COMPARE(states.last()[1].toString(),"online");
        peer->disconnectFromHost();
        QTRY_COMPARE(states.last()[1].toString(),"reconnecting");
        // The link comes back by itself once the peer accepts again.
        QTRY_VERIFY_WITH_TIMEOUT(server.hasPendingConnections(),3000);
        peer=server.nextPendingConnection();
        QTRY_COMPARE(states.last()[1].toString(),"online");
        // Refused connections back off and keep retrying.
        server.close();
        peer->disconnectFromHost();
        QTRY_COMPARE(states.last()[1].toString(),"reconnecting");
        QTRY_VERIFY_WITH_TIMEOUT(states.size()>=8,3000);
        // An operator disconnect ends the retries.
        runtime.disconnectDevice("plc");
        QTRY_COMPARE(states.last()[1].toString(),"offline");
        const auto settled=states.size();
        QTest::qWait(700);
        QCOMPARE(states.size(),settled);
        // Settings errors are not retried.
        runtime.connectDevice("bad",{{"protocol","modbus-tcp"},{"station",0},{"endpoint","127.0.0.1:1"},{"reconnectMs",100}});
        QTRY_COMPARE(states.last()[0].toString(),"bad");
        QTRY_COMPARE(states.last()[1].toString(),"error");
        const auto failed=states.size();
        QTest::qWait(400);
        QCOMPARE(states.size(),failed);
    }
    void delayedSerialReply_data()
    {
        QTest::addColumn<QString>("protocol");
        QTest::addColumn<QByteArray>("probeReply");
        for (const QString protocol:{"modbus-rtu","modbus-ascii"}) {
            QTest::newRow(qPrintable(protocol+"-report")) << protocol << QByteArray::fromHex("110201ff");
            QTest::newRow(qPrintable(protocol+"-unsupported")) << protocol << QByteArray::fromHex("9101");
            QTest::newRow(qPrintable(protocol+"-silent")) << protocol << QByteArray();
        }
    }
    void delayedSerialReply()
    {
        QFETCH(QString,protocol);
        QFETCH(QByteArray,probeReply);
        MemorySerialPort *wire=nullptr;
        WorkbenchRuntime runtime(nullptr,[&](const QString &name,QObject *parent){
            return wire=new MemorySerialPort(name,parent);
        });
        QSignalSpy results(&runtime,&WorkbenchRuntime::variableResult);
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        QVariantMap device{{"protocol",protocol},{"station",1},{"endpoint","COM234 · 19200 8N1"},{"timeoutMs",350},{"autoReconnect",false}};
        runtime.connectDevice("first",device);
        device["station"]=2;
        runtime.connectDevice("other",device);
        QTRY_VERIFY(wire && wire->isOpen());
        const QVariantMap row{{"kind","UInt16"},{"address","40001"}};
        auto next=row;
        next["address"]="40002";
        auto adu=[&](int station,QByteArray pdu){return Modbus::adu(protocol,0,station,pdu);};
        runtime.readVariable("first","expired",row);
        QTRY_COMPARE(wire->sent.size(),1);
        QTRY_COMPARE(results.size(),1);
        QCOMPARE(results[0][1].toString(),"expired");
        QVERIFY(!results[0][4].toString().isEmpty());
        runtime.readVariable("other","unaffected",row);
        QTRY_COMPARE(wire->sent.size(),2);
        QCOMPARE(wire->sent.last(),adu(2,QByteArray::fromHex("0300000001")));
        wire->deliver(adu(2,QByteArray::fromHex("03020033")));
        QTRY_COMPARE(results.size(),2);
        QCOMPARE(results[1][3].toString(),"51");
        if (probeReply.isEmpty()) runtime.writeVariable("first","next",next,"7");
        else runtime.readVariable("first","next",next);
        QTRY_COMPARE(wire->sent.size(),3);
        QCOMPARE(wire->sent.last(),adu(1,QByteArray(1,char(Modbus::ReportServerId))));
        const auto late=adu(1,QByteArray::fromHex("03021111"));
        wire->deliver(late.first(late.size()/2));
        wire->deliver(late.mid(late.size()/2)+adu(2,QByteArray::fromHex("9101")));
        QCOMPARE(results.size(),2);
        QCOMPARE(wire->sent.size(),3);
        if (probeReply.isEmpty()) {
            QTRY_COMPARE(results.size(),3);
            QCOMPARE(results.last()[1].toString(),"next");
            QVERIFY(results.last()[4].toString().contains("未发送"));
            QCOMPARE(wire->sent.size(),3);
            // A second attempt can be released by the first probe's late reply.
            runtime.readVariable("first","expires-again",row);
            QTRY_COMPARE(wire->sent.size(),4);
            QCOMPARE(wire->sent.last(),adu(1,QByteArray::fromHex("11")));
            wire->deliver(adu(1,QByteArray::fromHex("9101")));
            QTRY_COMPARE(wire->sent.size(),5);
            QCOMPARE(wire->sent.last(),adu(1,QByteArray::fromHex("0300000001")));
            QTRY_COMPARE(results.size(),4);
            QVERIFY(!results.last()[4].toString().isEmpty());
            QTRY_COMPARE(states.last()[1].toString(),"error");
            device["station"]=1;
            runtime.connectDevice("first",device);
            QTRY_COMPARE(states.last()[1].toString(),"online");
            runtime.readVariable("first","final",next);
            QTRY_COMPARE(wire->sent.size(),6);
            QCOMPARE(wire->sent.last(),adu(1,QByteArray::fromHex("0b")));
            // Neither the remaining probe reply nor the second expired read is a new boundary.
            wire->deliver(adu(1,QByteArray::fromHex("9101"))+late);
            QCOMPARE(wire->sent.size(),6);
            QCOMPARE(results.size(),4);
            wire->deliver(adu(1,QByteArray::fromHex("0b00000002")));
            QTRY_COMPARE(wire->sent.size(),7);
            QCOMPARE(wire->sent.last(),adu(1,QByteArray::fromHex("0300010001")));
            wire->deliver(adu(1,QByteArray::fromHex("03024444")));
            QTRY_COMPARE(results.size(),5);
            QCOMPARE(results.last()[1].toString(),"final");
            QCOMPARE(results.last()[3].toString(),"17476");
        } else {
            wire->deliver(adu(1,probeReply));
            QTRY_COMPARE(wire->sent.size(),4);
            QCOMPARE(wire->sent.last(),adu(1,QByteArray::fromHex("0300010001")));
            QCOMPARE(results.size(),2);
            wire->deliver(adu(1,QByteArray::fromHex("03022222")));
            QTRY_COMPARE(results.size(),3);
            QCOMPARE(results.last()[1].toString(),"next");
            QCOMPARE(results.last()[3].toString(),"8738");
            QCOMPARE(results.last()[4].toString(),QString());
        }
        runtime.disconnectAll();
    }
    void sharedRawExclusion_data()
    {
        QTest::addColumn<QString>("ownerProtocol");
        QTest::newRow("same-protocol") << QString("modbus-rtu");
        QTest::newRow("mixed-protocols") << QString("raw-serial");
    }
    void sharedRawExclusion()
    {
        QFETCH(QString,ownerProtocol);
        MemorySerialPort *wire=nullptr;
        WorkbenchRuntime runtime(nullptr,[&](const QString &name,QObject *p){return wire=new MemorySerialPort(name,p);});
        QSignalSpy sessions(&runtime,&WorkbenchRuntime::rawStateChanged);
        QSignalSpy frames(&runtime,&WorkbenchRuntime::rawFrame);
        QSignalSpy results(&runtime,&WorkbenchRuntime::variableResult);
        QVariantMap device{{"protocol",ownerProtocol},{"endpoint","COM234 · 19200 8N1"},{"station",1}};
        runtime.connectDevice("owner",device);
        device["protocol"]="modbus-rtu";
        device["station"]=2;
        runtime.connectDevice("peer",device);
        const QVariantMap point{{"kind","UInt16"},{"address","40001"}};
        const auto answer=Modbus::adu("modbus-rtu",0,2,QByteArray::fromHex("03021234"));
        runtime.readVariable("peer","in-flight",point);
        QTRY_VERIFY(wire && wire->sent.size()==1);
        runtime.startRaw("owner","capture",{{"rxEnd","0D"}});
        QTRY_VERIFY(runtime.rawOwnsTransport("peer"));
        QVERIFY(runtime.sharesTransport("owner","peer"));
        QVERIFY(!runtime.sharesTransport("peer","unknown"));
        QVERIFY(sessions.isEmpty());
        wire->deliver(answer);
        QTRY_COMPARE(sessions.size(),1);
        QVERIFY(sessions.first()[2].toBool());
        QCOMPARE(results.first()[3].toString(),"4660");
        runtime.readVariable("peer","paused",point);
        QTRY_COMPARE(results.size(),2);
        QVERIFY(results.last()[4].toString().contains("已暂停"));
        runtime.startRaw("peer","competing",{});
        QTRY_COMPARE(sessions.size(),2);
        QVERIFY(!sessions.last()[2].toBool());
        wire->deliver("one\rtwo\r");
        QTRY_COMPARE(frames.size(),2);
        QCOMPARE(frames.last()[0].toString(),"owner");
        QCOMPARE(frames.last()[2].toString(),"two");
        runtime.stopRaw("owner","capture");
        QTRY_VERIFY(!runtime.rawOwnsTransport("peer"));
        runtime.readVariable("peer","resumed",point);
        QTRY_COMPARE(wire->sent.size(),2);
        wire->deliver(answer);
        QTRY_COMPARE(results.size(),3);
        QCOMPARE(results.last()[1].toString(),"resumed");
        QCOMPARE(results.last()[4].toString(),QString());
        runtime.readVariable("peer","next",point);
        QTRY_COMPARE(wire->sent.size(),3);
        runtime.startRaw("owner","cancel",{});
        QTRY_VERIFY(runtime.rawOwnsTransport("peer"));
        runtime.stopRaw("owner","cancel");
        QTRY_VERIFY(!runtime.rawOwnsTransport("peer"));
        wire->deliver(answer);
        QTRY_COMPARE(results.size(),4);
        QCOMPARE(results.last()[3].toString(),"4660");
        runtime.startRaw("owner","tx",{});
        QTRY_COMPARE(sessions.last()[1].toString(),"tx");
        runtime.sendRaw("owner","tx","02 03 00 00 00 01 84 39",true);
        QTRY_COMPARE(wire->sent.size(),4);
        wire->bytesWritten(8);
        runtime.stopRaw("owner","tx");
        QTRY_VERIFY(!runtime.rawOwnsTransport("peer"));
        runtime.readVariable("peer","after-tx",point);
        QTRY_COMPARE(wire->sent.size(),5);
        QCOMPARE(wire->sent.last(),Modbus::adu("modbus-rtu",0,2,QByteArray::fromHex("11")));
        wire->deliver(answer+Modbus::adu("modbus-rtu",0,2,QByteArray::fromHex("9101")));
        QTRY_COMPARE(wire->sent.size(),6);
        QCOMPARE(results.size(),4);
        wire->deliver(Modbus::adu("modbus-rtu",0,2,QByteArray::fromHex("03020056")));
        QTRY_COMPARE(results.size(),5);
        QCOMPARE(results.last()[3].toString(),"86");
    }
    void duplicateRoutes()
    {
        WorkbenchRuntime runtime(nullptr,[](const QString &name,QObject *p){return new MemorySerialPort(name,p);});
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        QVariantMap serial{{"protocol","modbus-rtu"},{"endpoint","COM123 · 19200 8N1"},{"station",3}};
        runtime.connectDevice("first",serial);
        QTRY_VERIFY(states.size()>=2);
        QCOMPARE(states.last()[1].toString(),"online");
        serial["endpoint"]="com123 · 19200 8N1";
        runtime.connectDevice("second",serial);
        QTRY_VERIFY(states.size()>=4);
        QCOMPARE(states.last()[1].toString(),"error");
        QVERIFY(states.last()[2].toString().contains("first"));
        runtime.disconnectDevice("first");
        runtime.connectDevice("second",serial);
        QTRY_VERIFY(states.size()>=7);
        QCOMPARE(states.last()[1].toString(),"online");
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost,0));
        QVariantMap tcp{{"protocol","modbus-tcp"},{"endpoint",QString("127.0.0.1:%1").arg(server.serverPort())},{"station",1}};
        runtime.connectDevice("tcp-first",tcp);
        QTRY_VERIFY(server.hasPendingConnections());
        runtime.connectDevice("tcp-second",tcp);
        QTRY_COMPARE(states.last()[1].toString(),"error");
        QVERIFY(states.last()[2].toString().contains("tcp-first"));
    }
    void serialRouteSpacing()
    {
        MemorySerialPort *port=nullptr;
        WorkbenchRuntime runtime(nullptr,[&](const QString &name,QObject *p){return port=new MemorySerialPort(name,p);});
        QVariantMap device{{"protocol","modbus-rtu"},{"endpoint","COM233 · 115200 8N1"},{"station",1},{"minIoIntervalMs",5}};
        runtime.connectDevice("fast",device);
        device["station"]=2;
        device["minIoIntervalMs"]=180;
        runtime.connectDevice("slow",device);
        QSignalSpy reads(&runtime,&WorkbenchRuntime::variableResult);
        const QVariantMap reg{{"kind","UInt16"},{"address","40001"}};
        runtime.readVariable("fast","one",reg);
        runtime.readVariable("slow","two",reg);
        QTRY_VERIFY(port && port->sent.size()==1);
        const auto pdu=QByteArray::fromHex("03020001");
        QElapsedTimer elapsed;
        elapsed.start();
        port->deliver(Modbus::adu("modbus-rtu",0,1,pdu));
        QTRY_COMPARE(port->sent.size(),2);
        QVERIFY(elapsed.elapsed()>=180); // the next station needs the longer interval
        runtime.readVariable("fast","three",reg);
        elapsed.restart();
        port->deliver(Modbus::adu("modbus-rtu",0,2,pdu));
        QTRY_COMPARE(port->sent.size(),3);
        QVERIFY(elapsed.elapsed()>=180); // the previous station still needs its interval
        port->deliver(Modbus::adu("modbus-rtu",0,1,pdu));
        QTRY_COMPARE(reads.size(),3);
        QCOMPARE(reads.last()[3].toString(),"1");
    }
    void transparentGateway_data()
    {
        QTest::addColumn<QString>("protocol");
        QTest::newRow("rtu") << QStringLiteral("modbus-rtu");
        QTest::newRow("ascii") << QStringLiteral("modbus-ascii");
    }
    void transparentGateway()
    {
        QFETCH(QString,protocol);
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost,0));
        WorkbenchRuntime runtime;
        QSignalSpy results(&runtime,&WorkbenchRuntime::variableResult);
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        runtime.connectDevice("net",{{"protocol",protocol},{"transport","tcp"},{"timeoutMs",350},{"station",8},
            {"endpoint","127.0.0.1:"+QString::number(server.serverPort())}});
        QTRY_VERIFY(server.hasPendingConnections());
        QTRY_COMPARE(states.last()[1].toString(),"online");
        auto *peer=server.nextPendingConnection();
        auto frame=[&](const char *hex){return Modbus::adu(protocol,0,8,QByteArray::fromHex(hex));};
        auto expect=[&](const char *hex){
            const auto expected=frame(hex);
            QTRY_COMPARE(peer->bytesAvailable(),expected.size());
            QCOMPARE(peer->readAll(),expected);
        };
        const QVariantMap reg{{"kind","UInt16"},{"address","40001"}};
        runtime.readVariable("net","expired",reg);
        expect("0300000001");
        QTRY_COMPARE(results.size(),1);
        QVERIFY(!results.last()[4].toString().isEmpty());
        runtime.readVariable("net","next",reg);
        expect("11");
        peer->write(frame("03020001")+frame("9101"));
        expect("0300000001");
        const auto reply=frame("03020abc");
        peer->write(reply.first(3));peer->flush();
        QTest::qWait(15);
        QCOMPARE(results.size(),1);
        peer->write(reply.mid(3));
        QTRY_COMPARE(results.size(),2);
        QCOMPARE(results.last()[3].toString(),"2748");
        runtime.writeVariable("net","write",reg,"42");
        expect("060000002a");
        peer->write(frame("060000002a"));
        QTRY_COMPARE(results.size(),3);
        QCOMPARE(results.last()[4].toString(),QString());
        QCOMPARE(results.last()[3].toString(),"42");
    }
    void sharedSerialBus()
    {
        // Needs a virtual null-modem pair, e.g. com0com: WORKBENCH_SERIAL_PAIR=COM10,COM11
        const auto pair=qEnvironmentVariable("WORKBENCH_SERIAL_PAIR").split(',',Qt::SkipEmptyParts);
        if (pair.size()!=2) QSKIP("Set WORKBENCH_SERIAL_PAIR to a connected virtual serial port pair.");
        QSerialPort slave(pair[1]);
        slave.setBaudRate(19200);
        QVERIFY2(slave.open(QIODevice::ReadWrite),qPrintable(slave.errorString()));
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        QSignalSpy results(&runtime,&WorkbenchRuntime::variableResult);
        const QString endpoint=pair[0]+" · 19200 8N1";
        runtime.connectDevice("s1",{{"protocol","modbus-rtu"},{"station",1},{"endpoint",endpoint}});
        runtime.connectDevice("s2",{{"protocol","modbus-rtu"},{"station",2},{"endpoint",endpoint.toLower()}});
        runtime.connectDevice("odd",{{"protocol","modbus-rtu"},{"station",3},{"endpoint",pair[0]+" · 9600 8N1"}});
        QTRY_VERIFY(states.size()>=6);
        QHash<QString,QString> last;
        for (const auto &s : states) last[s[0].toString()]=s[1].toString();
        QCOMPARE(last["s1"],"online");QCOMPARE(last["s2"],"online");QCOMPARE(last["odd"],"error");
        const QVariantMap row{{"kind","UInt16"},{"address","40001"}};
        runtime.readVariable("s1","a",row);
        runtime.readVariable("s2","b",row);
        // Only one telegram may be on the wire at a time.
        QTRY_COMPARE(slave.bytesAvailable(),8);
        QTest::qWait(60);QCOMPARE(slave.bytesAvailable(),8);
        auto first=slave.readAll();
        QCOMPARE(quint8(first[0]),1);
        slave.write(Modbus::adu("modbus-rtu",0,1,QByteArray::fromHex("03020011")));
        QTRY_COMPARE(slave.bytesAvailable(),8);
        auto second=slave.readAll();
        QCOMPARE(quint8(second[0]),2);
        slave.write(Modbus::adu("modbus-rtu",0,2,QByteArray::fromHex("03020022")));
        QTRY_COMPARE(results.size(),2);
        QCOMPARE(results[0][3].toString(),"17");QCOMPARE(results[1][3].toString(),"34");
        // One slave going away leaves the other on the bus.
        runtime.disconnectDevice("s1");
        runtime.readVariable("s2","c",row);
        QTRY_COMPARE(slave.bytesAvailable(),8);
        slave.readAll();
        slave.write(Modbus::adu("modbus-rtu",0,2,QByteArray::fromHex("03020033")));
        QTRY_COMPARE(results.size(),3);QCOMPARE(results[2][3].toString(),"51");
        runtime.disconnectAll();
    }
    void serialFraming()
    {
        const auto pdu=QByteArray::fromHex("03021234");
        for (const QString protocol:{"modbus-rtu","modbus-ascii"}) {
            const auto response=Modbus::adu(protocol,0,7,pdu);
            auto damaged=response;
            damaged[damaged.size()/2]^=1;
            QByteArray buffer=Modbus::adu(protocol,0,8,pdu)+damaged+response.left(response.size()/2);
            QVERIFY(Modbus::takeSerialResponse(protocol,7,3,buffer).isEmpty());
            buffer+=response.mid(response.size()/2);
            QCOMPARE(Modbus::takeSerialResponse(protocol,7,3,buffer),pdu);
            QVERIFY(buffer.isEmpty());
        }
    }
    void originalSimulators()
    {
        const int mewPort=qEnvironmentVariableIntValue("WORKBENCH_MEW_TEST_PORT");
        const int s7Port=qEnvironmentVariableIntValue("WORKBENCH_S7_TEST_PORT");
        if (!mewPort || !s7Port) QSKIP("Set both loopback simulator ports to run cross-implementation checks.");
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        QSignalSpy results(&runtime,&WorkbenchRuntime::variableResult);
        auto check=[&](QString id,QString protocol,int port,QString order,
                       QList<QStringList> variables) {
            runtime.connectDevice(id,{{"protocol",protocol},{"endpoint","127.0.0.1:"+QString::number(port)},
                                     {"order",order},{"station",1}});
            QTRY_VERIFY_WITH_TIMEOUT(states.size()>=2,5000);
            QCOMPARE(states.last()[1].toString(),"online");
            int sequence=0;
            for (const auto &v:variables) {
                QVariantMap row{{"kind",v[0]},{"address",v[1]},{"byteLength",protocol=="siemens-s7-1200" ? 4 : 8}};
                auto key=QString::number(++sequence);
                runtime.writeVariable(id,key,row,v[2]);
                QTRY_COMPARE_WITH_TIMEOUT(results.size(),1,4000);
                auto ack=results.takeFirst();
                QCOMPARE(ack[4].toString(),QString());
                runtime.readVariable(id,key,row);
                QTRY_COMPARE_WITH_TIMEOUT(results.size(),1,4000);
                auto read=results.takeFirst();
                QCOMPARE(read[4].toString(),QString());
                QCOMPARE(read[3].toString(),v[2]);
            }
            runtime.disconnectDevice(id);
            QTRY_COMPARE(states.last()[1].toString(),"offline");
            states.clear();
        };
        check("mew","panasonic-mewtocol",mewPort,"CDAB",{{"Int32","DT30","-87654321"},{"Bool","R10A","ON"},
              {"UInt16","WR15","4477"},{"String","DT60","abc"},{"StringFp","DT80","中AB"}});
        check("s7","siemens-s7-1200",s7Port,"ABCD",{{"Float","DB1.DBD12","3.5"},{"Bool","DB1.DBX16.3","ON"},
              {"Int16","MW6","-1234"},{"Bool","Q2.4","ON"},{"String","DB2.DBB60","abc"}});
        check("smart","siemens-s7-200smart",s7Port,"ABCD",{{"UInt16","VW60","62500"},{"Bool","V69.5","ON"},
              {"Int32","VD72","-87654321"}});
    }
    void legacyFpStrings()
    {
        const QVariantMap row{{"kind","StringFp"},{"byteLength",5},{"address","40001"}};
        const auto canonical=QByteArray::fromHex("00050005424144430045");
        for (const auto &order : QStringList{"ABCD","BADC","CDAB","DCBA"}) {
            Modbus::Request read,write;
            QCOMPARE(Modbus::prepare(row,order,true,"ABCDE",write),QString());
            QCOMPARE(write.pdu.mid(6),canonical);
            QCOMPARE(Modbus::prepare(row,order,false,{},read),QString());
            QCOMPARE(read.pdu.toHex(),"0300000005");
            QString value;
            QCOMPARE(Modbus::decode(read,QByteArray::fromHex("030a")+canonical,value),QString());
            QCOMPARE(value,"ABCDE");
        }
        Values::Format format;
        Values::configure(format,row);
        QByteArray bytes;
        QCOMPARE(Values::encode(format,"中A",bytes),QString());
        QCOMPARE(bytes.toHex(),"00050004b8e441ad0000");
        QCOMPARE(Values::format(format,bytes),"中A");
        QVERIFY(!Values::encode(format,"中文",bytes).isEmpty());
        QCOMPARE(Values::encode(format,"",bytes),QString());
        QCOMPARE(bytes.toHex(),"00050000000000000000");
        QCOMPARE(Values::format(format,QByteArray::fromHex("000100034142")),"00 01 00 03 41 42");
        Values::configure(format,{{"kind","StringFp"}});
        QCOMPARE(format.bytes,36);
        auto plcRow=row;
        plcRow["address"]="DT80";
        Plc::Request write,read;
        QCOMPARE(Plc::prepareMew(plcRow,1,"CDAB",true,"ABCDE",write),QString());
        QVERIFY(write.wire.startsWith("%01#WDD000800008405000500414243444500"));
        QCOMPARE(Plc::prepareMew(plcRow,1,"CDAB",false,{},read),QString());
        QString text;
        QCOMPARE(Plc::decodeMew(read,"%01$RD05000500414243444500**",text),QString());
        QCOMPARE(text,"ABCDE");
        plcRow["address"]="DB1.DBB0";
        Plc::Request s7;
        QCOMPARE(Plc::prepareS7(plcRow,"DCBA",true,"ABCDE",240,s7),QString());
        QCOMPARE(s7.wire.right(10),canonical);
    }
    void addressHints()
    {
        QCOMPARE(Modbus::describeAddress("005010").value("text").toString(),"线圈，区内偏移 5009。");
        QVERIFY(Modbus::describeAddress("30001").value("warning").toBool());
        QVERIFY(Modbus::describeAddress("2:40001").value("warning").toBool());
        QCOMPARE(Modbus::describeAddress("holding: 17").value("text").toString(),"保持寄存器，区内偏移 17。");
    }
    void guardedRegisterBitWrites()
    {
        Modbus::Request request;
        QVariantMap bit{{"kind","Bool"},{"address","400031.3"},{"access","RW"}};
        QString value;
        bool more=false;
        auto reply=[&](const char *hex){return Modbus::advance(request,QByteArray::fromHex(hex),value,more);};
        QCOMPARE(Modbus::prepare(bit,"CDAB",true,"1",request,true),QString());
        QCOMPARE(request.pdu.toHex(),"03001e0001");
        QCOMPARE(reply("03028011"),QString());
        QVERIFY(more);
        QCOMPARE(request.pdu.toHex(),"03001e0001");
        QVERIFY(reply("03028010").contains("冲突"));
        QVERIFY(!more);
        for(const auto malformed:{"8301","030100","0304aabbccdd","06001e0011"}){
            QCOMPARE(Modbus::prepare(bit,"CDAB",true,"1",request,true),QString());
            QVERIFY(!reply(malformed).isEmpty());
            QVERIFY(!more);
        }
        QCOMPARE(Modbus::prepare(bit,"DCBA",true,"1",request,true),QString());
        QCOMPARE(reply("03028011"),QString());
        QCOMPARE(reply("03028011"),QString());
        QVERIFY(more);
        QCOMPARE(request.pdu.toHex(),"06001e8019");
        QVERIFY(!reply("06001e0019").isEmpty());
        QVERIFY(!more);
        bit["access"]="WO";
        QVERIFY(!Modbus::prepare(bit,"CDAB",true,"1",request,true).isEmpty());
        bit["access"]="RO";
        QVERIFY(!Modbus::prepare(bit,"CDAB",true,"1",request,true).isEmpty());
        QCOMPARE(Modbus::prepare(bit,"CDAB",false,{},request,true),QString());
        QCOMPARE(reply("03020008"),QString());
        QCOMPARE(value,"ON");
        QVERIFY(!more);
        bit["access"]="RW";
        QCOMPARE(Modbus::prepare(bit,"CDAB",true,"1",request),QString());
        QCOMPARE(request.pdu.toHex(),"16001efff70008");
        QVERIFY(reply("9601").contains("FC22"));
        QVERIFY(!more);
        bit["address"]="000001";
        QCOMPARE(Modbus::prepare(bit,"CDAB",true,"1",request,true),QString());
        QCOMPARE(request.pdu.toHex(),"050000ff00");
        bit["kind"]="UInt16";
        bit["address"]="432487";
        QCOMPARE(Modbus::prepare(bit,"CDAB",true,"1",request,true),QString());
        QCOMPARE(request.pdu.toHex(),"067ee60001");
    }
    void revokedDesktopCommandStopsDuringBitRead()
    {
        FieldService service;
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost));
        QSignalSpy states(&service,&FieldService::deviceStateChanged);
        QSignalSpy results(&service,&FieldService::variableResult);
        service.connectDevice("d",{{"protocol","modbus-tcp"},{"bitWriteMode","rmw"},
            {"endpoint",QString("127.0.0.1:%1").arg(server.serverPort())}});
        QTRY_VERIFY(server.hasPendingConnections());
        const auto peer=server.nextPendingConnection();
        QTRY_VERIFY(!states.isEmpty() && states.last()[1].toString()=="online");
        QVariantMap row{{"kind","Bool"},{"address","400031.3"},{"access","RW"},{"_desktopCommand",true}};
        service.writeVariable("d","old",row,"1");
        QTRY_VERIFY(peer->bytesAvailable()>=12);
        const auto first=peer->read(12);
        QCOMPARE(first.mid(7),QByteArray::fromHex("03001e0001"));
        service.revokeDesktopWrites();
        peer->write(first.left(5)+QByteArray::fromHex("050103020010"));
        QTRY_COMPARE(results.size(),1);
        QVERIFY(results.last()[4].toString().contains("账号"));
        QCOMPARE(peer->bytesAvailable(),0);
    }

    void guardedBitQueueAndPulse()
    {
        FieldService service;
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost));
        QSignalSpy states(&service,&FieldService::deviceStateChanged);
        QSignalSpy results(&service,&FieldService::variableResult);
        QSignalSpy notices(&service,&FieldService::pulseNotice);
        service.connectDevice("d",{{"protocol","modbus-tcp"},{"order","CDAB"},{"bitWriteMode","rmw"},
            {"endpoint",QString("127.0.0.1:%1").arg(server.serverPort())},{"minIoIntervalMs",8},{"autoReconnect",false}});
        QTRY_VERIFY(server.hasPendingConnections());
        auto peer=server.nextPendingConnection();
        QTRY_VERIFY(!states.isEmpty() && states.last()[1].toString()=="online");
        // Each request below has a five-byte PDU. A fresh transaction is mandatory
        // even for the second FC03. Replies on the preceding transaction are stale.
        int transaction=0;
        auto frame=[&](const char *expected,const char *response){
            QTRY_VERIFY_WITH_TIMEOUT(peer->bytesAvailable()>=12,1800);
            const auto packet=peer->read(12);
            QCOMPARE(packet,Modbus::adu("modbus-tcp",++transaction,1,QByteArray::fromHex(expected)));
            if(response){
                peer->write(Modbus::adu("modbus-tcp",transaction,1,QByteArray::fromHex(response)));
                peer->flush();
            }
        };
        const auto read="03001e0001";
        const QVariantMap reset{{"kind","Bool"},{"address","400031.3"},{"access","RW"}};
        auto stop=reset;
        stop["address"]="400031.2";
        service.writeVariable("d","reset",reset,"1");
        service.writeVariable("d","stop",stop,"1");
        frame(read,"03020011");
        peer->write(Modbus::adu("modbus-tcp",transaction,1,QByteArray::fromHex("0302ffff")));
        frame(read,"03020011");
        frame("06001e0019","06001e0019");
        frame(read,"03020019");
        frame(read,"03020019");
        frame("06001e001d","06001e001d");
        QTRY_COMPARE(results.size(),2);
        QCOMPARE(results[0][1].toString(),"reset");
        QCOMPARE(results[1][1].toString(),"stop");
        for(const auto &r:results){QCOMPARE(r[2].toString(),"write");QCOMPARE(r[3].toString(),"ON");QVERIFY(r[4].toString().isEmpty());}
        // The PLC cleared the start bit between assertion and pulse expiry.
        service.pulseVariable("d","p",reset,"1",40);
        frame(read,"03020011");
        frame(read,"03020011");
        frame("06001e0019","06001e0019");
        frame(read,"03020018");
        frame(read,"03020018");
        frame("06001e0010","06001e0010");
        QTRY_COMPARE(results.size(),3);
        QVERIFY(results.last()[4].toString().isEmpty());
        // A self-cleared pulse must never cause a redundant whole-word write.
        service.pulseVariable("d","selfclear",reset,"1",40);
        frame(read,"03020011");
        frame(read,"03020011");
        frame("06001e0019","06001e0019");
        frame(read,"03020010");
        frame(read,"03020010");
        QTRY_COMPARE(results.size(),4);
        QVERIFY(results.last()[4].toString().isEmpty());
        service.pulseVariable("d","occupied",reset,"1",40);
        frame(read,"03020018");
        frame(read,"03020018");
        QTRY_COMPARE(results.size(),5);
        QVERIFY(results.last()[4].toString().contains("冲突"));
        service.pulseVariable("d","competing",reset,"1",40);
        frame(read,"03020011");
        frame(read,"03020011");
        frame("06001e0019","06001e0019");
        frame(read,"03020019");
        frame(read,"03020018");
        QTRY_COMPARE(results.size(),6);
        QVERIFY(results.last()[4].toString().contains("冲突"));
        QCOMPARE(notices.size(),3);
        QTest::qWait(275);
        QCOMPARE(peer->bytesAvailable(),0);
        service.writeVariable("d","blocked",reset,"1");
        QTRY_COMPARE(results.size(),7);
        QVERIFY(results.last()[4].toString().contains("归零"));
        QCOMPARE(peer->bytesAvailable(),0);
        service.readVariable("d","check",reset);
        frame(read,"03020010");
        QTRY_COMPARE(results.size(),8);
        QCOMPARE(results.last()[3].toString(),"OFF");
        service.writeVariable("d","disconnect",reset,"1");
        frame(read,"03020000");
        frame(read,nullptr);
        peer->abort();
        QTRY_COMPARE(results.size(),9);
        QVERIFY(!results.last()[4].toString().isEmpty());
        QCOMPARE(results.last()[2].toString(),"write");
    }
    void holdingRegisterBits()
    {
        QCOMPARE(Modbus::describeAddress("400031.0").value("registerBit",-1).toInt(),0);
        QVERIFY(Modbus::describeAddress("400001.3").value("text").toString().contains("FC22"));
        Modbus::Request req;
        QString value;
        QVariantMap row{{"kind","Bool"},{"address","400001.3"},{"access","RW"}};
        QCOMPARE(Modbus::prepare(row,"CDAB",false,{},req),QString());
        QCOMPARE(req.pdu.toHex(),"0300000001");
        QCOMPARE(Modbus::decode(req,QByteArray::fromHex("0302fff7"),value),QString());
        QCOMPARE(value,"OFF");
        QCOMPARE(Modbus::decode(req,QByteArray::fromHex("03020008"),value),QString());
        QCOMPARE(value,"ON");
        for (const auto &address:{"400001.3","40001.3","4x0001.3","holding:0.3"}) {
            row["address"]=address;
            QCOMPARE(Modbus::prepare(row,"DCBA",true,"1",req),QString());
            QCOMPARE(req.pdu.toHex(),"160000fff70008");
            QCOMPARE(Modbus::decode(req,req.pdu,value),QString());
            QCOMPARE(value,"ON");
            QVERIFY(!Modbus::decode(req,req.pdu.left(5),value).isEmpty());
            QVERIFY(!Modbus::decode(req,QByteArray::fromHex("160000fff70000"),value).isEmpty());
            QVERIFY(Modbus::decode(req,QByteArray::fromHex("9601"),value).contains("不支持 FC22"));
            QCOMPARE(Modbus::prepare(row,"ABCD",true,"OFF",req),QString());
            QCOMPARE(req.pdu.toHex(),"160000fff70000");
            QCOMPARE(Modbus::decode(req,req.pdu,value),QString());
            QCOMPARE(value,"OFF");
        }
        row["address"]="400031.0";
        QCOMPARE(Modbus::prepare(row,"ABCD",true,"1",req),QString());
        QCOMPARE(req.pdu.toHex(),"16001efffe0001");
        row["address"]="465536.15";
        QCOMPARE(Modbus::prepare(row,"ABCD",true,"1",req),QString());
        QCOMPARE(req.pdu.toHex(),"16ffff7fff8000");
        for (const auto &protocol:{"modbus-rtu","modbus-ascii"}) {
            const auto response=Modbus::adu(protocol,0,1,req.pdu);
            QByteArray buffer=response.left(8);
            QVERIFY(Modbus::takeSerialResponse(protocol,1,0x16,buffer).isEmpty());
            buffer+=response.mid(8)+Modbus::adu(protocol,0,1,QByteArray::fromHex("9601"));
            QCOMPARE(Modbus::takeSerialResponse(protocol,1,0x16,buffer),req.pdu);
            QCOMPARE(Modbus::takeSerialResponse(protocol,1,0x16,buffer).toHex(),"9601");
            QVERIFY(buffer.isEmpty());
        }
        QVERIFY(!Modbus::prepare(row,"ABCD",true,"2",req).isEmpty());
        row["access"]="RO";
        QVERIFY(!Modbus::prepare(row,"ABCD",true,"1",req).isEmpty());
        row["access"]="RW";
        for (const auto &address:{"400001.16","400001.-1","400001.","400001.1.2","00001.3","300001.3","400000.1","465537.0"}) {
            row["address"]=address;
            QVERIFY(Modbus::describeAddress(address).value("invalid").toBool());
            QVERIFY(!Modbus::prepare(row,"ABCD",true,"1",req).isEmpty());
            QVERIFY(!Modbus::prepare(row,"ABCD",false,{},req).isEmpty());
        }
        row["address"]="400031.0";
        row["kind"]="UInt16";
        QVERIFY(Modbus::prepare(row,"ABCD",true,"1",req).contains("Bool"));
        row["address"]="400031";
        QCOMPARE(Modbus::prepare(row,"ABCD",true,"1",req),QString());
        QCOMPARE(req.pdu.toHex(),"06001e0001");
        QCOMPARE(Modbus::decode(req,req.pdu,value),QString());
        QCOMPARE(value,"1");
    }
    void byteOrderAndWireFrames()
    {
        const QVariantMap reg{{"kind","UInt32"},{"address","40001"}};
        const QMap<QString,QByteArray> orders{{"ABCD","11223344"},{"BADC","22114433"},
                                              {"CDAB","33441122"},{"DCBA","44332211"}};
        for (auto it = orders.begin(); it != orders.end(); ++it) {
            Modbus::Request write;
            QCOMPARE(Modbus::prepare(reg,it.key(),true,"287454020",write),QString());
            QCOMPARE(write.pdu.toHex(),"100000000204" + it.value());
            Modbus::Request read;
            QCOMPARE(Modbus::prepare(reg,it.key(),false,{},read),QString());
            QString value;
            QCOMPARE(Modbus::decode(read,QByteArray::fromHex("0304"+it.value()),value),QString());
            QCOMPARE(value,"287454020");
        }
        const QList<QPair<QString,QString>> values{{"Int16","-32768"},{"UInt16","65535"},
            {"Int32","-2147483648"},{"UInt32","4294967295"},{"Int64","-9223372036854775808"},
            {"UInt64","18446744073709551615"},{"Float","-3.5"},{"Double","42.125"},
            {"String","中文"},{"Hex","DE AD BE EF"}};
        for (const auto &[kind,input] : values) {
            QVariantMap row{{"kind",kind},{"address","holding:9"},{"byteLength",kind == "String" ? 7 : 4}};
            for (const auto &order:orders.keys()) {
                Modbus::Request write,read;
                QCOMPARE(Modbus::prepare(row,order,true,input,write),QString());
                QCOMPARE(write.writtenValue,input);
                QCOMPARE(Modbus::prepare(row,order,false,{},read),QString());
                QByteArray data=write.pdu.mid(write.pdu[0]==6 ? 3 : 6);
                QByteArray response(1,char(3));response.append(char(data.size()));response+=data;
                QString result;
                QCOMPARE(Modbus::decode(read,response,result),QString());
                QCOMPARE(result,input);
            }
        }
        auto bytes=QByteArray::fromHex("0300000001");
        QCOMPARE(Modbus::adu("modbus-rtu",0,1,bytes).toHex(),"010300000001840a");
        QCOMPARE(Modbus::adu("modbus-ascii",0,1,bytes),":010300000001FB\r\n");
        QCOMPARE(Modbus::adu("modbus-tcp",1,1,bytes).toHex(),"000100000006010300000001");
        Modbus::Request coil;
        QCOMPARE(Modbus::prepare({{"kind","Bool"},{"address","00001"}},"ABCD",true,"ON",coil),QString());
        QCOMPARE(coil.pdu.toHex(),"050000ff00");
        Modbus::Request bad;
        QVERIFY(!Modbus::prepare({{"kind","Int16"},{"address","30001"}},"ABCD",true,"1",bad).isEmpty());
        QVERIFY(!Modbus::prepare({{"kind","Int16"},{"address","40001"}},"ABCD",true,"65536",bad).isEmpty());
    }
    void decimalScaling()
    {
        // Integer registers store engineering value x 10^decimals; floats only fix the shown digits.
        struct Case { QString kind; int decimals; QString input, wire, shown; };
        const QList<Case> cases{
            {"Int16",1,"42.5","01a9","42.5"},{"Int16",1,"-0.5","fffb","-0.5"},{"UInt16",2,"3","012c","3.00"},
            {"Int16",1,"42.56","01aa","42.6"},{"Int32",3,"-1.0005","fffffc17","-1.001"},
            {"UInt64",2,"184467440737095516.15","ffffffffffffffff","184467440737095516.15"},
            {"Float",2,"34.97","420be148","34.97"},{"Int16",0,"7","0007","7"}};
        for (const auto &c : cases) {
            const QVariantMap row{{"kind",c.kind},{"address","40001"},{"decimals",c.decimals}};
            Modbus::Request write,read;
            QCOMPARE(Modbus::prepare(row,"ABCD",true,c.input,write),QString());
            QCOMPARE(write.pdu.mid(write.pdu[0]==6 ? 3 : 6).toHex(),c.wire.toLatin1());
            QCOMPARE(write.writtenValue,c.shown);
            QCOMPARE(Modbus::prepare(row,"ABCD",false,{},read),QString());
            const auto data=QByteArray::fromHex(c.wire.toLatin1());
            QByteArray response(1,char(3));response.append(char(data.size()));response+=data;
            QString value;
            QCOMPARE(Modbus::decode(read,response,value),QString());
            QCOMPARE(value,c.shown);
        }
        Modbus::Request bad;
        QVERIFY(!Modbus::prepare({{"kind","Int16"},{"address","40001"},{"decimals",1}},"ABCD",true,"3276.8",bad).isEmpty());
        QVERIFY(!Modbus::prepare({{"kind","UInt16"},{"address","40001"},{"decimals",1}},"ABCD",true,"-0.1",bad).isEmpty());
        QVERIFY(!Modbus::prepare({{"kind","Int16"},{"address","40001"},{"decimals",1}},"ABCD",true,"abc",bad).isEmpty());
        Plc::Request mew;
        QCOMPARE(Plc::prepareMew({{"kind","Int16"},{"address","DT10"},{"decimals",1}},1,"CDAB",true,"50.4",mew),QString());
        QCOMPARE(mew.writtenValue,"50.4");
        Plc::Request s7;
        QCOMPARE(Plc::prepareS7({{"kind","Int16"},{"address","DB1.DBW0"},{"decimals",1}},"ABCD",true,"50.4",240,s7),QString());
        QCOMPARE(s7.writtenValue,"50.4");
    }
    void modbusSimulatorReconnect()
    {
        // Cross-implementation check against the .NET Modbus TCP slave (tools/从站仿真器), which the test
        // starts, kills and restarts: WORKBENCH_MODBUS_SIM=<path to "Modbus TCP Slave.exe">
        const QString exe=qEnvironmentVariable("WORKBENCH_MODBUS_SIM");
        if (exe.isEmpty()) QSKIP("Set WORKBENCH_MODBUS_SIM to run against the .NET Modbus TCP slave.");
        QTcpServer probe;
        QVERIFY(probe.listen(QHostAddress::LocalHost,0));
        const auto port=probe.serverPort();
        probe.close();
        QProcess slave;
        const auto stopSlave=qScopeGuard([&]{ slave.kill(); slave.waitForFinished(3000); });
        auto start=[&]{
            slave.start(exe,{"--port",QString::number(port)});
            QVERIFY(slave.waitForStarted(5000));
        };
        start();
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        QSignalSpy results(&runtime,&WorkbenchRuntime::variableResult);
        const QVariantMap device{{"protocol","modbus-tcp"},{"station",1},{"reconnectMs",300},
                                 {"endpoint","127.0.0.1:"+QString::number(port)}};
        QTest::qWait(1500);
        runtime.connectDevice("sim",device);
        QTRY_VERIFY_WITH_TIMEOUT(!states.isEmpty() && states.last()[1].toString()=="online",5000);
        // The slave presets holding register n to n+1 and echoes FC06 writes without storing them.
        auto check=[&](const QString &address,const QString &shown,const QString &input){
            const QVariantMap row{{"kind","Int16"},{"address",address},{"decimals",1}};
            results.clear();
            runtime.readVariable("sim","r",row);
            QTRY_COMPARE_WITH_TIMEOUT(results.size(),1,4000);
            QCOMPARE(results[0][4].toString(),QString());
            QCOMPARE(results[0][3].toString(),shown);
            // The runtime compares the echo with the request, so this proves 50.4 went out as 504.
            runtime.writeVariable("sim","w",row,input);
            QTRY_COMPARE_WITH_TIMEOUT(results.size(),2,4000);
            QCOMPARE(results[1][4].toString(),QString());
            QCOMPARE(results[1][3].toString(),input);
        };
        check("40011","1.1","50.4");
        if (QTest::currentTestFailed()) return;
        slave.kill();
        slave.waitForFinished(3000);
        QTRY_COMPARE_WITH_TIMEOUT(states.last()[1].toString(),"reconnecting",5000);
        start();
        QTRY_COMPARE_WITH_TIMEOUT(states.last()[1].toString(),"online",15000);
        check("40100","10.0","-12.3");
        if (QTest::currentTestFailed()) return;
        runtime.disconnectAll();
        QTRY_COMPARE(states.last()[1].toString(),"offline");
        slave.kill();
        slave.waitForFinished(3000);
    }
    void deviceTcpIgnoresSystemProxyOnConnectAndRetry()
    {
        // A LAN exemption can return DIRECT for the device but a proxy for a
        // destination-less query. Qt skips both checks on loopback, so also
        // verify the socket policy when running without a local adapter IP.
        class LanProxy final : public QNetworkProxyFactory {
        public:
            QList<QNetworkProxy> queryProxy(const QNetworkProxyQuery &query) override {
                if (query.peerHostName().isEmpty())
                    return {QNetworkProxy(QNetworkProxy::HttpProxy,"127.0.0.1",1)};
                return {QNetworkProxy::NoProxy};
            }
        };
        const QHostAddress local(qEnvironmentVariable("WORKBENCH_TEST_LOCAL_IPV4","127.0.0.1"));
        QVERIFY(local.protocol()==QAbstractSocket::IPv4Protocol && local!=QHostAddress::AnyIPv4);
        QTcpServer server;
        server.setProxy(QNetworkProxy::NoProxy);
        QVERIFY2(server.listen(local),qPrintable(server.errorString()));
        const bool system=QNetworkProxyFactory::usesSystemConfiguration();
        const auto prior=system ? QNetworkProxy() : QNetworkProxy::applicationProxy();
        const auto restore=qScopeGuard([&] {
            if (system) QNetworkProxyFactory::setUseSystemConfiguration(true);
            else QNetworkProxy::setApplicationProxy(prior);
        });
        QNetworkProxyFactory::setApplicationProxyFactory(new LanProxy);
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        QSignalSpy results(&runtime,&WorkbenchRuntime::variableResult);
        const QString endpoint=local.toString()+":"+QString::number(server.serverPort());
        runtime.connectDevice("lan",{{"protocol","modbus-tcp"},{"endpoint",endpoint},{"reconnectMs",150}});
        for (int attempt=0; attempt<2; ++attempt) {
            const int first=attempt ? 3 : 0;
            QTRY_VERIFY(states.size()>=first+2);
            QCOMPARE(states[first][1].toString(),"connecting");
            QVERIFY2(states[first+1][1].toString()=="online",qPrintable(states[first+1][2].toString()));
            QTRY_VERIFY(server.hasPendingConnections());
            auto *peer=server.nextPendingConnection();
            QCOMPARE(peer->peerAddress(),local);
            auto *socket=runtime.findChild<QTcpSocket *>();
            QVERIFY(socket);
            QCOMPARE(socket->proxy().type(),QNetworkProxy::NoProxy);
            QCOMPARE(QNetworkProxy::applicationProxy().type(),QNetworkProxy::HttpProxy);
            runtime.readVariable("lan","read",{{"kind","UInt16"},{"address","40001"}});
            QTRY_COMPARE(peer->bytesAvailable(),12);
            const auto request=peer->readAll();
            QCOMPARE(request.mid(6).toHex(),"010300000001");
            peer->write(request.left(4)+QByteArray::fromHex("0005010302002a"));
            QTRY_COMPARE(results.size(),attempt+1);
            QCOMPARE(results.last()[4].toString(),QString());
            QCOMPARE(results.last()[3].toString(),"42");
            if (!attempt) {
                peer->disconnectFromHost();
                QTRY_VERIFY(states.size()>=3);
                QCOMPARE(states[2][1].toString(),"reconnecting");
            }
        }
        runtime.disconnectAll();
        QTRY_COMPARE(states.last()[1].toString(),"offline");
    }
    void loopback()
    {
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost,0));
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        QSignalSpy results(&runtime,&WorkbenchRuntime::variableResult);
        QSignalSpy sessions(&runtime,&WorkbenchRuntime::rawStateChanged);
        QSignalSpy frames(&runtime,&WorkbenchRuntime::rawFrame);
        QSignalSpy sent(&runtime,&WorkbenchRuntime::rawSent);
        const QVariantMap device{{"protocol","modbus-tcp"},{"station",1},{"order","CDAB"},{"timeoutMs",350},
                                {"endpoint","127.0.0.1:"+QString::number(server.serverPort())}};
        runtime.connectDevice("a",device);
        QTRY_VERIFY(server.hasPendingConnections());
        QTcpSocket *peer=server.nextPendingConnection();
        QTRY_COMPARE(states.last()[1].toString(),"online");
        const QVariantMap row{{"kind","UInt32"},{"address","40001"}};
        runtime.readVariable("a","read",row);
        runtime.writeVariable("a","write",row,"287454020");
        QTRY_COMPARE(peer->bytesAvailable(),12);
        auto request=peer->readAll();
        QCOMPARE(request.mid(6).toHex(),"010300000002");
        QByteArray reply=request.left(4)+QByteArray::fromHex("000701030433441122");
        peer->write(reply.left(5));peer->flush();
        QTest::qWait(15);QVERIFY(results.isEmpty());
        peer->write(reply.mid(5));peer->flush();
        QTRY_COMPARE(results.size(),1);
        QCOMPARE(results[0][3].toString(),"287454020");QVERIFY(results[0][4].toString().isEmpty());
        QTRY_COMPARE(peer->bytesAvailable(),17);
        auto writeReq=peer->readAll();
        QCOMPARE(writeReq.mid(6).toHex(),"0110000000020433441122");
        auto echo=writeReq.left(4)+QByteArray::fromHex("0006011000000002");
        peer->write(echo);peer->flush();
        QTRY_COMPARE(results.size(),2);
        QCOMPARE(results[1][2].toString(),"write");QVERIFY(results[1][4].toString().isEmpty());

        runtime.readVariable("a","late",row);
        QTRY_COMPARE(peer->bytesAvailable(),12);
        auto late=peer->readAll();
        QTRY_COMPARE(results.size(),3);
        QVERIFY(!results[2][4].toString().isEmpty());
        runtime.readVariable("a","fresh",row);
        QTRY_COMPARE(peer->bytesAvailable(),12);
        auto fresh=peer->readAll();
        peer->write(late.left(2)+reply.mid(2)+fresh.left(2)+reply.mid(2));peer->flush();
        QTRY_COMPARE(results.size(),4);
        QCOMPARE(results[3][1].toString(),"fresh");QCOMPARE(results[3][3].toString(),"287454020");

        const QVariantMap delimiters{{"rxStart","02 03"},{"rxEnd","0D 0A"},{"txStart","text:<"},{"txEnd","3E"}};
        runtime.startRaw("a","raw",delimiters);
        QTRY_COMPARE(sessions.size(),1);QVERIFY(sessions[0][2].toBool());
        runtime.readVariable("a","busy",row);
        QTRY_COMPARE(results.size(),5);QVERIFY(!results[4][4].toString().isEmpty());
        peer->write(QByteArray::fromHex("aa02"));peer->flush();
        QTest::qWait(10);QVERIFY(frames.isEmpty());
        peer->write(QByteArray::fromHex("03610d0a0203620d0a020363"));peer->flush();
        QTRY_COMPARE(frames.size(),2);QCOMPARE(frames.last()[2].toString(),"b");
        QCOMPARE(frames.last()[3].toString(),"02 03 62 0D 0A");
        QCOMPARE(frames.last()[4].toInt(),1);
        runtime.sendRaw("a","raw","41 42",true);
        QTRY_COMPARE(sent.size(),1);QCOMPARE(sent[0][2].toInt(),4);QVERIFY(sent[0][3].toString().isEmpty());
        QTRY_COMPARE(peer->bytesAvailable(),4);QCOMPARE(peer->readAll(),"<AB>");
        peer->disconnectFromHost();
        QTRY_COMPARE(sessions.size(),2);QVERIFY(!sessions.last()[2].toBool());
        QTRY_COMPARE(states.last()[1].toString(),"reconnecting");
        runtime.connectDevice("a",device);
        QTRY_VERIFY(server.hasPendingConnections());peer=server.nextPendingConnection();
        QTRY_COMPARE(states.last()[1].toString(),"online");
        runtime.startRaw("a","raw2",delimiters);
        QTRY_COMPARE(sessions.size(),3);
        peer->write(QByteArray::fromHex("0d0a02036e65770d0a"));peer->flush();
        QTRY_COMPARE(frames.size(),3);QCOMPARE(frames.last()[2].toString(),"new");
        runtime.stopRaw("a","raw2");
        QTRY_COMPARE(sessions.size(),4);QVERIFY(!sessions.last()[2].toBool());
        runtime.disconnectAll();
        QTRY_COMPARE(states.last()[1].toString(),"offline");
    }
    void independentRawTcpChannels()
    {
        QTcpServer left,right;
        QVERIFY(left.listen(QHostAddress::LocalHost,0));
        QVERIFY(right.listen(QHostAddress::LocalHost,0));
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        QSignalSpy sessions(&runtime,&WorkbenchRuntime::rawStateChanged);
        QSignalSpy frames(&runtime,&WorkbenchRuntime::rawFrame);
        QSignalSpy sent(&runtime,&WorkbenchRuntime::rawSent);
        const auto connectPeer=[&](QString id, QTcpServer &server) {
            runtime.connectDevice(id,{{"protocol","raw-tcp"},{"endpoint","127.0.0.1:"+QString::number(server.serverPort())}});
        };
        connectPeer("left",left);
        connectPeer("right",right);
        QTRY_VERIFY(left.hasPendingConnections() && right.hasPendingConnections());
        auto *a=left.nextPendingConnection();
        auto *b=right.nextPendingConnection();
        QTRY_COMPARE(std::count_if(states.begin(),states.end(),[](const auto &s){return s[1].toString()=="online";}),2);
        runtime.startRaw("left","a",{{"rxEnd","0D"}});
        runtime.startRaw("right","b",{{"rxEnd","0A"}});
        QTRY_COMPARE(sessions.size(),2);
        QVERIFY(sessions[0][2].toBool() && sessions[1][2].toBool());
        a->write("L"); b->write("R\nR\n");
        QTRY_COMPARE(frames.size(),2);
        for(const auto &frame:frames){
            QCOMPARE(frame[0].toString(),"right");
            QCOMPARE(frame[1].toString(),"b");
            QCOMPARE(frame[2].toString(),"R");
        }
        a->write("1\r");
        QTRY_COMPARE(frames.size(),3);
        QCOMPARE(frames.last()[2].toString(),"L1");
        runtime.sendRaw("left","a","41",true);
        runtime.sendRaw("right","b","B",false);
        QTRY_COMPARE(sent.size(),2);
        QTRY_VERIFY(a->bytesAvailable() && b->bytesAvailable());
        QCOMPARE(a->readAll(),QByteArray("A"));
        QCOMPARE(b->readAll(),QByteArray("B"));
        a->abort();
        QTRY_VERIFY(!runtime.rawOwnsTransport("left"));
        QVERIFY(runtime.rawOwnsTransport("right"));
        b->write("ok\n");
        QTRY_COMPARE(frames.size(),4);
        QCOMPARE(frames.last()[2].toString(),"ok");
        runtime.disconnectAll();
    }
    void rawTcpBoundaries()
    {
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost,0));
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        QSignalSpy sessions(&runtime,&WorkbenchRuntime::rawStateChanged);
        QSignalSpy frames(&runtime,&WorkbenchRuntime::rawFrame);
        QSignalSpy sent(&runtime,&WorkbenchRuntime::rawSent);
        runtime.connectDevice("scanner",{{"protocol","raw-tcp"},{"endpoint","127.0.0.1:"+QString::number(server.serverPort())}});
        QTRY_VERIFY(server.hasPendingConnections()); auto *peer=server.nextPendingConnection();
        QTRY_COMPARE(states.last()[1].toString(),"online");
        runtime.startRaw("scanner","markers",{{"rxStart","text:##"}});
        QTRY_COMPARE(sessions.size(),1);
        peer->write("discard##first##second");peer->flush();
        QTRY_COMPARE(frames.size(),1);QCOMPARE(frames.last()[2].toString(),"first");
        peer->write("##");peer->flush();
        QTRY_COMPARE(frames.size(),2);QCOMPARE(frames.last()[2].toString(),"second");
        runtime.stopRaw("scanner","markers");
        runtime.startRaw("scanner","end",{{"rxEnd","00"}});
        QTRY_COMPARE(sessions.size(),3);
        peer->write(QByteArray("A\0B\0",4));peer->flush();
        QTRY_COMPARE(frames.size(),4);QCOMPARE(frames.last()[2].toString(),"B");
        runtime.sendRaw("scanner","end","zz",true);
        QTRY_COMPARE(sent.size(),1);QVERIFY(!sent.last()[3].toString().isEmpty());
        runtime.stopRaw("scanner","end");
        runtime.startRaw("scanner","batch",{});
        QTRY_COMPARE(sessions.size(),5);
        peer->write("unframed");peer->flush();
        QTRY_COMPARE(frames.size(),5);QCOMPARE(frames.last()[2].toString(),"unframed");
        QVERIFY(!runtime.updateRawOptions("scanner","batch",{{"rxEnd","ZZ"}}).value("error").toString().isEmpty());
        const QVariantMap delimiters{{"rxStart","02"},{"rxEnd","03"},{"txEnd","0D"}};
        runtime.updateRawOptions("scanner","batch",delimiters);
        QSignalSpy counts(&runtime,&WorkbenchRuntime::rawBytesReceived);
        peer->write(QByteArray::fromHex("024142"));peer->flush();
        QTRY_COMPARE(counts.size(),1);QCOMPARE(counts.last()[2].toLongLong(),3);
        QCOMPARE(frames.size(),5);
        peer->write(QByteArray::fromHex("03"));peer->flush();
        QTRY_COMPARE(frames.size(),6);QCOMPARE(frames.last()[2].toString(),"AB");
        QCOMPARE(frames.last()[3].toString(),"02 41 42 03");
        const auto preview=runtime.updateRawOptions("scanner","batch",{{"rxStart","text:A"},{"rxEnd","03"}});
        QCOMPARE(preview.value("text").toString(),"B");
        QCOMPARE(frames.size(),6);
        runtime.clearRawDisplay("scanner","batch");
        QVERIFY(runtime.updateRawOptions("scanner","batch",delimiters).isEmpty());
    }
    void handshakeTimeout_data()
    {
        QTest::addColumn<QString>("protocol");
        QTest::addColumn<QByteArray>("tsap");
        QTest::newRow("existing-1200") << QStringLiteral("siemens-s7-1200") << QByteArray::fromHex("0301");
        QTest::newRow("200-SMART") << QStringLiteral("siemens-s7-200smart") << QByteArray::fromHex("0200");
    }
    void handshakeTimeout()
    {
        QFETCH(QString,protocol);
        QFETCH(QByteArray,tsap);
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost,0));
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        runtime.connectDevice("s7",{{"protocol",protocol},{"timeoutMs",150},
            {"endpoint","127.0.0.1:"+QString::number(server.serverPort())}});
        QTRY_VERIFY(server.hasPendingConnections());
        auto *peer=server.nextPendingConnection();
        QTRY_VERIFY(peer->bytesAvailable()>0);
        QCOMPARE(peer->readAll(),QByteArray::fromHex("0300001611e00000000100c0010ac1020100c202")+tsap);
        QTRY_COMPARE(states.last()[1].toString(),"reconnecting");
        QCOMPARE(states.size(),2);
    }
};
QTEST_GUILESS_MAIN(RuntimeTests)
#include "runtime_tests.moc"
