#include <QQmlEngine>
#include <QQmlContext>
#include <QTemporaryDir>
#include "accountsession.h"
#include <QQuickStyle>
#include <QtQml/qqml.h>
#include <QtQuickTest>

#include "fieldscheduler.h"
#include "../src/studio/csharphighlighter.h"
#include "logbuffermodel.h"
#include "variabletablemodel.h"

class QmlTestSetup final : public QObject
{
    Q_OBJECT
    QTemporaryDir data;
public slots:
    void applicationAvailable()
    {
        QQuickStyle::setStyle(QStringLiteral("Basic"));
        registerStudioTypes();
        qmlRegisterType<FieldScheduler>("Workbench.Test", 1, 0, "FieldScheduler");
        qmlRegisterType<VariableTableModel>("Workbench.Models", 1, 0, "VariableTableModel");
        qmlRegisterType<VariableFilterProxy>("Workbench.Models", 1, 0, "VariableFilterProxy");
        qmlRegisterType<LogBufferModel>("Workbench.Models", 1, 0, "LogBufferModel");
        qmlRegisterType<LogFilterProxy>("Workbench.Models", 1, 0, "LogFilterProxy");
    }
    void qmlEngineAvailable(QQmlEngine *engine)
    {
        if(!data.isValid())qFatal("No test directory");
        engine->rootContext()->setContextProperty("isolatedAccounts",new AccountSession(data.filePath("accounts.json"),engine));
        engine->addImportPath(QStringLiteral(WORKBENCH_QML_DIR));
    }
};

QUICK_TEST_MAIN_WITH_SETUP(workbench_qml_tests, QmlTestSetup)
#include "qml_test_runner.moc"
