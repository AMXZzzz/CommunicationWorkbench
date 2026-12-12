#include "simulator.h"
#include "variabletablemodel.h"
#ifdef USE_FIELD_SERVICE
#include "fieldservice.h"
using Runtime = FieldService;
#else
#include "workbenchruntime.h"
using Runtime = WorkbenchRuntime;
#endif
#include <QGuiApplication>
#include <QJsonDocument>
#include <QJsonObject>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QFile>
#include <QThread>
#include <QTimer>
#include <memory>

class Driver final : public QObject {
    Q_OBJECT
public:
    QJsonObject result;
    QJsonArray pauses;
    double ack=-1, start=-1;
    bool finished=false;
    Q_INVOKABLE double now() const {return trace.now();}
    Q_INVOKABLE void pause(int ms){
        const double t=now();
        QThread::msleep(ms);
        pauses.append(QJsonArray{t,now()});
    }
    Q_INVOKABLE void pulseConfirmed(int stall) {
        ack=now();
        if(stall)QTimer::singleShot(15,Qt::PreciseTimer,this,[this,stall]{pause(stall);});
    }
    Q_INVOKABLE void recordFor(int duration,int stall) {
        start=now();
        if(stall) for(int due=350;due+stall<duration;due+=1000)
            QTimer::singleShot(due,Qt::PreciseTimer,this,[this,stall]{pause(stall);});
        QTimer::singleShot(duration,Qt::PreciseTimer,this,&Driver::endWindow);
    }
    Q_INVOKABLE void finish(const QString &json){
        if(finished)return;
        finished=true;
        result=QJsonDocument::fromJson(json.toUtf8()).object();
        result["endMs"]=now();
        QTimer::singleShot(0,qApp,&QCoreApplication::quit);
    }
signals:
    void endWindow();
};

int main(int argc,char **argv) {
    qputenv("QT_QPA_PLATFORM","offscreen");
    qputenv("QT_QUICK_BACKEND","software");
    QGuiApplication app(argc,argv);
    const auto args=app.arguments();
    if(args.size()!=9)qFatal("usage: program mode protocol stations pointsPerStation period stall duration path");
    const int duration=args[7].toInt();
    trace.scenario=args[1];trace.protocol=args[2];
    qmlRegisterType<VariableTableModel>("Workbench.Models",1,0,"VariableTableModel");
    qmlRegisterType<VariableFilterProxy>("Workbench.Models",1,0,"VariableFilterProxy");
    const QVariantMap options{{"mode",args[1]},{"protocol",args[2]},{"stations",args[3].toInt()},
        {"points",args[4].toInt()},{"period",args[5].toInt()},{"stall",args[6].toInt()},{"duration",duration}};
    trace.clock.start();
    Driver driver;
    {
        Runtime runtime;
        QQmlEngine engine;
        engine.addImportPath(QString::fromUtf8(QML_ROOT));
        engine.rootContext()->setContextProperty("backend",&runtime);
        engine.rootContext()->setContextProperty("runner",&driver);
        engine.rootContext()->setContextProperty("options",options);
        QQmlComponent scene(&engine,QUrl::fromLocalFile(QString::fromUtf8(TEST_QML)));
        std::unique_ptr<QObject> root(scene.create());
        if(!root){qCritical().noquote()<<scene.errorString();return 2;}
        QTimer::singleShot(duration+5000,&app,[&]{
            driver.finish(R"({"error":"watchdog"})");
        });
        app.exec();
    }
    QJsonObject out=driver.result;
    out["variant"]=QString::fromLatin1(VARIANT);
    out["qt"]=qVersion();
    out["options"]=QJsonObject::fromVariantMap(options);
    out["events"]=trace.events;
    out["received"]=trace.received;
    out["ackMs"]=driver.ack;
    out["startMs"]=driver.start;
    out["stalls"]=driver.pauses;
    out["portOpens"]=trace.opens;
    out["badFrames"]=trace.badFrames;
    QFile file(args[8]);
    if(!file.open(QIODevice::WriteOnly|QIODevice::Truncate))return 3;
    const auto data=QJsonDocument(out).toJson(QJsonDocument::Compact);
    if(file.write(data)!=data.size())return 4;
    return out.contains("error") || trace.badFrames ? 5 : 0;
}

#include "main.moc"
