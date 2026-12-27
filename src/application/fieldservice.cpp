#include "fieldservice.h"
#include "fieldscheduler.h"
#include "workbenchruntime.h"

FieldService::FieldService(QObject *parent,const QString &pulseFile) : QObject(parent), m_host(new QObject)
{
    m_thread.setObjectName("FieldIO");
    m_host->moveToThread(&m_thread);
    connect(&m_thread,&QThread::finished,m_host,&QObject::deleteLater);
    m_thread.start();
    // Construct plugins, sockets, timers and the scheduler in their owning thread.
    QMetaObject::invokeMethod(m_host,[this,pulseFile] {
        m_runtime = new WorkbenchRuntime(m_host);
        m_scheduler = new FieldScheduler(m_host);
        connect(m_runtime,&WorkbenchRuntime::trafficUpdated,m_host,[this](QVariantMap data) {
            QVariantMap periods;
            m_scheduler->diagnostics(data,periods);
            QMetaObject::invokeMethod(this,[this,data,periods] {
                if (data==m_diagnostics && periods==m_periods) return;
                m_diagnostics=data;
                m_periods=periods;
                ++m_diagnosticsRevision;
                emit diagnosticsChanged();
            });
        });
        m_scheduler->guard.open(pulseFile);
        m_profiles = m_runtime->protocolOptions();
        m_supported = m_runtime->supportedProtocols();
        m_problems = m_runtime->pluginProblems();
        m_scheduler->channelBusy = [this](const QString &id) { return m_runtime->rawOwnsTransport(id); };
        connect(m_scheduler,&FieldScheduler::readRequested,m_runtime,&WorkbenchRuntime::readVariable);
        connect(m_scheduler,&FieldScheduler::writeRequested,m_runtime,&WorkbenchRuntime::writeVariable);
        connect(m_runtime,&WorkbenchRuntime::variableResult,m_scheduler,&FieldScheduler::complete);
        connect(m_runtime,&WorkbenchRuntime::deviceStateChanged,m_scheduler,&FieldScheduler::linkState);
        connect(m_scheduler,&FieldScheduler::variableResult,this,&FieldService::variableResult);
        connect(m_scheduler,&FieldScheduler::pulseNotice,this,&FieldService::pulseNotice);
        connect(m_scheduler,&FieldScheduler::pollResult,this,&FieldService::pollResult);
        connect(m_runtime,&WorkbenchRuntime::deviceStateChanged,this,&FieldService::deviceStateChanged);
        connect(m_runtime,&WorkbenchRuntime::rawFrame,this,&FieldService::rawFrame);
        connect(m_runtime,&WorkbenchRuntime::rawBytesReceived,this,&FieldService::rawBytesReceived);
        connect(m_runtime,&WorkbenchRuntime::rawStateChanged,this,&FieldService::rawStateChanged);
        connect(m_runtime,&WorkbenchRuntime::rawSent,this,&FieldService::rawSent);
    },Qt::BlockingQueuedConnection);
}

FieldService::~FieldService()
{
    m_thread.quit();
    m_thread.wait();
}

void FieldService::replacePolling(const QVariantList &rows, int generation)
{
    QMetaObject::invokeMethod(m_scheduler,&FieldScheduler::replacePolling,Qt::QueuedConnection,rows,generation);
}

void FieldService::revokeDesktopWrites()
{
    m_desktop->store(false);
    m_desktop=std::make_shared<std::atomic_bool>(true);
}

QVariantMap FieldService::attachLease(QVariantMap row) const
{
    row.remove("_lease");
    if (row.take("_desktopCommand").toBool()) row.insert("_lease",QVariant::fromValue(m_desktop));
    return row;
}

void FieldService::pulseVariable(const QString &id, const QString &ticket, const QVariantMap &row,
                                  const QString &value, int duration)
{
    QMetaObject::invokeMethod(m_scheduler,&FieldScheduler::pulse,Qt::QueuedConnection,id,ticket,attachLease(row),value,duration);
}

