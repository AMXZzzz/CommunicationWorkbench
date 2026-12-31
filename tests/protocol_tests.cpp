#include "modbuscodec.h"
#include "plcprotocol.h"
#include "opcuaclient.h"
#include "mcprotocol.h"
#include "finsprotocol.h"
#include <QtEndian>
#ifndef Q_MOC_RUN
#include <open62541/server.h>
#include <open62541/server_config_default.h>
#endif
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

class ProtocolTests : public QObject
{
    Q_OBJECT
private slots:
    void additionalProtocolPlanningAndPulseIdentity()
    {
        const auto row=[](const QString &address,const QString &kind="UInt16") {
            return QVariantMap{{"address",address},{"kind",kind}};
        };
        const auto words=Polling::plan({row("WFF"),row("W100"),row("M1","Bool"),row("D1")},"mitsubishi-mc","CDAB");
        QCOMPARE(words.size(),3);
        const auto mc=std::find_if(words.begin(),words.end(),[](const auto &r){return !r.parts.isEmpty();});
        QVERIFY(mc!=words.end());
        QCOMPARE(mc->row.value("address").toString(),"WFF");
        QCOMPARE(mc->row.value("byteLength").toInt(),4);
        const auto fins=Polling::plan({row("D10"),row("D10.15","Bool"),row("D11")},"omron-fins","CDAB");
        QCOMPARE(fins.size(),1);
        QCOMPARE(fins[0].parts.size(),3);
        QCOMPARE(fins[0].parts[1].decode(QByteArray::fromHex("80010002")),"ON");
        QCOMPARE(fins[0].parts[2].decode(QByteArray::fromHex("80010002")),"2");
        QCOMPARE(Polling::plan({row("ns=2;i=1"),row("ns=2;i=2")},"opc-ua","ABCD").size(),2);

        QTemporaryDir dir;
        PulseGuard guard;
        guard.open(dir.filePath("pulses.json"));
        guard.route("f",{{"protocol","omron-fins"},{"endpoint","localhost"}});
        guard.uncertain("f",row("D10.1","Bool"));
        QVERIFY(!guard.blocked("f",row("D10")).isEmpty());
        QVERIFY(guard.blocked("f",row("D10.2","Bool")).isEmpty());
        guard.observe("f",row("D10.01","Bool"),"OFF");
        QVERIFY(guard.blocked("f",row("D10")).isEmpty());
        guard.route("m",{{"protocol","mitsubishi-mc"},{"endpoint","localhost"}});
        guard.uncertain("m",row("W00FF","UInt32"));
        QVERIFY(!guard.blocked("m",row("W100")).isEmpty());
        guard.route("u",{{"protocol","opc-ua"},{"endpoint","localhost/Line"}});
        guard.route("v",{{"protocol","opc-ua"},{"endpoint","opc.tcp://localhost:4840/Line"}});
        guard.uncertain("u",row("ns=2;s=Start","Bool"));
        guard.observe("v",row("ns=2;s=start","Bool"),"OFF");
        QVERIFY(!guard.blocked("v",row("ns=2;s=Start","Bool")).isEmpty());
        QVERIFY(guard.blocked("v",row("ns=2;s=start","Bool")).isEmpty());
        auto bytes=row("ns=2;i=7","Hex");
        bytes["byteLength"]=3;
        guard.uncertain("u",bytes);
        guard.observe("v",bytes,"00");
        QVERIFY(!guard.blocked("u",bytes).isEmpty());
        guard.observe("v",bytes,"00 00 00");
        QVERIFY(guard.blocked("u",bytes).isEmpty());
    }

