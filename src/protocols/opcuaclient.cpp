#include "opcuaclient.h"
#include <open62541/client.h>
#include <open62541/client_config_default.h>
#include <QRegularExpression>
#include <QScopeGuard>
#include <algorithm>
#include <utility>

namespace {
QString statusText(UA_StatusCode code)
{
    if (code==UA_STATUSCODE_GOOD) return {};
    return QStringLiteral("OPC UA %1 (0x%2)").arg(QString::fromLatin1(UA_StatusCode_name(code)))
        .arg(code,8,16,QLatin1Char('0'));
}

const UA_DataType *typeOf(const QString &kind)
{
    static const QHash<QString,int> types{
        {"Bool",UA_TYPES_BOOLEAN},{"Int16",UA_TYPES_INT16},{"UInt16",UA_TYPES_UINT16},
        {"Int32",UA_TYPES_INT32},{"UInt32",UA_TYPES_UINT32},{"Int64",UA_TYPES_INT64},
        {"UInt64",UA_TYPES_UINT64},{"Float",UA_TYPES_FLOAT},{"Double",UA_TYPES_DOUBLE},
        {"String",UA_TYPES_STRING},{"Hex",UA_TYPES_BYTESTRING}
    };
    const auto it=types.constFind(kind);
    return it==types.cend() ? nullptr : &UA_TYPES[*it];
}

UA_String view(const QByteArray &bytes)
{
    return {size_t(bytes.size()),reinterpret_cast<UA_Byte *>(const_cast<char *>(bytes.constData()))};
}

QString decode(const UA_DataValue &data,const Plc::Request &point,QString &value)
{
    if (data.hasStatus && !UA_StatusCode_isGood(data.status)) return statusText(data.status);
    if (!data.hasValue || !UA_Variant_hasScalarType(&data.value,typeOf(point.kind)))
        return "OPC UA 节点类型与变量不匹配，仅读取同类型标量";
    if (point.kind=="String" || point.kind=="Hex") {
        const auto &payload=*static_cast<const UA_String *>(data.value.data);
        if (payload.length>size_t(point.bytes)) return "OPC UA 返回长度超过变量声明，请调整字节数";
        const QByteArray bytes(reinterpret_cast<const char *>(payload.data),qsizetype(payload.length));
        value=point.kind=="String" ? QString::fromUtf8(bytes) : QString::fromLatin1(bytes.toHex(' ').toUpper());
        return {};
    }
    // UA Binary encodes numbers little-endian. Use the workbench integer scaling
    // and floating-point formatting without converting 64-bit counters to double.
    UA_ByteString encoded=UA_BYTESTRING_NULL;
    const auto code=UA_encodeBinary(data.value.data,data.value.type,&encoded);
    const auto clear=qScopeGuard([&]{UA_ByteString_clear(&encoded);});
    if (code!=UA_STATUSCODE_GOOD) return statusText(code);
    if (encoded.length!=size_t(point.bytes)) return "OPC UA 标量长度不匹配";
    QByteArray bytes(reinterpret_cast<const char *>(encoded.data),point.bytes);
    std::reverse(bytes.begin(),bytes.end());
    value=Values::format(point,bytes);
    return {};
}
}

QString OpcUaClient::prepare(const QVariantMap &row,bool write,const QString &input,Plc::Request &request)
{
    const auto address=row.value("address").toString().trimmed();
    static const QRegularExpression syntax(R"(^(?:ns=([0-9]{1,5});)?(?:i=([0-9]{1,10})|s=.+)$)");
    const auto match=syntax.match(address);
    if (!match.hasMatch() || match.captured(1).toUInt()>65535 ||
        match.captured(2).toULongLong()>0xffffffffULL || address.contains(QChar::Null))
        return "OPC UA NodeId 示例 ns=2;s=Temperature 或 ns=2;i=1001";
    request.responseTag=address.toUtf8();
    UA_NodeId id=UA_NODEID_NULL;
    const auto clear=qScopeGuard([&]{UA_NodeId_clear(&id);});
    if (UA_NodeId_parse(&id,view(request.responseTag))!=UA_STATUSCODE_GOOD || UA_NodeId_isNull(&id))
        return "无效的 OPC UA 节点地址";
    Values::configure(request,row,1);
    request.wordAligned=false;
    request.order="ABCD";
    request.write=write;
    if (!typeOf(request.kind) || request.bytes<=0 || request.bytes>65535)
        return "OPC UA 需要标量类型，字符串和字节串长度应为 1–65535";
    if (!write) return {};
    const auto error=Values::encode(request,input,request.wire);
    if (!error.isEmpty()) return error;
    request.writtenValue=Values::format(request,request.wire);
    if (request.kind=="String") {
        request.wire=input.toUtf8(); // UA strings are length-prefixed, never pad with NULs.
        request.writtenValue=input;
    } else if (request.kind!="Hex") std::reverse(request.wire.begin(),request.wire.end());
    return {};
}

