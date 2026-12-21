#include "extensionprocess.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDir>
#include <QFileInfo>
#include <QJsonDocument>
#include <QTimer>

namespace {
QByteArray json(const QVariantMap &value)
{
    return QJsonDocument::fromVariant(value).toJson(QJsonDocument::Compact);
}
constexpr int bufferLimit = 16 * 1024 * 1024;
}

ExtensionProcess::ExtensionProcess(QObject *parent) : QObject(parent)
{
    connect(&m_child, &QProcess::readyReadStandardOutput, this, &ExtensionProcess::drain);
    connect(&m_child, &QProcess::readyReadStandardError, this, [this] {
        m_stderr += m_child.readAllStandardError();
        int pos = m_stderr.lastIndexOf('\n');
        if (pos < 0 && m_stderr.size() < 16384) return;
        if (pos < 0) pos = m_stderr.size() - 1;
        emit output(QString::fromUtf8(m_stderr.left(pos + 1)).trimmed());
        m_stderr.remove(0, pos + 1);
    });
    connect(&m_child, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            emit exited("无法启动 C# 宿主，请检查扩展组件和 .NET Desktop Runtime。" + m_child.errorString());
    });
    connect(&m_child, &QProcess::finished, this, [this](int code, QProcess::ExitStatus) {
        drain();
        if (!m_stderr.isEmpty()) emit output(QString::fromUtf8(m_stderr));
        if (!m_stopping && m_error.isEmpty() && (!m_inspect || code!=0)) m_error = QString("宿主已退出，退出码 %1").arg(code);
        emit exited(m_error);
    });
}

ExtensionProcess::~ExtensionProcess()
{
    disconnect(&m_child, nullptr, this, nullptr);
    stop();
    if (m_child.state()!=QProcess::NotRunning && !m_child.waitForFinished(500)) {
        m_child.kill();
        m_child.waitForFinished(500);
    }
}

QString ExtensionProcess::fingerprint(const QVariantMap &data) const
{
    return QString::fromLatin1(QCryptographicHash::hash(json(data), QCryptographicHash::Sha256).toHex());
}

void ExtensionProcess::launch(bool inspect, const QVariantMap &input)
{
    m_inspect = inspect;
    const auto base = QCoreApplication::applicationDirPath() + "/extensions/";
    m_child.setWorkingDirectory(base);
    m_child.start(base + "Workbench.Host.exe", inspect ? QStringList{"--inspect"} : QStringList{});
    send(input);
}

void ExtensionProcess::send(const QVariantMap &packet)
{
    if (m_stopping || m_child.state()==QProcess::NotRunning) return;
    const auto bytes = json(packet) + '\n';
    if (m_child.bytesToWrite() + bytes.size() > bufferLimit) {
        m_error = "扩展通讯队列已满";
        m_child.kill();
    } else m_child.write(bytes);
}

void ExtensionProcess::drain()
{
    int count = 0;
    while (m_child.canReadLine()) {
        const auto line = m_child.readLine(bufferLimit);
        const auto data = QJsonDocument::fromJson(line);
        if (data.isObject()) emit packet(data.toVariant().toMap());
        if (++count >= 128 && m_child.state()!=QProcess::NotRunning) {
            QTimer::singleShot(0, this, &ExtensionProcess::drain);
            break;
        }
    }
    if (m_child.bytesAvailable() > bufferLimit) {
        m_error = "扩展输出超过队列限制";
        m_child.kill();
    }
}

void ExtensionProcess::stop()
{
    if (m_stopping || m_child.state()==QProcess::NotRunning) return;
    m_stopping = true;
    if (m_inspect) m_child.closeWriteChannel();
    else m_child.write("{\"op\":\"stop\"}\n");
    QTimer::singleShot(2500, this, [this] {
        if (m_child.state()!=QProcess::NotRunning) {
            m_error = "停止超时，已强制结束该工程";
            m_child.kill();
        }
    });
}
