#include "windowframe.h"

#include <QGuiApplication>
#include <QQuickItem>
#include <QQuickWindow>
#include <QScreen>
#include <QTimer>
#include <QVariant>
#include <qt_windows.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <windowsx.h>

namespace {
class WindowFrame final : public QObject
{
    Q_OBJECT

public:
    explicit WindowFrame(QQuickWindow *window)
        : QObject(window), m_window(window),
          m_bar(window->findChild<QQuickItem *>(QStringLiteral("workbenchTitleBar"))),
          m_actions(window->findChild<QQuickItem *>(QStringLiteral("titleActionArea"))),
          m_buttons(window->findChild<QQuickItem *>(QStringLiteral("nativeCaptionButtons"))),
          m_hwnd(reinterpret_cast<HWND>(window->winId()))
    {
        if (!m_bar || !m_actions || !m_buttons)
            return;
        SetWindowSubclass(m_hwnd, windowProcedure, 1, reinterpret_cast<DWORD_PTR>(this));
        connect(window, SIGNAL(lightModeChanged()), this, SLOT(updateTheme()));
        connect(window, &QWindow::windowStateChanged, this, &WindowFrame::updateTheme);
        connect(window, &QWindow::screenChanged, this, &WindowFrame::watchScreen);
        watchScreen(window->screen());
        connect(window, &QQuickWindow::frameSwapped, this, &WindowFrame::updateCaptionGeometry,
                Qt::ConnectionType(Qt::SingleShotConnection | Qt::QueuedConnection));
        updateTheme();
        updateMotionPreference();
        const QSize requestedSize = window->size();
        SetWindowPos(m_hwnd, nullptr, 0, 0, 0, 0,
                     SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        if (!IsZoomed(m_hwnd)) {
            RECT frame;
            RECT client;
            GetWindowRect(m_hwnd, &frame);
            GetClientRect(m_hwnd, &client);
            const auto scale = window->devicePixelRatio();
            SetWindowPos(m_hwnd, nullptr, 0, 0,
                         frame.right - frame.left - client.right + qRound(requestedSize.width() * scale),
                         frame.bottom - frame.top - client.bottom + qRound(requestedSize.height() * scale),
                         SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
        }
        updateCaptionGeometry();
    }

    ~WindowFrame() override
    {
        if (m_hwnd)
            RemoveWindowSubclass(m_hwnd, windowProcedure, 1);
    }

private slots:
    void updateTheme()
    {
        const BOOL dark = !m_window->property("lightMode").toBool();
        DwmSetWindowAttribute(m_hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark));
        const int topMargin = fullScreen() ? 0 : qRound(m_bar->height() * m_window->devicePixelRatio());
        const MARGINS margins{0, 0, topMargin, 0};
        DwmExtendFrameIntoClientArea(m_hwnd, &margins);
    }

private:
    bool fullScreen() const { return m_window->windowStates().testFlag(Qt::WindowFullScreen); }

    void watchScreen(QScreen *screen)
    {
        disconnect(m_screenGeometry);
        if (!screen) return;
        m_screenGeometry = connect(screen, &QScreen::availableGeometryChanged, this,
                                   &WindowFrame::fitNormalWindow, Qt::QueuedConnection);
        if (m_window->isVisible())
            QTimer::singleShot(0, this, &WindowFrame::fitNormalWindow);
    }

    void fitNormalWindow()
    {
        if (m_window->visibility() != QWindow::Windowed || !m_window->screen()) return;
        const QRect work = m_window->screen()->availableGeometry();
        const QMargins border = m_window->frameMargins();
        const QSize limit = work.marginsRemoved(border).size();
        const QSize size = m_window->size().boundedTo(limit).expandedTo(m_window->minimumSize());
        if (size == m_window->size()) return;
        m_window->resize(size);
        const QSize frame = size + QSize(border.left() + border.right(), border.top() + border.bottom());
        const QPoint position = m_window->framePosition();
        m_window->setFramePosition(QPoint(qBound(work.x(), position.x(), work.x() + qMax(0, work.width() - frame.width())),
                                          qBound(work.y(), position.y(), work.y() + qMax(0, work.height() - frame.height()))));
    }

    void updateMotionPreference()
    {
        BOOL enabled = TRUE;
        if (SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &enabled, 0))
            m_window->setProperty("systemAnimationsEnabled", enabled != FALSE);
    }

