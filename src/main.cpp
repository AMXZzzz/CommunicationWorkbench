#include <QApplication>
#include <QCommandLineParser>
#include <QCursor>
#include <QDateTime>
#include <QDir>
#include <QEventLoop>
#include <QFile>
#include <QIcon>
#include <QImage>
#include <QMenu>
#include <QMessageBox>
#include <QQmlApplicationEngine>
#include <QQmlComponent>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QRegularExpression>
#include <QScreen>
#include <QStringList>
#include <QSystemTrayIcon>
#include <QTimer>
#include <QUrl>
#include <QVariantMap>
#include <QtQml/qqml.h>
#include <cstdlib>
#include <memory>

#include "appupdater.h"
#include "studio/studiotypes.h"
#include "logbuffermodel.h"
#include "projectstore.h"
#include "remoteaccess.h"
#include "accountsession.h"
#include "singleinstance.h"
#include "variabletablemodel.h"
#include "wallpapercatalog.h"
#include "fieldservice.h"
#include "stationcommands.h"
#include "workbenchtray.h"
#ifdef Q_OS_WIN
#include "windowframe.h"
#endif

static void registerWorkbenchModels()
{
    qmlRegisterType<StationCommands>("Workbench.Models", 1, 0, "StationCommands");
    qmlRegisterType<VariableTableModel>("Workbench.Models", 1, 0, "VariableTableModel");
    qmlRegisterType<VariableFilterProxy>("Workbench.Models", 1, 0, "VariableFilterProxy");
    qmlRegisterType<LogBufferModel>("Workbench.Models", 1, 0, "LogBufferModel");
    qmlRegisterType<LogFilterProxy>("Workbench.Models", 1, 0, "LogFilterProxy");
}

static void reportFatalStartup(const QString &logDir, const QString &message, bool headless)
{
    qCritical().noquote() << message;
    QDir().mkpath(logDir);
    QFile f(QDir(logDir).filePath(QStringLiteral("startup-error.log")));
    if (f.open(QIODevice::WriteOnly | QIODevice::Append | QIODevice::Text)) {
        const QByteArray line = (QDateTime::currentDateTime().toString(QStringLiteral("yyyy-MM-dd HH:mm:ss.zzz"))
            + QLatin1Char('\t') + message + QLatin1Char('\n')).toUtf8();
        f.write(line);
    }
    if (!headless) {
        QMessageBox::critical(nullptr, QStringLiteral("通讯调试工具 · 启动失败"),
            message + QStringLiteral("\n\n详情已写入：\n") + QDir(logDir).filePath(QStringLiteral("startup-error.log")));
    }
}