    void mcBinaryVectors()
    {
        Plc::Request r;
        QString value;
        // SH(NA)-080008 §8.1, D350=56ABh, D351=170Fh.
        const QVariantMap pair{{"address","D350"},{"kind","UInt32"}};
        QCOMPARE(Plc::prepareMc(pair,"CDAB",false,{},r),QString());
        QCOMPARE(r.wire,QByteArray::fromHex("500000ffff0300 0c00 1000 0104 0000 5e0100 a8 0200"));
        QCOMPARE(Plc::decodeMc(r,QByteArray::fromHex("d00000ffff0300 0600 0000 ab56 0f17"),value),QString());
        QCOMPARE(value,"386881195");
        QCOMPARE(Plc::prepareMc(pair,"CDAB",true,value,r),QString());
        QCOMPARE(r.wire,QByteArray::fromHex("500000ffff0300 1000 1000 0114 0000 5e0100 a8 0200 ab56 0f17"));
        QCOMPARE(Plc::decodeMc(r,QByteArray::fromHex("d00000ffff0300 0200 0000"),value),QString());
        QCOMPARE(value,"386881195");
        QVERIFY(!Plc::decodeMc(r,QByteArray::fromHex("d00000ffff0300 0400 0000 1234"),value).isEmpty());

        const QVariantMap tag{{"address","w1a"},{"kind","String"},{"byteLength",3}};
        QCOMPARE(Plc::prepareMc(tag,"CDAB",true,"ABC",r),QString());
        QCOMPARE(r.wire,QByteArray::fromHex("500000ffff0300 1000 1000 0114 0000 1a0000 b4 0200 41424300"));
        QCOMPARE(Plc::prepareMc(tag,"CDAB",false,{},r),QString());
        QCOMPARE(Plc::decodeMc(r,QByteArray::fromHex("d00000ffff0300 0600 0000 41424300"),value),QString());
        QCOMPARE(value,"ABC");
        QCOMPARE(Values::format(r,QByteArray::fromHex("42410043")),value);

        const QVariantMap point{{"address","Y1F"},{"kind","Bool"}};
        QCOMPARE(Plc::prepareMc(point,"CDAB",true,"ON",r),QString());
        QCOMPARE(r.wire,QByteArray::fromHex("500000ffff0300 0d00 1000 0114 0100 1f0000 9d 0100 10"));
        QCOMPARE(Plc::prepareMc(point,"CDAB",true,"0",r),QString());
        QCOMPARE(r.wire,QByteArray::fromHex("500000ffff0300 0d00 1000 0114 0100 1f0000 9d 0100 00"));
        QCOMPARE(Plc::prepareMc({{"address","X10"},{"kind","Bool"}},"CDAB",false,{},r),QString());
        QCOMPARE(r.wire,QByteArray::fromHex("500000ffff0300 0c00 1000 0104 0100 100000 9c 0100"));
        QCOMPARE(Plc::decodeMc(r,QByteArray::fromHex("d00000ffff0300 0300 0000 10"),value),QString());
        QCOMPARE(value,"ON");
        QCOMPARE(Plc::decodeMc(r,QByteArray::fromHex("d00000ffff0300 0300 0000 00"),value),QString());
        QCOMPARE(value,"OFF");
        for (const auto *hex:{"d000","d00000ffff0301 0300 0000 10","d00000ffff0300 0300 0000",
                              "d00000ffff0300 0300 0000 01","d00000ffff0300 0300 0000 11"})
            QVERIFY(!Plc::decodeMc(r,QByteArray::fromHex(hex),value).isEmpty());
        QVERIFY(Plc::decodeMc(r,QByteArray::fromHex("d00000ffff0300 0b00 51c0 00ffff0300 0104 0100"),value).contains("C051"));
    }