    void updateCaptionGeometry()
    {
        if (fullScreen())
            return;
        RECT buttonBounds;
        if (FAILED(DwmGetWindowAttribute(m_hwnd, DWMWA_CAPTION_BUTTON_BOUNDS, &buttonBounds,
                                         sizeof(buttonBounds))) || IsIconic(m_hwnd)
            || buttonBounds.right <= buttonBounds.left)
            return;
        RECT frame;
        POINT origin{};
        GetWindowRect(m_hwnd, &frame);
        ClientToScreen(m_hwnd, &origin);
        const qreal scale = m_window->devicePixelRatio();
        m_window->setProperty("captionButtonsWidth", (buttonBounds.right - buttonBounds.left) / scale);
        // Keep the painted (and therefore clickable) buttons a usable size in every state.
        const qreal height = (frame.top + buttonBounds.bottom - origin.y) / scale;
        m_buttons->setProperty("captionHeight", qBound<qreal>(28, height, m_bar->height()));
    }

    static int buttonIndex(WPARAM hit)
    {
        switch (hit) {
        case HTMINBUTTON: return 0;
        case HTMAXBUTTON: return 1;
        case HTCLOSE: return 2;
        default: return -1;
        }
    }

    // The caption buttons are painted by QML at the client's top-right corner. Hit testing
    // uses that painted geometry; DWM's own button regions are offset by the resize border
    // and stop responding while maximized because the client area covers the frame.
    int buttonAt(const QPointF &scene) const
    {
        if (!m_buttons->isVisible() || m_buttons->width() <= 0)
            return -1;
        const QPointF local = m_buttons->mapFromScene(scene);
        if (local.y() < 0 || local.y() >= m_buttons->height() || local.x() < 0 || local.x() >= m_buttons->width())
            return -1;
        return qBound(0, int(local.x() * 3 / m_buttons->width()), 2);
    }

    void runButton(int index)
    {
        static const WPARAM commands[] = {SC_MINIMIZE, SC_MAXIMIZE, SC_CLOSE};
        WPARAM command = commands[index];
        if (index == 1 && IsZoomed(m_hwnd))
            command = SC_RESTORE;
        PostMessageW(m_hwnd, WM_SYSCOMMAND, command, 0);
    }

    void setPressed(int index)
    {
        m_pressed = index;
        m_buttons->setProperty("pressedButton", index);
    }

