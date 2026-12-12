#include "workbenchtray.h"
#include "remoteaccess.h"
#include <QApplication>
#include <QClipboard>
#include <QDesktopServices>
#include <QMenu>
#include <QQuickWindow>
#include <QSystemTrayIcon>
#include <QUrl>
#include <memory>

void configureWorkbenchTray(QSystemTrayIcon &tray, QMenu &menu, QQuickWindow &window, RemoteAccess &remote)
{
    const auto showWindow = [&window] {
        window.setWindowStates(window.windowStates() & ~Qt::WindowMinimized);
        window.show();
        window.raise();
        window.requestActivate();
    };
    menu.addAction(QStringLiteral("打开工作台"), &window, showWindow);
    menu.addAction(QStringLiteral("查看通讯日志"), &window, [&window, showWindow] {
        showWindow();
        QMetaObject::invokeMethod(&window, "showPage", Q_ARG(QVariant, QStringLiteral("log")));
    });
    QAction *open = menu.addAction(QStringLiteral("打开浏览器界面"), &remote, [&remote] {
        const auto urls = remote.addresses();
        if (!urls.isEmpty()) QDesktopServices::openUrl(QUrl(urls.first()));
    });
    QAction *copy = menu.addAction(QStringLiteral("复制访问地址"), &remote, [&remote] {
        const auto urls = remote.addresses();
        if (!urls.isEmpty()) QApplication::clipboard()->setText(urls.first());
    });
    const auto update = [&tray, &remote, open, copy] {
        const auto urls = remote.addresses();
        open->setEnabled(!urls.isEmpty());
        copy->setEnabled(!urls.isEmpty());
        tray.setToolTip(urls.isEmpty() ? QStringLiteral("通讯调试工具") : QStringLiteral("通讯调试工具\n") + urls.first());
    };
    QObject::connect(&remote, &RemoteAccess::changed, &tray, update);
    update();
    menu.addSeparator();
    menu.addAction(QStringLiteral("收起到托盘"), &window, &QWindow::hide);
    menu.addAction(QStringLiteral("退出"), &window, [&window, showWindow] {
        // Bypass the close-choice prompt and go straight to save + quit (surfacing unsavedDialog if needed).
        bool ok = QMetaObject::invokeMethod(&window, "requestRealExit");
        if (!ok) {
            if (window.close()) QCoreApplication::quit();
            else showWindow();
        }
    });
    auto notified = std::make_shared<bool>(false);
    QObject::connect(&window, &QWindow::visibleChanged, &tray, [&window, &tray, notified](bool visible) {
        if (!visible && window.property("minimizedToTrayFlag").toBool() && !*notified && QSystemTrayIcon::supportsMessages()) {
            *notified = true;
            tray.showMessage(QStringLiteral("通讯调试工具"),
                             QStringLiteral("已最小化到系统托盘，设备通讯与浏览器服务仍在后台运行。双击托盘图标可随时恢复窗口。"),
                             QSystemTrayIcon::Information, 3500);
        }
    });
    QObject::connect(&tray, &QSystemTrayIcon::activated, &window, [showWindow](auto reason) {
        if (reason == QSystemTrayIcon::DoubleClick || reason == QSystemTrayIcon::Trigger) showWindow();
    });
    tray.setIcon(QApplication::windowIcon());
    tray.setContextMenu(&menu);
}