    void mcRangeAndTypeChecks()
    {
        Plc::Request r;
        for (const auto *address:{"X00","SM1","D2","M2.1","M-1","M1F","Y1000000"})
            QVERIFY(!Plc::prepareMc({{"address",address},{"kind","Bool"}},"CDAB",true,"1",r).isEmpty());
        for (const auto *address:{"D16777215","ZRFFFFFF","D16777216","SD2","B1A","D1.0","M0","R0x2","QQ1"})
            QVERIFY(!Plc::prepareMc({{"address",address},{"kind","Int32"}},"CDAB",true,"123",r).isEmpty());
        QVERIFY(!Plc::prepareMc({{"address","D0"},{"kind","Hex"},{"byteLength",1921}},"CDAB",false,{},r).isEmpty());
        QCOMPARE(Plc::prepareMc({{"address","R0"},{"kind","Hex"},{"byteLength",1920}},"CDAB",false,{},r),QString());
        QVERIFY(r.wire.endsWith(QByteArray::fromHex("af c003")));
        QCOMPARE(Plc::prepareMc({{"address","zr123abc"},{"kind","UInt16"}},"CDAB",false,{},r),QString());
        QVERIFY(r.wire.endsWith(QByteArray::fromHex("bc3a12 b0 0100")));
        QVERIFY(!Plc::prepareMc({{"address","D100"},{"kind","UInt16"}},"CDAB",true,"65536",r).isEmpty());
        QVERIFY(!Plc::prepareMc({{"address","M10"},{"kind","Bool"}},"CDAB",true,"YES",r).isEmpty());
    }

    void mcUnsolicitedFragmentClosesLink()
    {
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost));
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        runtime.connectDevice("mc",{{"protocol","mitsubishi-mc"},{"autoReconnect",false},
            {"endpoint",QString("127.0.0.1:%1").arg(server.serverPort())}});
        QTRY_VERIFY(server.hasPendingConnections());
        QTRY_COMPARE(states.last()[1].toString(),"online");
        auto *peer=server.nextPendingConnection();
        peer->write(QByteArray::fromHex("d000"));
        QTRY_COMPARE(states.last()[1].toString(),"error");
        QTRY_COMPARE(peer->state(),QAbstractSocket::UnconnectedState);
    }

    void mcTcpLoopback()
    {
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost,0));
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        QSignalSpy results(&runtime,&WorkbenchRuntime::variableResult);
        runtime.connectDevice("mc",{{"protocol","mitsubishi-mc"},{"autoReconnect",false},{"timeoutMs",1000},
            {"endpoint","127.0.0.1:"+QString::number(server.serverPort())}});
        QTRY_VERIFY(server.hasPendingConnections());
        QTRY_VERIFY(!states.isEmpty() && states.last()[1].toString()=="online");
        auto *peer=server.nextPendingConnection();
        const QVariantMap point{{"address","M10"},{"kind","Bool"}};
        runtime.readVariable("mc","size",{{"address","D100"},{"kind","Int32"},{"decimals",1}});
        runtime.writeVariable("mc","trigger",point,"ON");
        QTRY_COMPARE(peer->bytesAvailable(),21);
        QCOMPARE(peer->readAll(),QByteArray::fromHex("500000ffff0300 0c00 1000 0104 0000 640000 a8 0200"));
        peer->write(QByteArray::fromHex("d00000ffff0300 0600 0000 40"));
        peer->flush();
        QTest::qWait(15);
        QCOMPARE(results.size(),0);
        peer->write(QByteArray::fromHex("060000"));
        QTRY_COMPARE(results.size(),1);
        QCOMPARE(results.first()[4].toString(),QString());
        QCOMPARE(results.first()[3].toString(),"160.0");
        QTRY_COMPARE(peer->bytesAvailable(),22);
        QCOMPARE(peer->readAll(),QByteArray::fromHex("500000ffff0300 0d00 1000 0114 0100 0a0000 90 0100 10"));
        peer->write(QByteArray::fromHex("d00000ffff0300 0200 0000"));
        QTRY_COMPARE(results.size(),2);
        QCOMPARE(results.last()[4].toString(),QString());
        QCOMPARE(results.last()[3].toString(),"ON");
        runtime.readVariable("mc","invalid",point);
        QTRY_COMPARE(peer->bytesAvailable(),21);
        peer->readAll();
        peer->write(QByteArray::fromHex("d00000ffff0300 0b00 51c0 00ffff0300 0104 0100"));
        QTRY_COMPARE(results.size(),3);
        QVERIFY(results.last()[4].toString().contains("C051"));
        QVERIFY(results.last()[3].toString().isEmpty());

        // 3E has no transaction ID. A missing reply must retire the socket
        // and discard the queued write, not let a late response satisfy it.
        runtime.readVariable("mc","timeout",point);
        runtime.writeVariable("mc","queued",point,"ON");
        QTRY_COMPARE(peer->bytesAvailable(),21);
        peer->readAll();
        QTRY_COMPARE(results.size(),5);
        QCOMPARE(results.at(3)[1].toString(),"timeout");
        QVERIFY(results.at(3)[4].toString().contains("超时"));
        QCOMPARE(results.at(4)[1].toString(),"queued");
        QVERIFY(!results.at(4)[4].toString().isEmpty());
        QTRY_COMPARE(peer->state(),QAbstractSocket::UnconnectedState);
        QCOMPARE(peer->bytesAvailable(),0);
    }

