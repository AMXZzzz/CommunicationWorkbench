#include <QQmlEngine>
#include <QQuickStyle>
#include <QtQml/qqml.h>
#include <QtQuickTest>

#include "fieldscheduler.h"
#include "logbuffermodel.h"
#include "variabletablemodel.h"

class QmlTestSetup final : public QObject
{
    Q_OBJECT
public slots:
    void applicationAvailable()
    {
        QQuickStyle::setStyle(QStringLiteral("Basic"));
        qmlRegisterType<FieldScheduler>("Workbench.Test", 1, 0, "FieldScheduler");
        qmlRegisterType<VariableTableModel>("Workbench.Models", 1, 0, "VariableTableModel");
        qmlRegisterType<VariableFilterProxy>("Workbench.Models", 1, 0, "VariableFilterProxy");
        qmlRegisterType<LogBufferModel>("Workbench.Models", 1, 0, "LogBufferModel");
        qmlRegisterType<LogFilterProxy>("Workbench.Models", 1, 0, "LogFilterProxy");
    }
    void qmlEngineAvailable(QQmlEngine *engine)
    {
        engine->addImportPath(QStringLiteral(WORKBENCH_QML_DIR));
    }
};

QUICK_TEST_MAIN_WITH_SETUP(workbench_qml_tests, QmlTestSetup)
#include "qml_test_runner.moc"
