#include "extensionpipe.h"

#include <QCoreApplication>
#include <QJsonArray>
#include <QJsonObject>
#include <QJsonDocument>
#include <QTimer>
#include <utility>

namespace {
QByteArray json(const QVariantMap &value)
{
    return QJsonDocument::fromVariant(value).toJson(QJsonDocument::Compact);
}
constexpr auto bufferLimit = ExtensionFrames::limit;
constexpr int protocolVersion = 2;
}

ExtensionPipe::ExtensionPipe()
{
    connect(&m_child, &QProcess::readyReadStandardOutput, this, &ExtensionPipe::drain);
    connect(&m_child, &QProcess::readyReadStandardError, this, [this] {
        m_stderr += m_child.readAllStandardError();
        int pos = m_stderr.lastIndexOf('\n');
        if (pos < 0 && m_stderr.size() < 16384) return;
        if (pos < 0) pos = m_stderr.size() - 1;
        emit output(QString::fromUtf8(m_stderr.left(pos + 1)).trimmed());
        m_stderr.remove(0, pos + 1);
    });
    connect(&m_child, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart && !std::exchange(m_done,true))
            emit exited("无法启动 C# 宿主，请检查扩展组件和 .NET Desktop Runtime。" + m_child.errorString());
    });
    connect(&m_child, &QProcess::finished, this, [this](int code, QProcess::ExitStatus) {
        if (std::exchange(m_done,true)) return;
        drain();
        if (!m_stderr.isEmpty()) emit output(QString::fromUtf8(m_stderr));
        if (!m_stopping && m_error.isEmpty() && !m_ready) m_error = "C# 宿主未完成协议握手";
        if (!m_stopping && m_error.isEmpty() && (!m_inspect || code!=0)) m_error = QString("宿主已退出，退出码 %1").arg(code);
        emit exited(m_error);
    });
}

ExtensionPipe::~ExtensionPipe()
{
    disconnect(&m_child, nullptr, this, nullptr);
    stop();
    if (m_child.state()!=QProcess::NotRunning && !m_child.waitForFinished(500)) {
        m_child.kill();
        m_child.waitForFinished(500);
    }
}

void ExtensionPipe::fail(const QString &reason)
{
    if (!m_error.isEmpty()) return;
    m_error = reason;
    if (m_child.state()!=QProcess::NotRunning) m_child.kill();
    else if (!std::exchange(m_done,true)) emit exited(m_error);
}

void ExtensionPipe::launch(bool inspect, QVariantMap input)
{
    input.insert("protocolVersion",protocolVersion);
    m_inspect = inspect;
    const auto base = QCoreApplication::applicationDirPath() + "/extensions/";
    m_child.setWorkingDirectory(base);
    QStringList args;
    if (inspect) args << (input.contains("retained") ? "--prune" : "--inspect");
    m_child.start(base + "Workbench.Host.exe", args);
    send(input);
    QTimer::singleShot(10000, this, [this]{
        if (!m_ready && !m_stopping && m_child.state()!=QProcess::NotRunning)
            fail("C# 宿主握手超时，请检查扩展组件和 .NET Desktop Runtime");
    });
}

void ExtensionPipe::sendBatch(const QList<StudioReading> &items)
{
    if (m_stopping || m_done) return;
    QJsonArray list;
    for (const auto &item : items) {
        list.append(QJsonObject{{"key",item.key},{"value",item.error.isEmpty()?QJsonValue(item.value):QJsonValue()},
                                {"timestamp",item.timestamp},{"polling",item.polling},{"error",item.error}});
    }
    write(QJsonDocument(QJsonObject{{"op","readings"},{"items",list}}).toJson(QJsonDocument::Compact)+'\n');
}

void ExtensionPipe::send(const QVariantMap &packet)
{
    write(json(packet) + '\n');
}

void ExtensionPipe::write(const QByteArray &bytes)
{
    if (m_stopping || !m_error.isEmpty() || m_child.state()==QProcess::NotRunning) return;
    if (m_child.bytesToWrite() + bytes.size() > bufferLimit) fail("扩展通讯队列已满");
    else if (m_child.write(bytes)!=bytes.size()) fail("无法写入扩展通讯队列");
}

void ExtensionPipe::drain()
{
    if (!m_error.isEmpty() || (m_scheduled && !m_done)) return;
    int count = 0;
    for (;;) {
        QByteArray line;
        const auto frame = m_frames.read(m_child, line);
        if (frame == ExtensionFrames::Oversize)
            return fail("扩展单条输出超过 16 MiB，已停止该工程");
        if (frame == ExtensionFrames::Waiting) {
            if (m_done && m_frames.buffered() && !m_stopping)
                fail("扩展输出不完整，宿主在消息结束前退出");
            break;
        }
        if (line.size() + received.load() > bufferLimit)
            return fail("扩展输出超过队列限制");
        const auto data = QJsonDocument::fromJson(line);
        const auto message = data.toVariant().toMap();
        const bool hello = message.value("op")=="hello";
        if (!data.isObject() || (m_ready && hello) || (!m_ready && !hello) ||
            (hello && message.value("protocolVersion").toInt()!=protocolVersion)) {
            fail("C# 宿主通信协议不匹配，请同步升级工作台和扩展组件");
            return;
        }
        if (hello) m_ready = true;
        else {
            received += line.size();
            emit decoded(message,line.size());
        }
        if (++count >= 128 && m_child.state()!=QProcess::NotRunning) {
            if (m_frames.buffered() || m_child.bytesAvailable()) {
                m_scheduled = true;
                QTimer::singleShot(0, this, [this] { m_scheduled = false; drain(); });
            }
            break;
        }
    }
    if (m_child.bytesAvailable() + m_frames.buffered() > bufferLimit) {
        fail("扩展输出超过队列限制");
    }
}

void ExtensionPipe::stop()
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