// Included in RuntimeTests. Use independent wire vectors, not a codec echo.
    void finsVectors()
    {
        QCOMPARE(Plc::finsConnect(),QByteArray::fromHex("46494e53 0000000c 00000000 00000000 00000000"));
        quint8 client=0,server=0;
        const auto handshake=QByteArray::fromHex("46494e53 00000010 00000001 00000000 000000ef 00000011");
        QCOMPARE(Plc::finsConfirm(handshake,client,server),QString());
        QCOMPARE(client,239);
        QCOMPARE(server,17);
        for (const auto &packet:QList<QByteArray>{handshake.chopped(1),
                QByteArray::fromHex("46494e53 00000010 00000001 00000025 00000000 00000011"),
                QByteArray::fromHex("46494e53 00000010 00000001 00000000 000001ef 00000011"),
                QByteArray::fromHex("46494e53 00000010 00000001 00000000 00000011 00000011")})
            QVERIFY(!Plc::finsConfirm(packet,client,server).isEmpty());

        Plc::Request request;
        const QVariantMap row{{"kind","UInt32"},{"address","D100"}};
        QCOMPARE(Plc::prepareFins(row,"CDAB",false,{},request),QString());
        QCOMPARE(Plc::finsWire(request,client,server,42),QByteArray::fromHex(
            "46494e53 0000001a 00000002 00000000 800002 001100 00ef00 2a 0101 82 006400 0002"));
        const auto reply=QByteArray::fromHex(
            "46494e53 0000001a 00000002 00000000 c00002 00ef00 001100 2a 0101 0000 56781234");
        QString value;
        QCOMPARE(Plc::decodeFins(request,reply,client,server,42,value),QString());
        QCOMPARE(value,"305419896");
        for (int i:{0,7,11,15,16,20,23,25,27,29}) {
            auto bad=reply;
            bad[i]=char(bad.at(i)^(i==16 ? 0x40 : 1));
            QVERIFY(!Plc::decodeFins(request,bad,client,server,42,value).isEmpty());
        }
        const auto error=QByteArray::fromHex("46494e53 00000016 00000002 00000000 c00002 00ef00 001100 2a 0101 1103");
        QVERIFY(Plc::decodeFins(request,error,client,server,42,value).contains("1103"));
        QCOMPARE(Plc::prepareFins(row,"CDAB",true,"305419896",request),QString());
        QCOMPARE(Plc::finsWire(request,client,server,43),QByteArray::fromHex(
            "46494e53 0000001e 00000002 00000000 800002 001100 00ef00 2b 0102 82 006400 0002 56781234"));
        const auto ack=QByteArray::fromHex("46494e53 00000016 00000002 00000000 c00002 00ef00 001100 2b 0102 0000");
        QCOMPARE(Plc::decodeFins(request,ack,client,server,43,value),QString());
        QCOMPARE(value,"305419896");
    }

    void finsAreasAndBounds()
    {
        Plc::Request r;
        const auto prepare=[&](QString address,QString kind,bool write=false,int length=2){
            return Plc::prepareFins({{"address",address},{"kind",kind},{"byteLength",length}},"CDAB",write,"1",r);
        };
        const QList<QPair<QString,int>> areas{{"D",2},{"CIO",0x30},{"W",0x31},{"H",0x32},{"A",0x33}};
        for (const auto &[prefix,code]:areas) {
            QCOMPARE(prepare(prefix+"10","UInt16"),QString());
            QCOMPARE(quint8(r.wire.at(2)),code+128);
            QCOMPARE(r.bitIndex,-1);
            QCOMPARE(prepare(prefix.toLower()+"10.15","Bool"),QString());
            QCOMPARE(quint8(r.wire.at(2)),code);
            QCOMPARE(r.blockPrefix,prefix);
            QCOMPARE(r.byteOffset,20);
            QCOMPARE(r.bitIndex,15);
        }
        QVERIFY(!prepare("D100","Bool").isEmpty());
        QVERIFY(!prepare("D100.01","UInt16").isEmpty());
        QVERIFY(!prepare("D100.16","Bool").isEmpty());
        QVERIFY(!prepare("D32767","UInt32").isEmpty());
        QVERIFY(!prepare("W512","UInt16").isEmpty());
        QVERIFY(!prepare("CIO6144","Int16").isEmpty());
        QVERIFY(!prepare("A447.0","Bool",true).isEmpty());
        QCOMPARE(prepare("A448.00","Bool",true),QString());
        QCOMPARE(r.wire,QByteArray::fromHex("0102 33 01c000 0001 01"));
        QCOMPARE(prepare("D10.00","Bool"),QString());
        QString value;
        const auto badBit=QByteArray::fromHex("46494e53 00000017 00000002 00000000 c00002 00ef00 001100 00 0101 0000 02");
        QVERIFY(!Plc::decodeFins(r,badBit,239,17,0,value).isEmpty());
        const auto noBit=QByteArray::fromHex("46494e53 00000016 00000002 00000000 c00002 00ef00 001100 00 0101 0000");
        QVERIFY(!Plc::decodeFins(r,noBit,239,17,0,value).isEmpty());
        QCOMPARE(prepare("D0","Hex",false,1998),QString());
        QVERIFY(!prepare("D0","Hex",false,1999).isEmpty());
        QCOMPARE(prepare("D0","String",true,1994),QString());
        QVERIFY(!prepare("D0","String",true,1995).isEmpty());
    }

    void finsTcpRoundTrip()
    {
        QTcpServer listener;
        QVERIFY(listener.listen(QHostAddress::LocalHost));
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        QSignalSpy results(&runtime,&WorkbenchRuntime::variableResult);
        runtime.connectDevice("fins",{{"protocol","omron-fins"},{"autoReconnect",false},
            {"endpoint",QString("127.0.0.1:%1").arg(listener.serverPort())}});
        QTRY_VERIFY(listener.hasPendingConnections());
        auto peer=listener.nextPendingConnection();
        QTRY_COMPARE(peer->bytesAvailable(),20);
        QCOMPARE(peer->readAll(),QByteArray::fromHex("46494e53 0000000c 00000000 00000000 00000000"));
        peer->write(QByteArray::fromHex("46494e53 00000010 00000001"));
        peer->flush();
        QTest::qWait(15);
        QVERIFY(!states.isEmpty());
        QVERIFY(states.last()[1].toString()!="online");
        peer->write(QByteArray::fromHex("00000000 000000ef 00000011"));
        QTRY_COMPARE(states.last()[1].toString(),"online");

        const QVariantMap row{{"address","CIO10.15"},{"kind","Bool"},{"access","RW"}};
        runtime.writeVariable("fins","bit",row,"ON");
        QTRY_COMPARE(peer->bytesAvailable(),35);
        const auto write=peer->readAll();
        auto expected=QByteArray::fromHex(
            "46494e53 0000001b 00000002 00000000 800002 001100 00ef00 00 0102 30 000a0f 0001 01");
        expected[25]=write.at(25);
        QCOMPARE(write,expected);
        auto ack=QByteArray::fromHex("46494e53 00000016 00000002 00000000 c00002 00ef00 001100 00 0102 0000");
        ack[25]=write.at(25);
        // An Ethernet unit may send a connection confirmation at any time.
        // It neither acknowledges the write nor closes the session.
        const auto keepalive=QByteArray::fromHex("46494e53 00000008 00000006 00000000");
        peer->write(keepalive+ack+keepalive);
        QTRY_COMPARE(results.size(),1);
        QCOMPARE(results.last()[4].toString(),QString());
        QCOMPARE(results.last()[3].toString(),"ON");

        runtime.readVariable("fins","bit",row);
        QTRY_COMPARE(peer->bytesAvailable(),34);
        const auto read=peer->readAll();
        QVERIFY(read.at(25)!=write.at(25));
        QCOMPARE(read.mid(26),QByteArray::fromHex("0101 30 000a0f 0001"));
        auto data=QByteArray::fromHex("46494e53 00000017 00000002 00000000 c00002 00ef00 001100 00 0101 0000 01");
        data[25]=read.at(25);
        peer->write(QByteArray::fromHex("46494e53 00000008 00000006 00000000")+data);
        QTRY_COMPARE(results.size(),2);
        QCOMPARE(results.last()[4].toString(),QString());
        QCOMPARE(results.last()[3].toString(),"ON");
    }

    void opcUaNodeRoundTrip()
    {
        // Bind the fixture to loopback only, on a fresh ephemeral port.
        QTcpServer reserve;
        QVERIFY(reserve.listen(QHostAddress::LocalHost));
        const auto port=reserve.serverPort();
        const auto url=QByteArray("opc.tcp://127.0.0.1:")+QByteArray::number(port)+"/UA/Line";
        reserve.close();
        UA_ServerConfig config{};
        QCOMPARE(UA_ServerConfig_setMinimal(&config,port,nullptr),UA_STATUSCODE_GOOD);
        QCOMPARE(config.serverUrlsSize,size_t(1));
        UA_String_clear(&config.serverUrls[0]);
        config.serverUrls[0]=UA_STRING_ALLOC(url.constData());
        UA_Server *server=UA_Server_newWithConfig(&config);
        QVERIFY(server);
        auto cleanup=qScopeGuard([&]{ UA_Server_run_shutdown(server); UA_Server_delete(server); });
        const auto add=[&](UA_NodeId id,const char *name,void *value,int type) {
            UA_VariableAttributes attr=UA_VariableAttributes_default;
            attr.accessLevel=UA_ACCESSLEVELMASK_READ | UA_ACCESSLEVELMASK_WRITE;
            attr.dataType=UA_TYPES[type].typeId;
            attr.displayName=UA_LOCALIZEDTEXT_ALLOC("en-US",name);
            const auto browse=UA_QUALIFIEDNAME_ALLOC(1,name);
            UA_Variant_setScalar(&attr.value,value,&UA_TYPES[type]);
            const auto status=UA_Server_addVariableNode(server,id,UA_NODEID_NUMERIC(0,UA_NS0ID_OBJECTSFOLDER),
                UA_NODEID_NUMERIC(0,UA_NS0ID_ORGANIZES),browse,
                UA_NODEID_NUMERIC(0,UA_NS0ID_BASEDATAVARIABLETYPE),attr,nullptr,nullptr);
            UA_LocalizedText_clear(&attr.displayName);
            auto owned=browse; UA_QualifiedName_clear(&owned);
            UA_NodeId_clear(&id);
            return status;
        };
        UA_Int32 width=1632;
        UA_String text=UA_STRING_ALLOC("ABC");
        UA_Boolean flag=false;
        UA_UInt64 counter=18446744073709551615ULL;
        UA_Double speed=1.125;
        QCOMPARE(add(UA_NODEID_STRING_ALLOC(1,"Width"),"Width",&width,UA_TYPES_INT32),UA_STATUSCODE_GOOD);
        QCOMPARE(add(UA_NODEID_NUMERIC(1,1001),"Barcode",&text,UA_TYPES_STRING),UA_STATUSCODE_GOOD);
        QCOMPARE(add(UA_NODEID_NUMERIC(1,1002),"Flag",&flag,UA_TYPES_BOOLEAN),UA_STATUSCODE_GOOD);
        QCOMPARE(add(UA_NODEID_NUMERIC(1,1003),"Counter",&counter,UA_TYPES_UINT64),UA_STATUSCODE_GOOD);
        QCOMPARE(add(UA_NODEID_NUMERIC(1,1004),"Speed",&speed,UA_TYPES_DOUBLE),UA_STATUSCODE_GOOD);
        QCOMPARE(add(UA_NODEID_NUMERIC(1,1005),"Frame",&text,UA_TYPES_BYTESTRING),UA_STATUSCODE_GOOD);
        UA_String_clear(&text);
        QCOMPARE(UA_Server_run_startup(server),UA_STATUSCODE_GOOD);
        QTimer loop;
        connect(&loop,&QTimer::timeout,&loop,[server]{UA_Server_run_iterate(server,false);});
        loop.start(2);

        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        QSignalSpy results(&runtime,&WorkbenchRuntime::variableResult);
        QSignalSpy raw(&runtime,&WorkbenchRuntime::rawStateChanged);
        const QVariantMap device{{"protocol","opc-ua"},{"endpoint",QString::fromLatin1(url)},{"autoReconnect",false}};
        runtime.connectDevice("ua",device);
        QTRY_VERIFY_WITH_TIMEOUT(states.size()>=2,4500);
        QCOMPARE(states.last()[1].toString(),"online");
        runtime.startRaw("ua","raw",{});
        QTRY_COMPARE(raw.size(),1);
        QVERIFY(!raw.last()[2].toBool());
        const auto test=[&](QString address,QString kind,QString initial,QString write,QString expected,int decimals=0){
            const QVariantMap row{{"address",address},{"kind",kind},{"decimals",decimals},{"byteLength",kind=="Hex"?3:64}};
            results.clear();
            runtime.readVariable("ua","r",row);
            runtime.writeVariable("ua","w",row,write);
            runtime.readVariable("ua","confirm",row);
            QTRY_COMPARE_WITH_TIMEOUT(results.size(),3,4000);
            for(const auto &r:std::as_const(results)) QVERIFY2(r[4].toString().isEmpty(),qPrintable(r[4].toString()));
            QCOMPARE(results.at(0)[3].toString(),initial);
            QCOMPARE(results.at(1)[3].toString(),expected);
            QCOMPARE(results.at(2)[3].toString(),expected);
        };
        test("ns=1;s=Width","Int32","163.2","-42.1","-42.1",1);
        test("ns=1;i=1001","String","ABC","条码-0001","条码-0001");
        test("ns=1;i=1002","Bool","OFF","1","ON");
        test("ns=1;i=1003","UInt64","18446744073709551615","9007199254740993","9007199254740993");
        test("ns=1;i=1004","Double","1.125","-2.25","-2.25");
        test("ns=1;i=1005","Hex","41 42 43","FF 00 23","FF 00 23");
        results.clear();
        runtime.readVariable("ua","bad",{{"address","ns=65536;i=4"},{"kind","Bool"}});
        runtime.readVariable("ua","missing",{{"address","ns=1;s=missing"},{"kind","Int32"}});
        runtime.readVariable("ua","wrongType",{{"address","ns=1;s=Width"},{"kind","Double"}});
        runtime.writeVariable("ua","wrongTypeWrite",{{"address","ns=1;s=Width"},{"kind","Double"}},"23");
        runtime.readVariable("ua","check",{{"address","ns=1;s=Width"},{"kind","Int32"}});
        QTRY_COMPARE(results.size(),5);
        for(int i=0;i<4;++i) QVERIFY(!results[i][4].toString().isEmpty());
        QCOMPARE(results.last()[3].toString(),"-421");
        runtime.disconnectDevice("ua");
        QTRY_COMPARE(states.last()[1].toString(),"offline");
        auto retry=device;
        retry["autoReconnect"]=true;
        retry["reconnectMs"]=300;
        retry["timeoutMs"]=1000;
        runtime.connectDevice("ua",retry);
        QTRY_COMPARE(states.last()[1].toString(),"online");
        // A silent, idle peer must not keep the device online indefinitely.
        loop.stop();
        QTRY_COMPARE_WITH_TIMEOUT(states.last()[1].toString(),"reconnecting",8500);
        loop.start(2);
        QTRY_COMPARE_WITH_TIMEOUT(states.last()[1].toString(),"online",4000);
        runtime.readVariable("ua","post-reconnect",{{"address","ns=1;s=Width"},{"kind","Int32"}});
        QTRY_COMPARE(results.size(),6);
        QCOMPARE(results.last()[3].toString(),"-421");
        runtime.disconnectDevice("ua");
        QTRY_COMPARE(states.last()[1].toString(),"offline");
    }

    void qualifiedWriteStillResetsPulse()
    {
        QTemporaryDir dir;
        FieldScheduler scheduler;
        scheduler.guard.open(dir.filePath("pulse.json"));
        scheduler.guard.route("ua",{{"protocol","opc-ua"},{"endpoint","localhost:4840"}});
        QSignalSpy writes(&scheduler,&FieldScheduler::writeRequested);
        QSignalSpy results(&scheduler,&FieldScheduler::variableResult);
        const QVariantMap row{{"address","ns=2;i=42"},{"kind","UInt16"}};
        scheduler.pulse("ua","pulse-ticket",row,"20",30);
        QCOMPARE(writes.size(),1);
        scheduler.complete("ua",writes.first()[1].toString(),"write",{},"OPC UA 已接受写入，需核对实际值 · GoodClamped");
        QTRY_COMPARE(writes.size(),2);
        QCOMPARE(writes.last()[3].toString(),"0");
        scheduler.complete("ua",writes.last()[1].toString(),"write","0",{});
        QCOMPARE(results.size(),1);
        QVERIFY(results.first()[4].toString().contains("GoodClamped"));
        QVERIFY(!scheduler.guard.blocked("ua",row).isEmpty());
        scheduler.guard.observe("ua",row,"0");
        QVERIFY(scheduler.guard.blocked("ua",row).isEmpty());
    }

    void opcUaRejectsInvalidConfiguration()
    {
        WorkbenchRuntime runtime;
        QSignalSpy states(&runtime,&WorkbenchRuntime::deviceStateChanged);
        runtime.connectDevice("ua",{{"protocol","opc-ua"},{"endpoint","opc.tcp://user:pass@127.0.0.1:4840"}});
        QTRY_VERIFY(states.size()>=2);
        QCOMPARE(states.last()[1].toString(),"error");
        for(const auto &addr:QStringList{"", "D100","i=0","ns=3;i=-1","ns=1;s=","ns=2;i=4294967296"}) {
            Plc::Request point;
            QVERIFY(!OpcUaClient::prepare({{"address",addr},{"kind","Bool"}},false,{},point).isEmpty());
        }
    }
};
QTEST_GUILESS_MAIN(ProtocolTests)
#include "protocol_tests.moc"
