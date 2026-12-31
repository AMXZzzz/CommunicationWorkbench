#pragma once
#include "plcprotocol.h"
#include <memory>

// One native session per DeviceLink. Only the field thread calls these functions.
// The client never retries a command; queuing and reconnect belong to DeviceLink.
class OpcUaClient {
public:
    struct Result { bool complete=false; QString value,error; };
    static QString prepare(const QVariantMap &row,bool write,const QString &input,Plc::Request &request);
    OpcUaClient();
    ~OpcUaClient();
    QString open(const QByteArray &url,int timeout);
    QString submit(const Plc::Request &request);
    QString iterate(bool &activated,Result &result);
private:
    struct State;
    std::unique_ptr<State> d;
};
