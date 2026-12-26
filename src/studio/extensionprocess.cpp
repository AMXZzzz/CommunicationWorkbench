#include "extensionprocess.h"
#include "extensionpipe.h"
#include <utility>

namespace {
constexpr qsizetype mailboxLimit = ExtensionFrames::limit;
}

ExtensionProcess::ExtensionProcess(QObject *parent) : QObject(parent), m_pipe(new ExtensionPipe)
{
    m_timer.setSingleShot(true);
    m_timer.setTimerType(Qt::PreciseTimer);
    connect(&m_timer,&QTimer::timeout,this,&ExtensionProcess::flush);
    m_pipe->moveToThread(&m_thread);
    connect(&m_thread,&QThread::finished,m_pipe,&QObject::deleteLater);
    connect(m_pipe,&ExtensionPipe::decoded,this,[this](const QVariantMap &message,qsizetype size) {
        m_pipe->received-=size;
        if (!consume || !consume(message)) emit packet(message);
    });
    connect(m_pipe,&ExtensionPipe::output,this,&ExtensionProcess::output);
    connect(m_pipe,&ExtensionPipe::exited,this,&ExtensionProcess::exited);
    m_thread.setObjectName("Workbench.Host IPC");
    m_thread.start();
}

ExtensionProcess::~ExtensionProcess()
{
    m_thread.quit();
    m_thread.wait();
}

void ExtensionProcess::launch(bool inspect, QVariantMap input)
{
    QMetaObject::invokeMethod(m_pipe,[pipe=m_pipe,inspect,input=std::move(input)]() mutable {
        pipe->launch(inspect,std::move(input));
    });
}

void ExtensionProcess::fail(const QString &reason)
{
    if (m_stopping) return;
    m_stopping=true;
    m_timer.stop();
    QMetaObject::invokeMethod(m_pipe,[pipe=m_pipe,reason] { pipe->fail(reason); });
}

void ExtensionProcess::enqueue(const StudioReading &item)
{
    if (m_stopping) return;
    if (m_batch.isEmpty()) m_timer.start(20);
    ++readings;
    m_batch.append(item);
    m_size+=sizeof(item)+2*(item.key.size()+item.value.size()+item.error.size());
    if (m_batch.size()>=256 || m_size>=256*1024) flush();
}

void ExtensionProcess::flush()
{
    if (m_batch.isEmpty() || m_stopping) return;
    m_timer.stop();
    if ((m_pipe->queued+=m_size)>mailboxLimit) return fail("扩展采样队列已满");
    ++batches;
    QMetaObject::invokeMethod(m_pipe,[pipe=m_pipe,size=std::exchange(m_size,0),items=std::exchange(m_batch,{})] {
        pipe->sendBatch(items);
        pipe->queued-=size;
    });
}

void ExtensionProcess::send(const QVariantMap &packet)
{
    // Replies, events and connection changes cannot overtake queued samples.
    flush();
    if (m_stopping) return;
    constexpr qsizetype envelope = 1024;
    if ((m_pipe->queued+=envelope)>mailboxLimit) return fail("扩展通讯队列已满");
    QMetaObject::invokeMethod(m_pipe,[pipe=m_pipe,packet] {
        pipe->send(packet);
        pipe->queued-=envelope;
    });
}

void ExtensionProcess::stop()
{
    if (m_stopping) return;
    m_stopping=true;
    m_timer.stop();
    QMetaObject::invokeMethod(m_pipe,&ExtensionPipe::stop);
}