int main(int argc, char *argv[])
{
    // The service has no display dependency, window, tray, updater or wallpaper scanner.
    bool serving = false;
    for (int i = 1; i < argc; ++i)
        if (qstrcmp(argv[i], "--serve") == 0) serving = true;
    std::unique_ptr<QCoreApplication> application;
    if (serving) {
        application = std::make_unique<QCoreApplication>(argc,argv);
    } else {
        application = std::make_unique<QApplication>(argc,argv);
        QGuiApplication::setApplicationDisplayName(QStringLiteral("通讯调试工具"));
        QGuiApplication::setWindowIcon(QIcon(QStringLiteral(":/ui/assets/workbench.png")));
        QQuickStyle::setStyle(QStringLiteral("Basic"));
    }
    QCoreApplication::setApplicationName(QStringLiteral("CommunicationWorkbench"));
    registerWorkbenchModels();
    registerStudioTypes(serving);

    QCommandLineParser parser;
    parser.addHelpOption();
    const QCommandLineOption studioOption(QStringLiteral("studio"),
        QStringLiteral("Open the C# workspace in a separate window."));
    parser.addOption(studioOption);
    const QCommandLineOption screenshotOption(QStringLiteral("screenshot"),
        QStringLiteral("Save the rendered window as a PNG, then exit."), QStringLiteral("file"));
    const QCommandLineOption sizeOption(QStringLiteral("size"),
        QStringLiteral("Render the window at WIDTHxHEIGHT."), QStringLiteral("WIDTHxHEIGHT"));
    const QCommandLineOption pageOption(QStringLiteral("page"),
        QStringLiteral("Open mes, lines, devices, variables, templates, log or settings."), QStringLiteral("name"));
    const QCommandLineOption themeOption(QStringLiteral("theme"),
        QStringLiteral("Select a workbench theme by its ID."), QStringLiteral("name"));
    const QCommandLineOption projectOption(QStringLiteral("project"),
        QStringLiteral("Open the field project at the given path."), QStringLiteral("path"));
    const QCommandLineOption serveOption(QStringLiteral("serve"),
        QStringLiteral("Host the configured browser workbench without a desktop window."));
    const QCommandLineOption trayOption(QStringLiteral("tray"),
        QStringLiteral("Start the workbench in the Windows notification area."));
    const QCommandLineOption manualOption(QStringLiteral("manual"),
        QStringLiteral("Open the built-in F1 user manual on startup."));
    parser.addOptions({screenshotOption, sizeOption, pageOption, themeOption, projectOption, serveOption, trayOption, manualOption});
    parser.process(*application);
    if (parser.isSet(serveOption) != serving) return EXIT_FAILURE;
    ProjectStore projectStore(parser.value(projectOption));
    const bool preview = parser.isSet(screenshotOption);

    // Only offline screenshot rendering skips the user-wide field runtime lock.
    std::unique_ptr<SingleInstanceGuard> instanceGuard;
    if (!preview) {
        instanceGuard = std::make_unique<SingleInstanceGuard>();
        if (!instanceGuard->tryAcquire()) {
            if (serving)
                reportFatalStartup(projectStore.logDirectory(), QStringLiteral("当前用户已有运行实例或无法取得运行锁，未启动第二个服务。"), true);
            return EXIT_SUCCESS;
        }
    }

    FieldService runtime(nullptr,preview ? QString() : projectStore.filePath()+".pulse-pending.json");
    AccountSession accounts;
    RemoteAccess remote(projectStore.filePath() + QStringLiteral(".access.json"));
    if (serving && preview) {
        reportFatalStartup(projectStore.logDirectory(), QStringLiteral("--serve cannot capture a window"), true);
        return EXIT_FAILURE;
    }
    QQmlApplicationEngine engine;
    engine.addImportPath(QStringLiteral("qrc:/ui/qml"));
    engine.setInitialProperties({{"runtime",QVariant::fromValue(&runtime)},
                                 {"projectStore",QVariant::fromValue(&projectStore)},
                                 {"transientPreview",preview}});
    engine.load(QUrl(QStringLiteral("qrc:/ui/qml/Workbench/Shell/WorkbenchSession.qml")));
    if (engine.rootObjects().isEmpty()) {
        reportFatalStartup(projectStore.logDirectory(), QStringLiteral("无法创建工程会话"), serving || preview);
        return EXIT_FAILURE;
    }
    auto *workspace = engine.rootObjects().constFirst();
    remote.setBridge(workspace);
    remote.setAccounts(&accounts);
    if (serving) {
        remote.restore();
        if (!remote.isListening()) {
            reportFatalStartup(projectStore.logDirectory(), QStringLiteral("无头浏览器服务未能启动：") + remote.status(), true);
            return EXIT_FAILURE;
        }
        if (!QMetaObject::invokeMethod(workspace,"openProject")) return EXIT_FAILURE;
        return application->exec();
    }

    AppUpdater updater(projectStore.preferencesPath());
    WallpaperCatalog wallpapers(QCoreApplication::applicationDirPath());
    if ((preview || parser.value(themeOption).startsWith(QLatin1String("local:"))) && !wallpapers.ready()) {
        QEventLoop initialScan;
        QObject::connect(&wallpapers, &WallpaperCatalog::initialScanFinished, &initialScan, &QEventLoop::quit);
        initialScan.exec();
    }
    QVariantMap initial;
    initial.insert("accessGate",QVariant::fromValue(&accounts));
    initial.insert(QStringLiteral("wallpaperCatalog"), QVariant::fromValue(&wallpapers));
    initial.insert(QStringLiteral("remoteAccess"), QVariant::fromValue(&remote));
    initial.insert(QStringLiteral("appUpdater"), QVariant::fromValue(&updater));
    initial.insert(QStringLiteral("runtime"), QVariant::fromValue(&runtime));
    initial.insert(QStringLiteral("projectStore"), QVariant::fromValue(&projectStore));
    initial.insert(QStringLiteral("transientPreview"), parser.isSet(screenshotOption));
    initial.insert(QStringLiteral("openManualOnStart"), parser.isSet(manualOption));
    initial.insert(QStringLiteral("explicitTheme"), parser.isSet(themeOption));
    initial.insert(QStringLiteral("trayAvailable"), !preview && QSystemTrayIcon::isSystemTrayAvailable());
    initial.insert(QStringLiteral("visible"), false);

    if (parser.isSet(pageOption)) {
        const QStringList pages = {QStringLiteral("mes"), QStringLiteral("lines"), QStringLiteral("devices"),
            QStringLiteral("variables"), QStringLiteral("templates"), QStringLiteral("log"), QStringLiteral("settings")};
        const QString page = parser.value(pageOption);
        if (!pages.contains(page)) {
            qCritical() << "Unknown page:" << page;
            return EXIT_FAILURE;
        }
        initial.insert(QStringLiteral("section"), page);
    }
    if (parser.isSet(themeOption)) {
        const QString theme = parser.value(themeOption);
        QStringList themes{QStringLiteral("dark"), QStringLiteral("light"), QStringLiteral("frost"), QStringLiteral("graphite"),
            QStringLiteral("paper"), QStringLiteral("iris"), QStringLiteral("vs2026"), QStringLiteral("blueprint"),
            QStringLiteral("terminal"), QStringLiteral("e-ink"), QStringLiteral("bauhaus"), QStringLiteral("art-deco"),
            QStringLiteral("tokyo-night"), QStringLiteral("catppuccin"), QStringLiteral("emerald-ops"),
            QStringLiteral("amber-crt"), QStringLiteral("crimson-forge"), QStringLiteral("nord-day"),
            QStringLiteral("sage-lab"), QStringLiteral("sand-studio"),
            QStringLiteral("blue-collage"), QStringLiteral("sakura-station"), QStringLiteral("comet-sky"),
            QStringLiteral("street-graffiti"), QStringLiteral("azure-gaze"), QStringLiteral("asuka-shadow"),
            QStringLiteral("ink-newspaper"), QStringLiteral("crimson-katana"), QStringLiteral("violet-slash"),
            QStringLiteral("sky-mirror-train"), QStringLiteral("seaside-bookstore"), QStringLiteral("summer-coastal"),
            QStringLiteral("starry-town")};
        const auto pictures = wallpapers.pictures();
        for (const auto &picture : pictures) themes.append(picture.toMap().value(QStringLiteral("id")).toString());
        if (!themes.contains(theme)) {
            qCritical().noquote() << "Available themes:" << themes.join(QStringLiteral(", "));
            return EXIT_FAILURE;
        }
        initial.insert(QStringLiteral("preferredTheme"), theme);
    }
    if (parser.isSet(sizeOption)) {
        const QRegularExpression sizePattern(QStringLiteral("^([1-9][0-9]*)x([1-9][0-9]*)$"));
        const auto result = sizePattern.match(parser.value(sizeOption));
        if (!result.hasMatch()) {
            qCritical("Expected --size WIDTHxHEIGHT");
            return EXIT_FAILURE;
        }
        initial.insert(QStringLiteral("width"), result.captured(1).toInt());
        initial.insert(QStringLiteral("height"), result.captured(2).toInt());
    }

    updater.installGuard = [workspace] {
        QVariant problem;
        if (!QMetaObject::invokeMethod(workspace,"transitionProblem",Q_RETURN_ARG(QVariant,problem)))
            return QStringLiteral("无法核对现场回执");
        return problem.toString();
    };
    QObject::connect(&updater,&AppUpdater::installationStarted,workspace,[workspace] {
        QMetaObject::invokeMethod(workspace,"beginShutdown");
    });
    initial.insert("workspace",QVariant::fromValue(workspace));
    // Destroy the view before its session. A second engine root would be deleted
    // after the session and invalidate the view's bindings during shutdown.
    QQmlComponent view(&engine, QUrl(QStringLiteral("qrc:/ui/qml/Workbench/Shell/Main.qml")));
    std::unique_ptr<QObject> desktop(view.createWithInitialProperties(initial));
    if (!desktop) {
        qCritical().noquote() << view.errorString();
        reportFatalStartup(projectStore.logDirectory(), QStringLiteral("界面资源加载失败（Main.qml 未能创建主窗口）。"), serving || preview);
        return EXIT_FAILURE;
    }
    auto *window = qobject_cast<QQuickWindow *>(desktop.get());
    if (!window) {
        reportFatalStartup(projectStore.logDirectory(), QStringLiteral("主窗口对象类型无效。"), serving || preview);
        return EXIT_FAILURE;
    }
    if (instanceGuard) {
        QObject::connect(instanceGuard.get(), &SingleInstanceGuard::activateRequested, window, [window] {
            if (window->visibility() == QWindow::Minimized) window->showNormal();
            else window->show();
            window->raise();
            window->requestActivate();
        });
    }

    if (!preview && !parser.isSet(sizeOption)) {
        auto *screen = QGuiApplication::screenAt(QCursor::pos());
        if (!screen) screen = window->screen();
        if (screen) {
            window->setScreen(screen);
            const QRect available = screen->availableGeometry();
            const QSize size = QSize(1440, 900).boundedTo(available.size() - QSize(32, 40))
                                               .expandedTo(window->minimumSize());
            window->resize(size);
            window->setFramePosition(available.topLeft() + QPoint((available.width() - size.width()) / 2,
                                                                  (available.height() - size.height()) / 2));
        }
    }

    if (!preview) remote.restore();
#ifdef Q_OS_WIN
    installWindowFrame(window);
#endif
    QMenu trayMenu;
    QSystemTrayIcon tray;
    const bool haveTray = !preview && QSystemTrayIcon::isSystemTrayAvailable();
    if (haveTray) {
        QGuiApplication::setQuitOnLastWindowClosed(false);
        configureWorkbenchTray(tray, trayMenu, *window, remote);
        tray.show();
    }
    if (!(haveTray && parser.isSet(trayOption))) window->show();

    if (parser.isSet(studioOption)) {
        QMetaObject::invokeMethod(window, "openStudio");
        auto *studio = qobject_cast<QQuickWindow *>(window->property("studioWindow").value<QObject *>());
        if (preview) {
            if (!studio) return EXIT_FAILURE;
            if (parser.isSet(sizeOption)) studio->resize(window->size());
            window = studio;
        }
    }
    if (parser.isSet(screenshotOption)) {
        const QString output = parser.value(screenshotOption);
        QObject::connect(window, &QQuickWindow::frameSwapped, window, [window, output] {
            QTimer::singleShot(150, window, [window, output] {
                QImage image = window->grabWindow();
                if (image.size() != window->size())
                    image = image.scaled(window->size(), Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
                QCoreApplication::exit(!image.isNull() && image.save(output, "PNG") ? EXIT_SUCCESS : EXIT_FAILURE);
            });
        }, Qt::ConnectionType(Qt::SingleShotConnection | Qt::QueuedConnection));
        QTimer::singleShot(10000, application.get(), [] {
            qCritical("The window did not present a frame");
            QCoreApplication::exit(EXIT_FAILURE);
        });
        window->requestUpdate();
    }
    return application->exec();
}