void FieldService::connectDevice(const QString &id, const QVariantMap &device)
{
    QMetaObject::invokeMethod(m_host,[this,id,device] {
        m_scheduler->cancelPulse(id);
        const auto protocol=device.value("protocol").toString().trimmed().toLower();
        m_scheduler->guard.route(id,device);
        m_scheduler->configureRoute(id,protocol,device.value("order",m_runtime->defaultByteOrder(protocol)).toString().trimmed().toUpper(),
                                    device.value("readGapRegisters").toInt());
        m_runtime->connectDevice(id,device);
    },Qt::QueuedConnection);
}

void FieldService::disconnectDevice(const QString &id)
{
    QMetaObject::invokeMethod(m_host,[this,id] {
        m_scheduler->cancelPulse(id);
        m_runtime->disconnectDevice(id);
    },Qt::QueuedConnection);
}

// WorkbenchRuntime posts these operations to its own event loop with a zero timer.
// Queue at this boundary as well so manual reads, pulses and route changes stay FIFO.
void FieldService::readVariable(const QString &deviceId, const QString &key, const QVariantMap &row)
{
    QMetaObject::invokeMethod(m_scheduler,&FieldScheduler::manualRead,Qt::QueuedConnection,deviceId,key,row);
}

void FieldService::writeVariable(const QString &deviceId, const QString &key, const QVariantMap &row, const QString &input)
{
    QMetaObject::invokeMethod(m_scheduler,&FieldScheduler::manualWrite,Qt::QueuedConnection,deviceId,key,attachLease(row),input);
}

void FieldService::startRaw(const QString &deviceId, const QString &key, const QVariantMap &row)
{
    QMetaObject::invokeMethod(m_runtime,&WorkbenchRuntime::startRaw,Qt::QueuedConnection,deviceId,key,row);
}

void FieldService::stopRaw(const QString &deviceId, const QString &key)
{
    QMetaObject::invokeMethod(m_runtime,&WorkbenchRuntime::stopRaw,Qt::QueuedConnection,deviceId,key);
}

void FieldService::clearRawDisplay(const QString &deviceId,const QString &key)
{
    QMetaObject::invokeMethod(m_runtime,&WorkbenchRuntime::clearRawDisplay,Qt::QueuedConnection,deviceId,key);
}

void FieldService::sendRaw(const QString &deviceId, const QString &key, const QString &payload, bool hex)
{
    QMetaObject::invokeMethod(m_runtime,&WorkbenchRuntime::sendRaw,Qt::QueuedConnection,deviceId,key,payload,hex);
}

QStringList FieldService::availableSerialPorts() const
{
    QStringList result;
    QMetaObject::invokeMethod(m_runtime,&WorkbenchRuntime::availableSerialPorts,Qt::BlockingQueuedConnection,qReturnArg(result));
    return result;
}

bool FieldService::sharesTransport(const QString &firstId, const QString &secondId) const
{
    bool result;
    QMetaObject::invokeMethod(m_runtime,&WorkbenchRuntime::sharesTransport,Qt::BlockingQueuedConnection,qReturnArg(result),firstId,secondId);
    return result;
}

QVariantMap FieldService::updateRawOptions(const QString &deviceId,const QString &key,const QVariantMap &options)
{
    QVariantMap result;
    QMetaObject::invokeMethod(m_runtime,&WorkbenchRuntime::updateRawOptions,Qt::BlockingQueuedConnection,qReturnArg(result),deviceId,key,options);
    return result;
}

QStringList FieldService::protocolTransports(const QString &protocol) const
{
    return m_profiles.value(protocol).toMap().value("modes").toStringList();
}

QString FieldService::defaultByteOrder(const QString &protocol) const
{
    return m_profiles.value(protocol).toMap().value("order","ABCD").toString();
}

QVariantMap FieldService::describeAddress(const QString &protocol,const QString &address) const
{
    return WorkbenchRuntime::addressHint(protocol,address);
}
