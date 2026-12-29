#pragma once
#include "trafficwindow.h"

#include <QObject>
#include <QHash>
#include <QVariantMap>
#include <functional>
#include "protocolcatalog.h"

class DeviceLink;
class SerialBus;
class QTimer;
class QSerialPort;

class WorkbenchRuntime final : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QStringList supportedProtocols READ supportedProtocols CONSTANT)
    Q_PROPERTY(QStringList pluginProblems READ pluginProblems CONSTANT)
public:
    using SerialPortFactory = std::function<QSerialPort *(const QString &, QObject *)>;
    explicit WorkbenchRuntime(QObject *parent = nullptr, SerialPortFactory serialPorts = {});
    ~WorkbenchRuntime() override;
    QStringList supportedProtocols() const;
    QVariantMap protocolOptions() const { return m_protocols.profiles(); }
    QStringList pluginProblems() const { return m_protocols.issues(); }
    Q_INVOKABLE QStringList protocolTransports(const QString &protocol) const;
    Q_INVOKABLE QString defaultByteOrder(const QString &protocol) const;
    static QVariantMap addressHint(const QString &protocol,const QString &address);
    Q_INVOKABLE QVariantMap describeAddress(const QString &protocol,const QString &address) const;
    Q_INVOKABLE void connectDevice(const QString &deviceId, const QVariantMap &device);
    Q_INVOKABLE void disconnectDevice(const QString &deviceId);
    Q_INVOKABLE void disconnectAll();
    Q_INVOKABLE void readVariable(const QString &deviceId, const QString &key, const QVariantMap &row);
    Q_INVOKABLE void writeVariable(const QString &deviceId, const QString &key, const QVariantMap &row, const QString &input);
    Q_INVOKABLE void startRaw(const QString &deviceId, const QString &key, const QVariantMap &row);
    Q_INVOKABLE void stopRaw(const QString &deviceId, const QString &key);
    Q_INVOKABLE QVariantMap updateRawOptions(const QString &deviceId,const QString &key,const QVariantMap &options);
    Q_INVOKABLE void clearRawDisplay(const QString &deviceId,const QString &key);
    Q_INVOKABLE bool rawOwnsTransport(const QString &deviceId) const;
    Q_INVOKABLE bool sharesTransport(const QString &firstId, const QString &secondId) const;
    Q_INVOKABLE void sendRaw(const QString &deviceId, const QString &key, const QString &payload, bool hex);
    Q_INVOKABLE QStringList availableSerialPorts() const;
signals:
    void trafficUpdated(QVariantMap diagnostics);
    void deviceStateChanged(QString deviceId, QString state, QString message);
    void variableResult(QString deviceId, QString key, QString operation, QString value, QString error);
    void rawStateChanged(QString deviceId, QString key, bool active, QString error);
    void rawFrame(QString deviceId, QString key, QString text, QString hex, int bodyBytes);
    void rawBytesReceived(QString deviceId,QString key,qint64 size);
    void rawSent(QString deviceId, QString key, int byteCount, QString error);

private:
    friend class DeviceLink;
    friend class SerialBus;
    void enqueue(const QString &id, const QString &key, const QVariantMap &row, bool write, const QString &input);
    void retire(DeviceLink *link, const QString &state, const QString &message);
    void startLink(const QString &id, const QVariantMap &device);
    void cancelRetry(const QString &id);
    ProtocolCatalog m_protocols;
    QHash<QString,TrafficWindow> m_traffic;
    quint64 m_pluginTransaction = 0;
    QHash<QString,DeviceLink *> m_devices;
    // One QSerialPort per physical port; RS-485 slaves on it take turns.
    QHash<QString,SerialBus *> m_buses;
    SerialPortFactory m_serialPorts;
    // A late reply belongs to a physical station, even if its DeviceLink was recreated.
    struct SerialRecovery { bool required=false; bool useEventCounter=false; };
    QHash<QPair<QString,quint8>,SerialRecovery> m_serialRecovery;
    // Devices the operator asked to be connected. Abnormal drops are retried with backoff.
    QHash<QString,QVariantMap> m_wanted;
    QHash<QString,QStringList> m_routeKeys;
    QHash<QString,int> m_attempts;
    QHash<QString,QTimer *> m_retryTimers;
};
