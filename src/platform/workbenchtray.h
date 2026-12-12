#pragma once

class QMenu;
class QQuickWindow;
class QSystemTrayIcon;
class RemoteAccess;

void configureWorkbenchTray(QSystemTrayIcon &tray, QMenu &menu, QQuickWindow &window, RemoteAccess &remote);
