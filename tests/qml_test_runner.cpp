#include <QQmlEngine>
#include <QLocalSocket>
#include <QProcess>
#include <QTimer>
#include <QFile>
#include <QCryptographicHash>
#include <QQmlContext>
#include <QTemporaryDir>
#include "accountsession.h"
#include <QQuickStyle>
#include <QtQml/qqml.h>
#include <QtQuickTest>

#include "fieldscheduler.h"
#include "fieldservice.h"
#include "stationcommands.h"
#include <QTcpServer>
#include "../src/studio/studiotypes.h"
#include "logbuffermodel.h"
#include "variabletablemodel.h"

class QmlTestSetup final : public QObject
{
    Q_OBJECT
    QTemporaryDir data;
public:
    Q_INVOKABLE bool useCodeStub() {
        const auto base=data.filePath("Programs/Microsoft VS Code");
        return data.isValid() && QDir().mkpath(base+"/resources/app/out")
            && QFile::copy(QCoreApplication::applicationDirPath()+"/workbench_code_stub.exe",base+"/Code.exe")
            && write(base+"/resources/app/out/cli.js","")
            && qputenv("LOCALAPPDATA",data.path().toLocal8Bit())
            && qEnvironmentVariable("LOCALAPPDATA")==data.path();
    }
    Q_INVOKABLE QObject *createFieldService() { return new FieldService(this); }
    Q_INVOKABLE QStringList loopbackEndpoints() {
        QTcpServer scanner, plc;
        if (!scanner.listen(QHostAddress::LocalHost) || !plc.listen(QHostAddress::LocalHost)) return {};
        return {QStringLiteral("127.0.0.1:%1").arg(scanner.serverPort()),
                QStringLiteral("127.0.0.1:%1").arg(plc.serverPort())};
    }
    Q_INVOKABLE QStringList widthEndpoints() {
        QTcpServer servers[3];
        QStringList endpoints;
        for (auto &server:servers) {
            if (!server.listen(QHostAddress::LocalHost)) return {};
            endpoints.append(QStringLiteral("127.0.0.1:%1").arg(server.serverPort()));
        }
        return endpoints;
    }
    Q_INVOKABLE bool rename(const QString &from,const QString &to) {
        return QDir().rename(from,to);
    }
    Q_INVOKABLE bool write(const QString &path,const QString &text) {
        QFile f(path);
        return f.open(QFile::WriteOnly|QFile::Truncate) && f.write(text.toUtf8())==text.toUtf8().size();
    }
    Q_INVOKABLE QString read(const QString &path) {
        QFile f(path);
        return f.open(QFile::ReadOnly)?QString::fromUtf8(f.readAll()):QString();
    }
    // This test fixture stands in for the IDE. The application never runs MSBuild.
    Q_INVOKABLE QString generate(const QString &root,const QString &id,const QString &configuration="Debug") {
        QProcess ide;
        ide.setProcessChannelMode(QProcess::MergedChannels);
        ide.setWorkingDirectory(root+"/"+id+"/"+id);
        QEventLoop loop;
        connect(&ide,&QProcess::finished,&loop,&QEventLoop::quit);
        QTimer::singleShot(60000,&ide,&QProcess::kill);
        ide.start("dotnet",{"build",id+".csproj","--nologo","-v:q","-c",configuration,"-p:NuGetAudit=false"});
        if (!ide.waitForStarted()) return ide.errorString();
        if (ide.state()!=QProcess::NotRunning) loop.exec(QEventLoop::ExcludeUserInputEvents);
        if (ide.exitStatus()==QProcess::NormalExit && ide.exitCode()==0) return {};
        return "MSBuild: "+QString::fromUtf8(ide.readAll());
    }
    Q_INVOKABLE QString ask(const QString &root,const QString &json) {
        QLocalSocket socket;
        socket.connectToServer("CommunicationWorkbench-"+QCryptographicHash::hash(root.toUtf8(),QCryptographicHash::Sha256).toHex().left(24));
        if(!socket.waitForConnected(1000))return {};
        socket.write(json.toUtf8()+"\n");
        socket.flush();
        QElapsedTimer timer;
        timer.start();
        while(!socket.canReadLine() && timer.elapsed()<2000) QCoreApplication::processEvents();
        return QString::fromUtf8(socket.readAll());
    }
public slots:
    void applicationAvailable()
    {
        QQuickStyle::setStyle(QStringLiteral("Basic"));
        registerStudioTypes();
        qmlRegisterType<FieldScheduler>("Workbench.Test", 1, 0, "FieldScheduler");
        qmlRegisterType<StationCommands>("Workbench.Models", 1, 0, "StationCommands");
        qmlRegisterType<VariableTableModel>("Workbench.Models", 1, 0, "VariableTableModel");
        qmlRegisterType<VariableFilterProxy>("Workbench.Models", 1, 0, "VariableFilterProxy");
        qmlRegisterType<LogBufferModel>("Workbench.Models", 1, 0, "LogBufferModel");
        qmlRegisterType<LogFilterProxy>("Workbench.Models", 1, 0, "LogFilterProxy");
    }
    void qmlEngineAvailable(QQmlEngine *engine)
    {
        if(!data.isValid())qFatal("No test directory");
        engine->rootContext()->setContextProperty("isolatedAccounts",new AccountSession(data.filePath("accounts.json"),engine));
        engine->rootContext()->setContextProperty("testDisk",this);
        engine->addImportPath(QStringLiteral(WORKBENCH_QML_DIR));
    }
};

QUICK_TEST_MAIN_WITH_SETUP(workbench_qml_tests, QmlTestSetup)
#include "qml_test_runner.moc"