struct OpcUaClient::State {
    UA_Client *client=UA_Client_new();
    Plc::Request current;
    Result result;
    bool ready=false,inactive=false;
    ~State() {
        if (client) {
            UA_Client_disconnectAsync(client);
            UA_Client_delete(client);
        }
    }
    static void complete(UA_Client *,void *context,UA_UInt32,void *response) {
        auto &s=*static_cast<State *>(context);
        auto &reply=s.result;
        reply.complete=true;
        if (s.current.write) {
            const auto &r=*static_cast<UA_WriteResponse *>(response);
            reply.error=statusText(r.responseHeader.serviceResult);
            if (reply.error.isEmpty())
                reply.error=r.resultsSize==1 ? statusText(r.results[0]) : QStringLiteral("OPC UA 写应答数量异常");
            if (reply.error.isEmpty()) reply.value=s.current.writtenValue;
            else if (r.responseHeader.serviceResult==UA_STATUSCODE_GOOD && r.resultsSize==1 &&
                     UA_StatusCode_isGood(r.results[0]))
                reply.error="OPC UA 已接受写入，需核对实际值 · "+reply.error;
            else if (r.responseHeader.serviceResult==UA_STATUSCODE_GOOD && r.resultsSize==1 &&
                     (r.results[0]==UA_STATUSCODE_BADTYPEMISMATCH || r.results[0]==UA_STATUSCODE_BADNOTWRITABLE ||
                      r.results[0]==UA_STATUSCODE_BADUSERACCESSDENIED || r.results[0]==UA_STATUSCODE_BADNODEIDUNKNOWN))
                reply.error+="，未写入";
        } else {
            const auto &r=*static_cast<UA_ReadResponse *>(response);
            reply.error=statusText(r.responseHeader.serviceResult);
            if (reply.error.isEmpty())
                reply.error=r.resultsSize==1 ? decode(r.results[0],s.current,reply.value) : QStringLiteral("OPC UA 读应答数量异常");
        }
    }
};

OpcUaClient::OpcUaClient():d(std::make_unique<State>()) {}
OpcUaClient::~OpcUaClient()=default;

QString OpcUaClient::open(const QByteArray &url,int timeout)
{
    if (!d->client) return "OPC UA 客户端初始化失败";
    auto *config=UA_Client_getConfig(d->client);
    config->timeout=UA_UInt32(timeout);
    config->securityMode=UA_MESSAGESECURITYMODE_NONE;
    config->noReconnect=true;
    config->noNewSession=true;
    config->clientContext=d.get();
    config->inactivityCallback=[](UA_Client *client) {
        static_cast<State *>(UA_Client_getContext(client))->inactive=true;
    };
    config->connectivityCheckInterval=5000;
    return statusText(UA_Client_connectAsync(d->client,url.constData()));
}

QString OpcUaClient::submit(const Plc::Request &point)
{
    d->current=point;
    UA_NodeId id=UA_NODEID_NULL;
    const auto clear=qScopeGuard([&]{UA_NodeId_clear(&id);});
    auto code=UA_NodeId_parse(&id,view(point.responseTag));
    if (code!=UA_STATUSCODE_GOOD) return statusText(code);
    if (!point.write) {
        UA_ReadValueId item{};
        item.nodeId=id;
        item.attributeId=UA_ATTRIBUTEID_VALUE;
        UA_ReadRequest read{};
        read.nodesToRead=&item;
        read.nodesToReadSize=1;
        read.timestampsToReturn=UA_TIMESTAMPSTORETURN_NEITHER;
        return statusText(__UA_Client_AsyncService(d->client,&read,&UA_TYPES[UA_TYPES_READREQUEST],
            State::complete,&UA_TYPES[UA_TYPES_READRESPONSE],d.get(),nullptr));
    }
    UA_WriteValue item{};
    item.nodeId=id;
    item.attributeId=UA_ATTRIBUTEID_VALUE;
    item.value.hasValue=true;
    const auto *type=typeOf(point.kind);
    const auto payload=view(point.wire);
    auto &v=item.value.value;
    const auto release=qScopeGuard([&]{UA_Variant_clear(&v);});
    if (point.kind=="String" || point.kind=="Hex") code=UA_Variant_setScalarCopy(&v,&payload,type);
    else {
        auto *scalar=UA_new(type);
        if (!scalar) return "OPC UA 无法分配标量";
        UA_Variant_setScalar(&v,scalar,type);
        code=UA_decodeBinary(&payload,scalar,type,nullptr);
    }
    if (code!=UA_STATUSCODE_GOOD) return statusText(code);
    UA_WriteRequest write{};
    write.nodesToWrite=&item;
    write.nodesToWriteSize=1;
    return statusText(__UA_Client_AsyncService(d->client,&write,&UA_TYPES[UA_TYPES_WRITEREQUEST],
        State::complete,&UA_TYPES[UA_TYPES_WRITERESPONSE],d.get(),nullptr));
}

QString OpcUaClient::iterate(bool &activated,Result &result)
{
    // No blocking service calls on the shared field thread. Consume results only
    // after returning from the stack, so retiring a link cannot destroy a callback.
    const auto code=UA_Client_run_iterate(d->client,0);
    UA_SessionState session;
    UA_StatusCode status;
    UA_Client_getState(d->client,nullptr,&session,&status);
    activated=session==UA_SESSIONSTATE_ACTIVATED;
    if (d->inactive) return "OPC UA 心跳超时";
    if (status!=UA_STATUSCODE_GOOD) return statusText(status);
    if (code!=UA_STATUSCODE_GOOD) return statusText(code);
    if (d->ready && !activated) return "OPC UA 会话已断开";
    d->ready=activated;
    result=std::exchange(d->result,Result{});
    return {};
}