    static LRESULT CALLBACK windowProcedure(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam,
                                            UINT_PTR id, DWORD_PTR context)
    {
        auto *frame = reinterpret_cast<WindowFrame *>(context);
        if (message == WM_SETTINGCHANGE)
            frame->updateMotionPreference();
        if (message == WM_NCDESTROY) {
            RemoveWindowSubclass(hwnd, windowProcedure, id);
            frame->m_hwnd = nullptr;
            return DefSubclassProc(hwnd, message, wParam, lParam);
        }
        if (message == WM_NCCALCSIZE && wParam) {
            if (frame->fullScreen())
                return 0;
            auto &client = reinterpret_cast<NCCALCSIZE_PARAMS *>(lParam)->rgrc[0];
            const LONG outerTop = client.top;
            DefWindowProcW(hwnd, message, wParam, lParam);
            client.top = outerTop;
            if (IsZoomed(hwnd)) {
                MONITORINFO monitor{sizeof(MONITORINFO)};
                if (GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &monitor))
                    client.top = qMax(client.top, monitor.rcWork.top);
            }
            return 0;
        }
        if (message == WM_NCMOUSEMOVE) {
            frame->m_buttons->setProperty("hoveredButton", buttonIndex(wParam));
            TRACKMOUSEEVENT track{sizeof(TRACKMOUSEEVENT), TME_NONCLIENT | TME_LEAVE, hwnd, 0};
            TrackMouseEvent(&track);
        } else if (message == WM_NCMOUSELEAVE || message == WM_MOUSEMOVE) {
            frame->m_buttons->setProperty("hoveredButton", -1);
            if (message == WM_NCMOUSELEAVE)
                frame->setPressed(-1);
        }
        // Handle the buttons here rather than in DefWindowProc: its modal tracking loop
        // swallows WM_NCLBUTTONUP and relies on DWM button regions that do not match the
        // painted buttons. A click runs when press and release land on the same button.
        if (message == WM_NCLBUTTONDOWN || message == WM_NCLBUTTONDBLCLK) {
            const int index = buttonIndex(wParam);
            if (index >= 0) {
                frame->setPressed(index);
                return 0;
            }
            frame->setPressed(-1);
        } else if (message == WM_NCLBUTTONUP) {
            const int index = buttonIndex(wParam);
            const int pressed = frame->m_pressed;
            frame->setPressed(-1);
            if (index >= 0) {
                if (index == pressed)
                    frame->runButton(index);
                return 0;
            }
        } else if ((message == WM_NCRBUTTONDOWN || message == WM_NCRBUTTONUP) && buttonIndex(wParam) >= 0) {
            return 0;
        }
        if (message == WM_NCHITTEST)
            return frame->hitTest(lParam);
        if (message == WM_NCRBUTTONUP && wParam == HTCAPTION) {
            HMENU menu = GetSystemMenu(hwnd, FALSE);
            const UINT command = TrackPopupMenuEx(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON,
                                                  GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam), hwnd, nullptr);
            if (command)
                PostMessageW(hwnd, WM_SYSCOMMAND, command, 0);
            return 0;
        }
        if (message == WM_DPICHANGED || message == WM_DWMCOMPOSITIONCHANGED || message == WM_SIZE || message == WM_SHOWWINDOW) {
            const auto handled = DefSubclassProc(hwnd, message, wParam, lParam);
            if (message == WM_DPICHANGED || message == WM_DWMCOMPOSITIONCHANGED)
                frame->updateTheme();
            if (message == WM_DPICHANGED)
                QTimer::singleShot(0, frame, &WindowFrame::fitNormalWindow);
            QTimer::singleShot(0, frame, &WindowFrame::updateCaptionGeometry);
            return handled;
        }
        return DefSubclassProc(hwnd, message, wParam, lParam);
    }

    LRESULT hitTest(LPARAM position) const
    {
        if (fullScreen())
            return HTCLIENT;
        POINT point{GET_X_LPARAM(position), GET_Y_LPARAM(position)};
        RECT rect;
        GetWindowRect(m_hwnd, &rect);
        if (!IsZoomed(m_hwnd)) {
            const auto dpi = GetDpiForWindow(m_hwnd);
            const auto xBorder = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi)
                               + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
            const auto yBorder = GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi)
                               + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
            const bool left = point.x < rect.left + xBorder;
            const bool right = point.x >= rect.right - xBorder;
            if (point.y < rect.top + yBorder)
                return left ? HTTOPLEFT : (right ? HTTOPRIGHT : HTTOP);
            if (point.y >= rect.bottom - yBorder)
                return left ? HTBOTTOMLEFT : (right ? HTBOTTOMRIGHT : HTBOTTOM);
            if (left || right)
                return left ? HTLEFT : HTRIGHT;
        }
        ScreenToClient(m_hwnd, &point);
        const QPointF scene = QPointF(point.x, point.y) / m_window->devicePixelRatio();
        // Returning the button codes also lets Windows 11 show snap layouts over maximize.
        static const LRESULT buttonCodes[] = {HTMINBUTTON, HTMAXBUTTON, HTCLOSE};
        if (const int index = buttonAt(scene); index >= 0)
            return buttonCodes[index];
        const auto *popupLayer = m_buttons->property("popupLayer").value<QQuickItem *>();
        if (popupLayer && m_window->activeFocusItem() && popupLayer->isAncestorOf(m_window->activeFocusItem()))
            return HTCLIENT;
        if (m_bar->contains(m_bar->mapFromScene(scene))
            && !m_actions->contains(m_actions->mapFromScene(scene)))
            return HTCAPTION;
        return HTCLIENT;
    }

    QQuickWindow *m_window;
    QQuickItem *m_bar;
    QQuickItem *m_actions;
    QQuickItem *m_buttons;
    HWND m_hwnd;
    QMetaObject::Connection m_screenGeometry;
    int m_pressed = -1;
};
}

void installWindowFrame(QQuickWindow *window)
{
    if (QGuiApplication::platformName() == QStringLiteral("windows"))
        new WindowFrame(window);
}

#include "windowframe.moc"
