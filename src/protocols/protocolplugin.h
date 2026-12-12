#pragma once

#include <QByteArray>
#include <QStringList>
#include <QVariantMap>
#include <QtPlugin>

// Implement this interface on a QObject with Q_PLUGIN_METADATA and Q_INTERFACES.
// The runtime owns transport, timeouts, access checks, scheduling and raw-channel exclusion.
struct WorkbenchProtocolRequest {
    QByteArray wire;
    QVariantMap context;
    QString error;
};
class WorkbenchProtocolPlugin {
public:
    virtual ~WorkbenchProtocolPlugin() = default;
    virtual QStringList protocolIds() const = 0;
    virtual QStringList transports(const QString &protocol) const = 0; // "tcp", "serial"
    virtual WorkbenchProtocolRequest request(const QVariantMap &device,const QVariantMap &variable,
                                             bool write,const QString &value,quint64 requestId) = 0;
    // Return true only when a validated response belongs to this request. Consume unmatched
    // telegrams from buffer and leave an incomplete trailing telegram in place.
    virtual bool takeResponse(const QVariantMap &context,QByteArray &buffer,QString &value,QString &error) = 0;
};
#define WorkbenchProtocolPlugin_iid "CommunicationWorkbench.Protocol/1.0"
Q_DECLARE_INTERFACE(WorkbenchProtocolPlugin,WorkbenchProtocolPlugin_iid)
