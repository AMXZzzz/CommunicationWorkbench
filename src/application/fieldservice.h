#pragma once

#include <QThread>
#include <atomic>
#include <memory>
#include <QVariantMap>

class FieldScheduler;
class WorkbenchRuntime;

// Caller-thread facade. The worker never invokes a blocking call back to its owner.
class FieldService final : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantMap protocolOptions READ protocolOptions CONSTANT)
    Q_PROPERTY(QStringList supportedProtocols READ supportedProtocols CONSTANT)
    Q_PROPERTY(QStringList pluginProblems READ pluginProblems CONSTANT)
    Q_PROPERTY(QVariantMap diagnostics READ diagnostics NOTIFY diagnosticsChanged)
    Q_PROPERTY(int diagnosticsRevision READ diagnosticsRevision NOTIFY diagnosticsChanged)
public:
    QVariantMap diagnostics() const { return m_diagnostics; }
    Q_INVOKABLE QVariantMap pollStats(const QString &key) const {return m_periods.value(key).toMap();}
    int diagnosticsRevision() const { return m_diagnosticsRevision; }
    explicit FieldService(QObject *parent = nullptr,const QString &pulseFile = {});
    ~FieldService() override;
    QVariantMap protocolOptions() const { return m_profiles; }
    QStringList supportedProtocols() const { return m_supported; }
    QStringList pluginProblems() const { return m_problems; }
    Q_INVOKABLE void revokeDesktopWrites();
    Q_INVOKABLE void replacePolling(const QVariantList &rows, int generation);
    Q_INVOKABLE void pulseVariable(const QString &id, const QString &ticket, const QVariantMap &row,
                                   const QString &value, int duration);
    Q_INVOKABLE QStringList protocolTransports(const QString &protocol) const;
    Q_INVOKABLE QString defaultByteOrder(const QString &protocol) const;
    Q_INVOKABLE QVariantMap describeAddress(const QString &protocol,const QString &address) const;
    Q_INVOKABLE void connectDevice(const QString &deviceId, const QVariantMap &device);
    Q_INVOKABLE void disconnectDevice(const QString &deviceId);
    Q_INVOKABLE void readVariable(const QString &deviceId, const QString &key, const QVariantMap &row);
    Q_INVOKABLE void writeVariable(const QString &deviceId, const QString &key, const QVariantMap &row, const QString &input);
    Q_INVOKABLE void startRaw(const QString &deviceId, const QString &key, const QVariantMap &row);
    Q_INVOKABLE void stopRaw(const QString &deviceId, const QString &key);
    Q_INVOKABLE QVariantMap updateRawOptions(const QString &deviceId,const QString &key,const QVariantMap &options);
    Q_INVOKABLE void clearRawDisplay(const QString &deviceId,const QString &key);
    Q_INVOKABLE bool sharesTransport(const QString &firstId, const QString &secondId) const;
    Q_INVOKABLE void sendRaw(const QString &deviceId, const QString &key, const QString &payload, bool hex);
    Q_INVOKABLE QStringList availableSerialPorts() const;
signals:
    void diagnosticsChanged();
    void deviceStateChanged(QString deviceId, QString state, QString message);
    void variableResult(QString deviceId, QString key, QString operation, QString value, QString error);
    void rawStateChanged(QString deviceId, QString key, bool active, QString error);
    void rawFrame(QString deviceId, QString key, QString text, QString hex, int bodyBytes);
    void rawBytesReceived(QString deviceId,QString key,qint64 size);
    void rawSent(QString deviceId, QString key, int byteCount, QString error);

    void pollResult(QString id, QString key, int generation, QString value, QString error, qint64 sampledAt);
    void pulseNotice(QString id, QString ticket, QString message);

private:
    QVariantMap attachLease(QVariantMap row) const;
    std::shared_ptr<std::atomic_bool> m_desktop=std::make_shared<std::atomic_bool>(true);
    QThread m_thread;
    QObject *m_host;
    WorkbenchRuntime *m_runtime = nullptr;
    FieldScheduler *m_scheduler = nullptr;
    QVariantMap m_profiles, m_diagnostics, m_periods;
    int m_diagnosticsRevision = 0;
    QStringList m_supported, m_problems;
};
