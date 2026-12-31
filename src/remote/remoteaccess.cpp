#include "remoteaccess.h"
#include "accountsession.h"
#include <QFutureWatcher>
#include <QtConcurrent/QtConcurrentRun>
#include <QAbstractHttpServer>
#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFileInfo>
#include <QHttpServerConfiguration>
#include <QHttpServerRequest>
#include <QHttpServerResponder>
#include <QHttpServerResponse>
#include <QJsonArray>
#include <QJsonDocument>
#include <QMetaObject>
#include <QNetworkInterface>
#include <QPasswordDigestor>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QSaveFile>
#include <QProcessEnvironment>
#include <QSet>
#include <QTcpServer>
#include <QTcpSocket>
#include <functional>
#include <algorithm>
#ifdef Q_OS_WIN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <iphlpapi.h>
#include <wincrypt.h>
#endif

using Response = QHttpServerResponse;
using Code = Response::StatusCode;
using Method = QHttpServerRequest::Method;
namespace
{
QJsonObject defaults()
{
    return {{"enabled", false}, {"bind", "127.0.0.1"}, {"port", 64001},      {"prefix", ""},
            {"proxy", ""}, {"proxyEnabled",false}, {"https", false},      {"publicOrigin", ""}, {"tunnel", false},
            {"server", ""},     {"serverPort", 7000},  {"remotePort", 16401}};
}
// Bind the stored secret to the current Windows user, never to the whole machine.
QString protectToken(QByteArray &bytes,bool encrypt)
{
#ifdef Q_OS_WIN
    DATA_BLOB input{DWORD(bytes.size()),reinterpret_cast<BYTE *>(bytes.data())},output{};
    const BOOL ok=encrypt
        ? CryptProtectData(&input,L"CommunicationWorkbench tunnel",nullptr,nullptr,nullptr,CRYPTPROTECT_UI_FORBIDDEN,&output)
        : CryptUnprotectData(&input,nullptr,nullptr,nullptr,nullptr,CRYPTPROTECT_UI_FORBIDDEN,&output);
    if (!ok) return encrypt ? "无法保护隧道令牌，设置未保存" : "当前 Windows 账号无法读取隧道令牌，请重新输入";
    bytes=QByteArray(reinterpret_cast<const char *>(output.pbData),output.cbData);
    SecureZeroMemory(output.pbData,output.cbData);
    LocalFree(output.pbData);
    return {};
#else
    Q_UNUSED(bytes)
    Q_UNUSED(encrypt)
    return "当前系统没有可用的隧道令牌保护服务";
#endif
}
bool hasRelay(const QJsonObject &o)
{
    return o["proxyEnabled"].toBool() || o["tunnel"].toBool();
}
bool remoteConfigured(const QJsonObject &o)
{
    return hasRelay(o) || !QHostAddress(o["bind"].toString()).isLoopback();
}
bool hasPassword(const QJsonObject &o)
{
    return o["hash"].toString().size()==64 && o["salt"].toString().size()==64;
}
bool wildcard(const QHostAddress &a)
{
    return a==QHostAddress::Any || a==QHostAddress::AnyIPv4 || a==QHostAddress::AnyIPv6;
}
QByteArray nonce()
{
    QByteArray bytes(32, Qt::Uninitialized);
    for (int i = 0; i < bytes.size(); i += 4)
    {
        auto v = QRandomGenerator::system()->generate();
        memcpy(bytes.data() + i, &v, 4);
    }
    return bytes.toHex();
}
QByteArray verifier(const QString &password, const QByteArray &salt)
{
    return QPasswordDigestor::deriveKeyPbkdf2(QCryptographicHash::Sha256, password.toUtf8(), salt, 210000, 32).toHex();
}
bool equal(const QByteArray &a, const QByteArray &b)
{
    if (a.size() != b.size())
        return false;
    unsigned diff = 0;
    for (qsizetype i = 0; i < a.size(); ++i)
        diff |= uchar(a[i]) ^ uchar(b[i]);
    return diff == 0;
}
Response json(const QString &error, Code status)
{
    return Response(QJsonObject{{"error", error}}, status);
}
Response withHeader(Response reply, QByteArrayView key, QByteArrayView value)
{
    auto h = reply.headers();
    h.replaceOrAppend(key, value);
    reply.setHeaders(h);
    return reply;
}
QString writeFile(const QString &path, const QByteArray &content)
{
    if (!QDir().mkpath(QFileInfo(path).absolutePath()))
        return "无法创建设置目录";
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly))
        return file.errorString();
    file.setPermissions(QFile::ReadOwner | QFile::WriteOwner);
    if (file.write(content) != content.size() || !file.commit())
        return file.errorString();
    return {};
}
bool peersMatch(const QHostAddress &peer, const QHostAddress &expected)
{
    return peer.isEqual(expected, QHostAddress::ConvertV4MappedToIPv4);
}
bool localDirectRequest(const QHttpServerRequest &r,int listeningPort)
{
    if(!r.remoteAddress().isLoopback())return false;
    const auto headers=r.headers();
    for(const auto &entry:headers.toListOfPairs()){
        const auto name=entry.first.toLower();
        if(name=="forwarded" || name.startsWith("x-forwarded-") || name=="x-real-ip" || name=="via")return false;
    }
    const QByteArray authority=r.value("host");
    if(authority.isEmpty()||authority.contains('@')||authority.contains('/')||authority.contains('\\')||authority.contains('?')||authority.contains('#'))return false;
    const QUrl local=QUrl::fromEncoded("http://"+authority,QUrl::StrictMode);
    if(!local.isValid()||local.port(80)!=listeningPort ||
        (local.host()!="localhost"&&!QHostAddress(local.host()).isLoopback()))return false;
    const auto site=r.value("sec-fetch-site").toLower();
    if(!site.isEmpty() && site!="none" && site!="same-origin")return false;
    const auto header=r.value("origin");
    if(header.isEmpty())return true;
    const QUrl origin=QUrl::fromEncoded(header,QUrl::StrictMode);
    return origin.isValid() && origin.scheme()=="http" && origin.host()==local.host() && origin.port(80)==listeningPort
        && origin.userInfo().isEmpty() && origin.path().isEmpty() && !origin.hasQuery() && !origin.hasFragment();
}
QString saveAccess(const QString &path,QJsonObject options)
{
    auto value=options.take("token").toString().toUtf8();
    if (!value.isEmpty()) {
        if (value.contains('\0')) return "隧道令牌包含无效字符";
        if (auto error=protectToken(value,true);!error.isEmpty()) return error;
        options["tokenDpapi"]=QString::fromLatin1(value.toBase64());
    }
    return writeFile(path,QJsonDocument(options).toJson());
}

QStringList proxies(const QString &setting)
{
    return setting.split(QRegularExpression("[,;\\s]+"), Qt::SkipEmptyParts);
}
} // namespace
class RemoteHttpServer final : public QAbstractHttpServer
{
  public:
    using Handler = std::function<Response(const QHttpServerRequest &,RemoteAccess::Deferred &,RemoteAccess::Stream &)>;
    explicit RemoteHttpServer(Handler handler) : m_handler(std::move(handler))
    {
    }
    bool handleRequest(const QHttpServerRequest &req, QHttpServerResponder &tx) override
    {
        RemoteAccess::Deferred deferred;
        RemoteAccess::Stream stream;
        auto reply = m_retired ? Response(Code::Gone) : m_handler(req,deferred,stream);
        if (stream) stream(std::move(tx));
        else if (deferred) {
            auto responder=std::make_shared<QHttpServerResponder>(std::move(tx));
            deferred([responder](Response result){ send(*responder,std::move(result)); });
        } else send(tx,std::move(reply));
        return true;
    }
    static void send(QHttpServerResponder &tx,Response reply)
    {
        auto h = reply.headers();
        h.replaceOrAppend("Cache-Control", "no-store");
        h.replaceOrAppend("X-Content-Type-Options", "nosniff");
        h.replaceOrAppend("Referrer-Policy", "no-referrer");
        h.replaceOrAppend("Content-Security-Policy",
                          "default-src 'self'; script-src 'self'; style-src 'self'; object-src 'none'; frame-ancestors "
                          "'none'; base-uri 'none'; form-action 'self'");
        reply.setHeaders(h);
        tx.sendResponse(reply);
    }
    void missingHandler(const QHttpServerRequest &, QHttpServerResponder &tx) override
    {
        tx.sendResponse(Response(Code::NotFound));
    }
    void retire(){m_retired=true;}

  private:
    Handler m_handler;
    bool m_retired=false;
};
// QHttpServerResponder has no peer-disconnected signal. Keep non-owning
// references to accepted TCP sockets so a closed tab releases its stream slot.
class ClientServer final : public QTcpServer
{
    QSet<QTcpSocket*> peers;
    void incomingConnection(qintptr descriptor) override
    {
        auto *peer=new QTcpSocket(this);
        if (!peer->setSocketDescriptor(descriptor)) {delete peer;return;}
        peers.insert(peer);
        connect(peer,&QObject::destroyed,this,[this,peer]{peers.remove(peer);});
        addPendingConnection(peer);
    }
public:
    QTcpSocket *match(const QHttpServerRequest &request) const
    {
        for (auto *peer:peers)
            if (peer->state()==QAbstractSocket::ConnectedState &&
                peer->peerPort()==request.remotePort() && peer->localPort()==request.localPort() &&
                peer->peerAddress()==request.remoteAddress() && peer->localAddress()==request.localAddress())
                return peer;
        return nullptr;
    }
};

struct RemoteAccess::Listener
{
    explicit Listener(RemoteHttpServer::Handler handler) : http(std::move(handler))
    {
    }
    RemoteHttpServer http;
    // QAbstractHttpServer owns the sockets. Remember their original endpoints for rollback.
    struct Endpoint {
        ClientServer *socket;
        QHostAddress address;
        quint16 port;
    };
    QList<Endpoint> endpoints;
    QHostAddress localHost;
    quint16 localPort = 0;

    bool listen(const QHostAddress &address, quint16 port, QString &error)
    {
        auto socket=std::make_unique<ClientServer>();
        if(!socket->listen(address,port)){
            error=socket->errorString();
            return false;
        }
        if(!http.bind(socket.get())){
            error="无法绑定 Web 服务";
            return false;
        }
        endpoints.append(Endpoint{socket.get(),address,socket->serverPort()});
        socket.release();
        return true;
    }
    void close()
    {
        for(const auto &ep:endpoints)ep.socket->close();
    }
    bool reopen()
    {
        for(const auto &ep:endpoints){
            if(!ep.socket->listen(ep.address,ep.port)){
                close();
                return false;
            }
        }
        return true;
    }
};
RemoteAccess::RemoteAccess(const QString &settingsFile, QObject *parent)
    : QObject(parent), m_file(settingsFile), m_status("未启用"), m_tunnelStatus("未启用"), m_options(defaults())
{
    m_revision=QString::fromLatin1(nonce());
    m_publish.setInterval(60);
    connect(&m_publish,&QTimer::timeout,this,&RemoteAccess::publish);
    m_timer.setInterval(10000);
    connect(&m_timer, &QTimer::timeout, this, &RemoteAccess::expire);
    m_restart.setSingleShot(true);
    m_restart.setInterval(5000);
    connect(&m_restart, &QTimer::timeout, this, &RemoteAccess::startTunnel);
    connect(&m_frpc, &QProcess::started, this, [this] {
        m_tunnelStatus = "客户端已启动";
        emit changed();
    });
    connect(&m_frpc, &QProcess::readyReadStandardOutput, this, [this] {
        while (m_frpc.canReadLine())
        {
            const auto line = m_frpc.readLine().toLower();
            QString status;
            if (line.contains("start proxy success"))
                status = "隧道就绪";
            else if (line.contains("login to server success"))
                status = "已登录 frps";
            else if (line.contains("failed") || line.contains("error"))
                status = "连接失败，客户端正在重试";
            if (!status.isEmpty() && status != m_tunnelStatus)
            {
                m_tunnelStatus = status;
                emit changed();
            }
        }
    });
    connect(&m_frpc, &QProcess::errorOccurred, this, [this](QProcess::ProcessError) {
        if (m_tunnelWanted)
        {
            m_tunnelStatus = m_frpc.errorString();
            m_restart.start();
            emit changed();
        }
    });
    connect(&m_frpc, &QProcess::finished, this, [this](int code, QProcess::ExitStatus) {
        if (m_tunnelWanted)
        {
            m_tunnelStatus = QString("客户端已退出（%1），5 秒后重试").arg(code);
            m_restart.start();
            emit changed();
        }
    });
}
RemoteAccess::~RemoteAccess()
{
    closeStreams();
    stopTunnel();
}
QVariantMap RemoteAccess::settings() const
{
    auto o = m_options;
    o.insert("hasPassword", hasPassword(o));
    o.insert("remoteConfigured",remoteConfigured(o));
    o.insert("hasToken", !o.value("token").toString().isEmpty());
    o.remove("hash");
    o.remove("salt");
    o.remove("token");
    return o.toVariantMap();
}
QVariantList RemoteAccess::lanInterfaces() const
{
    // Enumerate locally even when listening only on loopback. No network probes.
    QSet<int> gateways;
#ifdef Q_OS_WIN
    PMIB_IPFORWARD_TABLE2 routes = nullptr;
    if (GetIpForwardTable2(AF_INET, &routes) == NO_ERROR)
    {
        for (ULONG i = 0; i < routes->NumEntries; ++i)
        {
            const auto &route = routes->Table[i];
            if (route.DestinationPrefix.PrefixLength == 0 && route.NextHop.Ipv4.sin_addr.s_addr != 0)
                gateways.insert(int(route.InterfaceIndex));
        }
        FreeMibTable(routes);
    }
#endif
    QVariantList result;
    const auto interfaces = QNetworkInterface::allInterfaces();
    for (const auto &adapter : interfaces)
    {
        const auto flags = adapter.flags();
        if (!flags.testFlag(QNetworkInterface::IsUp) || !flags.testFlag(QNetworkInterface::IsRunning)
            || flags.testFlag(QNetworkInterface::IsLoopBack) || flags.testFlag(QNetworkInterface::IsPointToPoint)
            || adapter.type() == QNetworkInterface::Virtual)
            continue;
        const auto entries = adapter.addressEntries();
        for (const auto &entry : entries)
        {
            const auto ip = entry.ip();
            if (ip.protocol() != QAbstractSocket::IPv4Protocol || !ip.isPrivateUse())
                continue;
            result.append(QVariantMap{{"name", adapter.humanReadableName()}, {"ip", ip.toString()},
                                      {"wifi", adapter.type() == QNetworkInterface::Wifi},
                                      {"gateway", gateways.contains(adapter.index())}});
        }
    }
    return result;
}

QStringList RemoteAccess::addresses() const
{
    QStringList list;
    if (!m_listener)
        return list;
    const auto appendUrl = [&](const QHostAddress &address, quint16 port){
        QUrl u;
        u.setScheme("http");
        u.setHost(address.toString());
        u.setPort(port);
        u.setPath(m_options["prefix"].toString()+"/");
        list << u.toString();
    };
    appendUrl(m_listener->localHost,m_listener->localPort);
    if (m_options["https"].toBool())
    {
        QUrl origin(m_options["publicOrigin"].toString());
        if (!origin.isEmpty())
        {
            origin.setPath(m_options["prefix"].toString() + "/");
            list << origin.toString();
        }
        return list;
    }
    const auto &primary=m_listener->endpoints.first();
    const auto address=primary.address;
    QList<QHostAddress> addresses;
    if (wildcard(address))
    {
        addresses = QNetworkInterface::allAddresses();
    }
    else
        addresses = {address};
    for (const auto &a : addresses)
    {
        if (a.isLoopback() || a.isLinkLocal() || (address == QHostAddress::AnyIPv4 && a.protocol() != QAbstractSocket::IPv4Protocol) ||
            (address == QHostAddress::AnyIPv6 && a.protocol() != QAbstractSocket::IPv6Protocol))
            continue;
        appendUrl(a,primary.port);
    }
    list.removeDuplicates();
    return list;
}
QString RemoteAccess::validate(const QJsonObject &o) const
{
    const auto portOk = [](int p) { return p >= 1 && p <= 65535; };
    if (!portOk(o["port"].toInt()) || QHostAddress(o["bind"].toString()).isNull())
        return "请填写有效的监听 IP 和端口";
    const auto prefix = o["prefix"].toString();
    static const QRegularExpression paths("^(?:/[A-Za-z0-9_-]+)*$");
    if (!paths.match(prefix).hasMatch())
        return "子路径示例为 /workbench，末尾不加斜杠";
    const auto trusted = proxies(o["proxy"].toString());
    for (const auto &ip : trusted)
        if (QHostAddress(ip).isNull())
            return "请填写可信反向代理的 IP，多个地址用逗号分隔";
    if (o["https"].toBool() && (!o["proxyEnabled"].toBool()||trusted.isEmpty()))
        return "强制 HTTPS 需要配置负责 TLS 的可信代理";
    const QUrl origin(o["publicOrigin"].toString(), QUrl::StrictMode);
    if (!origin.isEmpty() &&
        (!origin.isValid() || origin.scheme() != "https" || origin.host().isEmpty() || !origin.userInfo().isEmpty() ||
         origin.hasQuery() || origin.hasFragment() || (!origin.path().isEmpty() && origin.path() != "/")))
        return "公网入口示例为 https://workshop.example.com";
    if (o["enabled"].toBool() && remoteConfigured(o) && !hasPassword(o))
        return "远程访问需要口令，请先在「访问口令」中设置并保存";
    if (o["server"].toString().contains("{{"))return "服务器地址含无效字符";
    if (o["tunnel"].toBool() && (!portOk(o["serverPort"].toInt()) || !portOk(o["remotePort"].toInt()) ||
                                 o["server"].toString().trimmed().isEmpty()))
        return "请填写 frps 主机、端口和映射端口";
    return {};
}
std::unique_ptr<RemoteAccess::Listener> RemoteAccess::makeListener(const QJsonObject &o, QString &error)
{
    auto result = std::make_unique<Listener>([this](const QHttpServerRequest &r,Deferred &pending,Stream &stream) {
        const bool hsts=m_options["https"].toBool()&&forwardedSecure(r);
        auto reply=handle(r,pending,stream);
        if (hsts && pending) pending=[start=std::move(pending)](Send done) {
            start([done](Response result){ done(withHeader(std::move(result),"Strict-Transport-Security","max-age=2592000")); });
        };
        return hsts?withHeader(std::move(reply),"Strict-Transport-Security","max-age=2592000"):std::move(reply);
    });
    QHttpServerConfiguration cfg;
#if QT_VERSION >= QT_VERSION_CHECK(6, 11, 0)
    cfg.setMaximumBodySize(4 * 1024 * 1024);
    cfg.setMaximumTotalHeaderSize(16384);
    cfg.setMaximumUrlSize(2048);
#endif
    cfg.setKeepAliveTimeout(std::chrono::seconds(15));
    result->http.setConfiguration(cfg);
    const QHostAddress address(o["bind"].toString());
    const auto port=quint16(o["port"].toInt());
    if(!result->listen(address,port,error))return {};
    // A relay may connect from loopback without forwarding any HTTP headers.
    // Its configured port must never grant a local session. Bind the direct URL separately.
    const bool relay=hasRelay(o);
    if(!relay && (address.isLoopback() || wildcard(address))){
        result->localHost=address.isLoopback()?address:QHostAddress(
            address==QHostAddress::AnyIPv6?QHostAddress::LocalHostIPv6:QHostAddress::LocalHost);
        result->localPort=port;
    }else{
        result->localHost=QHostAddress::LocalHost;
        if(!result->listen(result->localHost,relay?0:port,error)){
            error="本机入口监听失败："+error;
            return {};
        }
        result->localPort=result->endpoints.last().port;
    }
    return result;
}
void RemoteAccess::restore()
{
    QFile f(m_file);
    if (!f.exists())
        return;
    if (!f.open(QIODevice::ReadOnly))
    {
        m_status = f.errorString();
        emit changed();
        return;
    }
    auto doc = QJsonDocument::fromJson(f.readAll());
    f.close();
    if (!doc.isObject())
    {
        m_status = "访问设置损坏，请重新设置";
        emit changed();
        return;
    }
    for (const auto &k : defaults().keys())
        if (doc.object().contains(k))
            m_options[k] = doc.object()[k];
    for (const auto &k : {"hash", "salt", "token"})
        m_options[k] = doc.object()[k];
    if(!doc.object().contains("proxyEnabled"))
        m_options["proxyEnabled"]=!m_options["proxy"].toString().trimmed().isEmpty();
    const auto oldConfig=m_file+".frpc.json";
    if (QFileInfo::exists(oldConfig) && !QFile::remove(oldConfig)) {
        m_status="无法清理旧隧道配置，请检查文件权限";
        emit changed();
        return;
    }
    if (doc.object().contains("tokenDpapi")) {
        auto data=QByteArray::fromBase64(doc.object()["tokenDpapi"].toString().toLatin1(),QByteArray::AbortOnBase64DecodingErrors);
        const auto error=protectToken(data,false);
        if (!error.isEmpty() || data.isEmpty()) {
            m_tokenUnavailable=true;
            m_status=error.isEmpty() ? "隧道令牌无效，请重新输入" : error;
            emit changed();
            return;
        }
        m_options["token"]=QString::fromUtf8(data);
    } else if (!m_options["token"].toString().isEmpty()) {
        if (const auto error=saveAccess(m_file,m_options);!error.isEmpty()) {
            m_status=error;
            emit changed();
            return;
        }
    }
    if (m_options["enabled"].toBool())
    {
        QString error = validate(m_options);
        if (error.isEmpty())
            m_listener = makeListener(m_options, error);
        m_status = m_listener ? QStringLiteral("监听中") : error;
        if (m_listener)
        {
            m_timer.start();
            startTunnel();
        }
    }
    emit changed();
}
QString RemoteAccess::apply(const QVariantMap &options, const QString &password)
{
    if (m_tokenUnavailable && options.value("token").toString().isEmpty())
        return "原令牌无法解密，请先重新输入隧道令牌";
    auto o = m_options;
    for (const auto &key : defaults().keys())
        if (options.contains(key))
            o[key] = QJsonValue::fromVariant(options[key]);
    if (!password.isEmpty())
    {
        if(password.size()<4 || password.size()>4096)return "访问口令需为 4 至 4096 个字符";
        auto salt = nonce();
        o["salt"] = QString::fromLatin1(salt);
        o["hash"] = QString::fromLatin1(verifier(password, salt));
    }
    if (options.contains("token"))
        o["token"] = options.value("token").toString();
    if(options.contains("proxy") && !options.contains("proxyEnabled"))
        o["proxyEnabled"]=!o["proxy"].toString().trimmed().isEmpty();
    if(options.contains("revision") && options.value("revision").toString()!=m_revision)return "访问设置已被其他用户修改，请重新核对";
    if(options.value("clearPassword").toBool()){
        if(o["enabled"].toBool() && remoteConfigured(o))return "远程访问已启用，请先停用远程入口或停止浏览器服务";
        o.remove("hash");o.remove("salt");
    }
    if(o==m_options && o["enabled"].toBool()==isListening())return {};
    QString error = validate(o);
    if (!error.isEmpty())
        return error;
    if (o["enabled"].toBool() && o["tunnel"].toBool() &&
        !QFileInfo::exists(QCoreApplication::applicationDirPath() + "/frpc.exe"))
        return "请将 frpc.exe 放入程序目录";
    const bool replace = o["enabled"].toBool() && (!m_listener || o["bind"] != m_options["bind"] ||
        o["port"] != m_options["port"] || hasRelay(o)!=hasRelay(m_options));
    std::unique_ptr<Listener> next;
    const bool overlap = replace && m_listener && (o["port"] == m_options["port"] ||
                                                   o["port"].toInt()==m_listener->localPort);
    if (overlap)
        m_listener->close();
    const auto retire = [this] {
        closeStreams();
        // Keep the HTTP responder alive until the settings request has returned.
        std::shared_ptr<Listener> former(std::move(m_listener));
        former->close();
        former->http.retire();
        QTimer::singleShot(std::chrono::seconds(16),this,[former]{});
    };
    const auto rollback = [&] {
        if (overlap && !m_listener->reopen()){
            retire();
            stopTunnel();
            m_timer.stop();
            for(const auto &key:m_sessions.keys())endSession(key);
            m_status="原监听地址恢复失败，请检查端口后重新保存";
            error+="。"+m_status;
            emit changed();
        }
    };
    if (replace)
    {
        next = makeListener(o, error);
        if (!next)
        {
            rollback();
            return error;
        }
    }
    error = saveAccess(m_file,o);
    if (!error.isEmpty())
    {
        next.reset();
        rollback();
        return error;
    }
    const char *securityKeys[]={"enabled","bind","port","prefix","proxy","proxyEnabled","https","publicOrigin","tunnel"};
    const bool revoke=std::any_of(std::begin(securityKeys),std::end(securityKeys),[&](auto k){return m_options[k]!=o[k];});
    const bool passwordChanged=m_options["hash"]!=o["hash"] || m_options["salt"]!=o["salt"];
    if(revoke || passwordChanged)
        for(const auto &key:m_sessions.keys())
            if(revoke || !m_sessions.value(key).local)endSession(key);
    stopTunnel();
    m_tokenUnavailable=false;
    m_options = o;
    m_revision=QString::fromLatin1(nonce());
    if(m_listener && (replace || !o["enabled"].toBool()))retire();
    if (replace)
        m_listener = std::move(next);
    m_attempts.clear();
    if (m_listener)
    {
        m_timer.start();
        startTunnel();
    }
    else
        m_timer.stop();
    m_status = m_listener ? "监听中" : "未启用";
    emit changed();
    return {};
}
QJsonObject RemoteAccess::invoke(const QString &action, const QJsonObject &args)
{
    QVariant result;
    if (!m_bridge ||
        !QMetaObject::invokeMethod(m_bridge, "remoteRequest", Qt::DirectConnection, Q_RETURN_ARG(QVariant, result),
                                   Q_ARG(QVariant, QVariant(action)), Q_ARG(QVariant, QVariant(args.toVariantMap()))))
        return {{"error", "工程尚未就绪"}};
    if (result.canConvert<QJSValue>())
        result = result.value<QJSValue>().toVariant();
    return QJsonObject::fromVariantMap(result.toMap());
}
void RemoteAccess::endSession(const QByteArray &key)
{
    // An empty filter is reserved for closing the whole listener.
    if (key.isEmpty()) return;
    closeStreams(key);
    if (m_sessions.remove(key))
        invoke("release",
               {{"owner", QString::fromLatin1(QCryptographicHash::hash(key, QCryptographicHash::Sha256).toHex())}});
}
// Share only public telemetry. Receipts, raw traffic and user data
// stay on the per-session state API. Bound the lifetime and bytes per stream.
void RemoteAccess::closeStreams(const QByteArray &key)
{
    for(auto it=m_subscribers.begin();it!=m_subscribers.end();) {
        if (!key.isEmpty() && it->key!=key) {++it;continue;}
        QObject::disconnect(it->disconnect);
        it->tx->writeEndChunked({});
        it=m_subscribers.erase(it);
    }
    if (m_subscribers.isEmpty()) m_publish.stop();
}

void RemoteAccess::publish()
{
    const auto now=QDateTime::currentMSecsSinceEpoch();
    for(auto it=m_subscribers.begin();it!=m_subscribers.end();) {
        auto session=m_sessions.constFind(it->key);
        if (session==m_sessions.cend() || session->expires<=now || it->deadline<=now || it->bytes>=2*1024*1024) {
            QObject::disconnect(it->disconnect);
            it->tx->writeEndChunked({});
            it=m_subscribers.erase(it);
        } else ++it;
    }
    if (m_subscribers.isEmpty()) {m_publish.stop();return;}
    const auto version=m_bridge ? m_bridge->property("liveVersion").toString() : QString{};
    QByteArray data;
    if (!version.isEmpty() && version!=m_lastRevision) {
        const auto delta=invoke("live",{{"prior",m_lastRevision}});
        if (!delta.contains("version")) {closeStreams();return;}
        m_lastRevision=delta["version"].toString();
        const auto bytes=QJsonDocument(delta).toJson(QJsonDocument::Compact);
        data=bytes.size()<=512*1024 ? "data: "+bytes+"\n\n" : QByteArray(R"(data: {"refresh":true})" "\n\n");
    } else if (now>=m_pingAt) data=": keepalive\n\n";
    if (data.isEmpty()) return;
    m_pingAt=now+5000;
    for(auto &watch:m_subscribers){
        watch.tx->writeChunk(data);
        watch.bytes+=data.size();
    }
}

void RemoteAccess::expire()
{
    const auto now = QDateTime::currentMSecsSinceEpoch();
    for (const auto &key : m_sessions.keys())
        if (m_sessions.value(key).expires <= now)
            endSession(key);
    for (auto it = m_attempts.begin(); it != m_attempts.end();)
    {
        if (it->expires <= now)
            it = m_attempts.erase(it);
        else
            ++it;
    }
}
QJsonObject RemoteAccess::overview(bool local) const
{
    auto result=QJsonObject::fromVariantMap(settings());
    result["revision"]=m_revision;
    result["status"]=m_status;
    result["tunnelStatus"]=m_tunnelStatus;
    auto urls=addresses();
    if(!local && !urls.isEmpty())urls.removeFirst(); // The direct URL only works on the host.
    result["addresses"]=QJsonArray::fromStringList(urls);
    result["frpcInstalled"]=QFileInfo::exists(QCoreApplication::applicationDirPath()+"/frpc.exe");
    result["qtVersion"]=QString::fromLatin1(qVersion());
    return result;
}
bool RemoteAccess::forwardedSecure(const QHttpServerRequest &r) const
{
    if(!m_options["proxyEnabled"].toBool() || r.value("x-forwarded-proto").trimmed().toLower()!="https")return false;
    for(const auto &ip:proxies(m_options["proxy"].toString()))
        if(peersMatch(r.remoteAddress(),QHostAddress(ip)))return true;
    return false;
}
void RemoteAccess::setAccounts(AccountSession *accounts)
{
    m_accounts=accounts;
    connect(accounts,&AccountSession::credentialsChanged,this,[this] {
        ++m_accountEpoch;
        for (const auto &key:m_sessions.keys())
            if (!m_sessions.value(key).local) endSession(key);
    });
}
QJsonObject RemoteAccess::Session::info() const
{
    return {{"csrf",QString::fromLatin1(csrf)},{"localSession",local},{"actor",actor},{"role",role},
            {"canOperate",permits("write")},{"canConfigure",permits("configure")}};
}
bool RemoteAccess::Session::permits(const QString &kind) const
{
    if (local || role=="管理员" || kind=="trendQuery" || kind=="trendResult") return true;
    if (kind=="accessSettings") return false;
    if (role=="工程师") return true;
    static const QSet<QString> operations{"read","write","batchConnection","connect","disconnect",
        "startPreview","resetPreview","command","parameter","ack","cancelHold"};
    return role=="操作员" && operations.contains(kind);
}

Response RemoteAccess::handle(const QHttpServerRequest &r,Deferred &defer,Stream &stream)
{
    if (r.url().toEncoded().size() > 2048)
        return json("请求地址过长", Code::UriTooLong);
    if (r.body().size() > 4 * 1024 * 1024)
        return json("请求体超过限制", Code::PayloadTooLarge);
    if(!m_listener)return json("浏览器服务已关闭",Code::Forbidden);
    const bool local=r.localPort()==m_listener->localPort && r.localAddress().isLoopback();
    if(local && !localDirectRequest(r,m_listener->localPort))
        return json("请从本机地址直接访问",Code::Forbidden);
    if(!local && (!remoteConfigured(m_options) || !hasPassword(m_options)))
        return json("未启用远程访问",Code::Forbidden);
    const auto prefix = m_options["prefix"].toString();
    QString path = r.url().path();
    if (!prefix.isEmpty() && path == prefix)
        return withHeader(Response(Code::TemporaryRedirect), "Location", (prefix + "/").toUtf8());
    if (!path.startsWith(prefix + "/"))
        return Response(Code::NotFound);
    path = path.mid(prefix.size());
    const bool secure=forwardedSecure(r);
    if (!local && m_options["https"].toBool() && !secure)
    {
        QUrl url(m_options["publicOrigin"].toString());
        if (url.isEmpty() || r.method() != Method::Get)
            return json("请使用可信代理上的 HTTPS 地址", Code::Forbidden);
        url.setPath(prefix + path);
        return withHeader(Response(Code::TemporaryRedirect), "Location", url.toEncoded());
    }
    if (r.method() == Method::Get) {
        static const QStringList pages{"mes","lines","devices","variables","templates","log","settings","raw-tcp"};
        QString page = path.mid(1);
        if (page.endsWith('/')) page.chop(1);
        if (pages.contains(page)) {
            QUrl location;
            location.setPath(prefix + "/");
            location.setQuery(r.url().query(QUrl::FullyEncoded), QUrl::StrictMode);
            location.setFragment(page == "raw-tcp" ? "variables" : page);
            return withHeader(Response(Code::TemporaryRedirect), "Location", location.toEncoded());
        }
    }
    if (r.method() == Method::Get &&
        (path == "/" || path == "/app.js" || path == "/app.css" || path == "/shell.js" || path == "/engineering.js" || path=="/settings.js" ||
         path=="/session.js" || path=="/runtime.js" || path=="/forms.js" || path=="/devices.js" ||
         path=="/variables.js" || path=="/raw.js" || path=="/mes.js" || path=="/logs.js" ||
         path=="/palettes.js" || path=="/appearance.js" || path=="/endpoints.js" || path=="/monitors.js" || path=="/variable-tooltip.js" || path=="/live.js" || path=="/trend-plot.js" || path=="/trends.js" ||
         path=="/workbench.svg" || path=="/favicon.svg" ||
         path=="/wallpapers/blue-collage.png" || path=="/wallpapers/sakura-station.png" || path=="/wallpapers/comet-sky.jpg" ||
         path=="/wallpapers/street-graffiti.jpg" || path=="/wallpapers/azure-gaze.jpg" || path=="/wallpapers/asuka-shadow.jpg" ||
         path=="/wallpapers/ink-newspaper.jpg" || path=="/wallpapers/crimson-katana.jpg" || path=="/wallpapers/violet-slash.jpg" ||
         path=="/wallpapers/sky-mirror-train.jpg" || path=="/wallpapers/seaside-bookstore.jpg" || path=="/wallpapers/summer-coastal.jpg" ||
         path=="/wallpapers/starry-town.jpg"))
    {
        const QString file = path == "/" ? "index.html" : path.mid(1);
        QFile f(":/ui/remote/" + file);
        if (!f.open(QIODevice::ReadOnly))
            return Response(Code::NotFound);
        return Response(path == "/"            ? "text/html; charset=utf-8"
                        : path.endsWith(".png") ? "image/png"
                        : path.endsWith(".jpg") ? "image/jpeg"
                        : path.endsWith(".svg") ? "image/svg+xml"
                        : path.endsWith(".js") ? "text/javascript; charset=utf-8"
                                               : "text/css; charset=utf-8",
                        f.readAll());
    }
    const bool post = r.method() == Method::Post;
    if (post && !r.value("content-type").toLower().startsWith("application/json"))
        return json("需要 JSON 请求", Code::UnsupportedMediaType);
    if (post && r.value("sec-fetch-site").toLower() == "cross-site")
        return json("来源不匹配", Code::Forbidden);
    QJsonObject body;
    if (post)
    {
        const auto doc = QJsonDocument::fromJson(r.body());
        if (!doc.isObject())
            return json("JSON 无效", Code::BadRequest);
        body = doc.object();
    }
    const auto now = QDateTime::currentMSecsSinceEpoch();
    const auto cookieTail = "; HttpOnly; SameSite=Strict; Path=" + (prefix + "/").toUtf8() + (secure ? "; Secure" : "");
    const QByteArray cookieName=local?"wb_local_"+QByteArray::number(r.localPort())+"=":QByteArray("wb_session=");
    QByteArray key;
    for (auto part : r.value("cookie").split(';'))
    {
        part = part.trimmed();
        if (part.startsWith(cookieName))
        {
            key = part.mid(cookieName.size());
            break;
        }
    }
    // A session remains limited to its original trust boundary on every API request.
    if(m_sessions.contains(key) && m_sessions.value(key).local!=local)key.clear();
    const bool openingLocal=local && path=="/api/session" && r.method()==Method::Get &&
        r.value("x-workbench-client")=="session" && (!m_sessions.contains(key)||m_sessions.value(key).expires<=now);
    if ((path == "/api/login" && post) || openingLocal)
    {
        expire();
        const auto peer = r.remoteAddress();
        if(!openingLocal && local)return json("本机浏览器可直接打开工作台",Code::Forbidden);
        if (!openingLocal && m_attempts.value(peer).count >= 8)
            return json("连续登录失败，请稍后重试", Code::TooManyRequests);
        const auto actor=body.value("account").toString().trimmed();
        const auto password=body.value("password").toString();
        const auto open=[this,local,key,cookieName,cookieTail,peer](QString name,QString role) {
            endSession(key);
            const auto id=nonce();
            Session session{nonce(),QDateTime::currentMSecsSinceEpoch()+8LL*3600000,local,name,role};
            m_sessions.insert(id,session);
            invoke("audit",{{"actor",name},{"role",role},{"ip",peer.toString()},{"action","登录"}});
            return withHeader(Response(session.info()),"Set-Cookie",cookieName+id+cookieTail);
        };
        if (openingLocal) return open("本机浏览器","本机");
        if (password.isEmpty() || password.size()>4096 || actor.size()>32)
            return json("账号或口令无效",Code::Unauthorized);
        if (m_verifying.contains(peer) || m_verifying.size()>=4) return json("正在验证，请稍后重试",Code::TooManyRequests);
        const auto epoch=m_accountEpoch;
        const auto revision=m_revision;
        const auto options=m_options;
        const auto verify=!actor.isEmpty() && m_accounts ? m_accounts->remoteLogin(actor,password) :
            std::function<QVariantMap()>([options,password,actor]()->QVariantMap {
                if (!actor.isEmpty() || !equal(verifier(password,options["salt"].toString().toLatin1()),
                        options["hash"].toString().toLatin1())) return {};
                return {{"actor","共享巡检"},{"role","员工"}};
            });
        m_verifying.insert(peer);
        defer=[this,verify,peer,epoch,revision,open](Send done) {
            auto *watcher=new QFutureWatcher<QVariantMap>(this);
            connect(watcher,&QFutureWatcher<QVariantMap>::finished,this,[=] {
                const auto identity=watcher->result();
                watcher->deleteLater();
                m_verifying.remove(peer);
                if (m_revision!=revision || epoch!=m_accountEpoch || !m_listener)
                    return done(json("登录设置已变更，请重试",Code::Unauthorized));
                if (identity.isEmpty()) {
                    auto &failed=m_attempts[peer];
                    ++failed.count;
                    failed.expires=QDateTime::currentMSecsSinceEpoch()+60000;
                    invoke("audit",{{"actor","未登录"},{"ip",peer.toString()},{"action","身份验证失败"},{"failed",true}});
                    return done(json("账号或口令不正确，或账号已停用",Code::Unauthorized));
                }
                m_attempts.remove(peer);
                done(open(identity["actor"].toString(),identity["role"].toString()));
            });
            watcher->setFuture(QtConcurrent::run(verify));
        };
        return Response(Code::Accepted);
    }
    auto session = m_sessions.find(key);
    if (session == m_sessions.end() || session->expires <= now)
    {
        endSession(key);
        return json("请登录", Code::Unauthorized);
    }
    if (post && !equal(session->csrf, r.value("x-workbench-csrf")))
        return json("会话校验失败，请刷新", Code::Forbidden);
    if (path=="/api/events" && r.method()==Method::Get) {
        if (!equal(session->csrf,r.value("x-workbench-csrf"))) return json("会话校验失败",Code::Forbidden);
        if (m_subscribers.size()>=32 || std::count_if(m_subscribers.cbegin(),m_subscribers.cend(),
                [&key](const Subscriber &s){return s.key==key;})>=6)
            return json("实时连接已满，请使用增量轮询",Code::TooManyRequests);
        QPointer<QTcpSocket> peer;
        if (m_listener) for (const auto &ep:m_listener->endpoints) {
            peer=ep.socket->match(r);
            if (peer) break;
        }
        stream=[this,key,now,secure,peer](QHttpServerResponder &&response){
            auto tx=std::make_shared<QHttpServerResponder>(std::move(response));
            QHttpHeaders headers;
            headers.append("Content-Type","text/event-stream");
            headers.append("Cache-Control","no-store, no-transform");
            headers.append("X-Accel-Buffering","no");
            headers.append("X-Content-Type-Options","nosniff");
            if (secure) headers.append("Strict-Transport-Security","max-age=2592000");
            tx->writeBeginChunked(headers);
            tx->writeChunk(": ready\n\n");
            Subscriber subscriber{key,now+20000,0,tx,{}};
            if (peer) {
                std::weak_ptr<QHttpServerResponder> target=tx;
                subscriber.disconnect=connect(peer,&QTcpSocket::disconnected,this,[this,target]{
                    if (const auto closed=target.lock()) {
                        m_subscribers.removeIf([&](const Subscriber &s){return s.tx==closed;});
                        if (m_subscribers.isEmpty()) m_publish.stop();
                    }
                },Qt::QueuedConnection);
            }
            m_subscribers.append(std::move(subscriber));
            if (!m_publish.isActive()) {m_lastRevision.clear();m_publish.start();}
        };
        return Response(Code::Ok);
    }
    if (path == "/api/session" && !post && r.method() == Method::Get)
        return Response(session->info());
    const QJsonObject identity{{"request",QString::fromLatin1(nonce().left(16))},{"actor",session->actor},{"role",session->role},{"ip",r.remoteAddress().toString()}};
    const auto audit=[this,identity](const QString &action,bool failed=false) {
        auto entry=identity;
        entry["action"]=action;
        entry["failed"]=failed;
        invoke("audit",entry);
    };
    if (path == "/api/logout" && post)
    {
        audit("退出登录");
        endSession(key);
        return withHeader(Response(QJsonObject{{"ok", true}}), "Set-Cookie", cookieName+"; Max-Age=0" + cookieTail);
    }
    if(path=="/api/settings" && post){
        if(!session->permits("accessSettings")) {
            audit("拒绝修改访问设置",true);
            return json("访问设置仅限管理员",Code::Forbidden);
        }
        if(local)return json("本机免登录时，请在 Qt 工作台桌面管理访问设置",Code::Forbidden);
        if(body["revision"].toString()!=m_revision)return json("访问设置已被修改，请重新打开后核对",Code::Conflict);
        QVariantMap changes;
        const QString section=body["section"].toString();
        QStringList keys;
        if(section=="listen")keys={"enabled","bind","port"};
        else if(section=="proxy")keys={"prefix","proxyEnabled","proxy","https","publicOrigin"};
        else if(section=="tunnel")keys={"tunnel","server","serverPort","remotePort","token"};
        else if(section!="password")return json("访问设置分区无效",Code::BadRequest);
        const auto fields=body["values"].toObject();
        for(const auto &name:keys)if(fields.contains(name))changes.insert(name,fields[name].toVariant());
        if(section=="password" && fields["password"].toString().isEmpty())return json("请输入新口令",Code::BadRequest);
        const auto error=apply(changes,section=="password"?fields["password"].toString():QString{});
        audit("修改访问设置 · "+section,!error.isEmpty());
        if(!error.isEmpty())return json(error,Code::Conflict);
        return Response(QJsonObject{{"settings",overview(local)},{"relogin",!m_sessions.contains(key)}});
    }
    if ((path == "/api/state" && r.method() == Method::Get) || (path == "/api/action" && post))
    {
        const auto kind=body.value("kind").toString();
        if (post && !session->permits(kind)) {
            audit("拒绝未授权操作 · "+kind.left(40),true);
            return json("当前账号无此权限，请使用有权限的个人账号登录",Code::Forbidden);
        }
        body["identity"]=identity;
        body["owner"] = QString::fromLatin1(QCryptographicHash::hash(key, QCryptographicHash::Sha256).toHex());
        if (!post) {
            body["watchRaw"] = r.query().queryItemValue("raw");
            body["deltas"] = r.value("x-workbench-deltas") == "1";
            const auto point=r.value("x-workbench-point");
            if (!point.isEmpty() && point.size()<=1024) body["point"]=QUrl::fromPercentEncoding(point);
            const auto cursor = r.value("x-workbench-cursor");
            if (r.query().isEmpty() && !r.value("if-none-match").isEmpty() && !cursor.isEmpty() && cursor.size() <= 256)
                body["cursor"] = QString::fromLatin1(cursor);
        }
        auto result = invoke(post ? "action" : "state", body);
        if (post && kind!="trendResult" && (kind!="trendQuery" || body["csv"].toBool()) && !kind.endsWith("Preview") && !kind.startsWith("parse") && !kind.endsWith("Pack")
            && kind!="inspectAddress" && kind!="deviceFormOptions")
            audit(kind.left(40)+(result.contains("error")?" · 已拒绝":result.contains("ticket")?" · 已受理":" · 已完成"),result.contains("error"));
        if (!post && (local || session->role=="管理员") && r.query().queryItemValue("settings") == "1")
            result["access"] = overview(local);
        if (!post && !result.contains("error")) {
            // Compare section versions before marshaling large point tables and logs.
            if (result.value("unchanged").toBool())
                return Response(Code::NotModified);
            const QByteArray payload = QJsonDocument(result).toJson(QJsonDocument::Compact);
            const QByteArray etag = '"' + QCryptographicHash::hash(payload, QCryptographicHash::Sha256).toHex().left(16) + '"';
            if (r.value("if-none-match").trimmed() == etag)
                return withHeader(Response(Code::NotModified), "ETag", etag);
            return withHeader(Response("application/json", payload, Code::Ok), "ETag", etag);
        }
        return Response(result, result.contains("error") ? Code::Conflict : Code::Ok);
    }
    return Response(Code::NotFound);
}
void RemoteAccess::stopTunnel()
{
    m_tunnelWanted = false;
    m_restart.stop();
    if (m_frpc.state() != QProcess::NotRunning)
    {
        m_frpc.kill();
        m_frpc.waitForFinished(2500);
    }
    m_tunnelStatus = "未启用";
}
void RemoteAccess::startTunnel()
{
    if (!m_listener || !m_options["tunnel"].toBool())
        return;
    m_tunnelWanted = true;
    const auto exe = QCoreApplication::applicationDirPath() + "/frpc.exe";
    if (!QFileInfo::exists(exe))
    {
        m_tunnelStatus = "程序目录缺少 frpc.exe";
        emit changed();
        return;
    }
    const auto port = m_listener->endpoints.first().port;
    const auto bind = m_listener->endpoints.first().address;
    const auto local = bind == QHostAddress::AnyIPv6                                  ? QStringLiteral("::1")
                       : (bind == QHostAddress::Any || bind == QHostAddress::AnyIPv4) ? QStringLiteral("127.0.0.1")
                                                                                      : bind.toString();
    const QJsonObject proxy{{"name", "workbench-" + QString::number(port)},
                            {"type", "tcp"},
                            {"localIP", local},
                            {"localPort", port},
                            {"remotePort", m_options["remotePort"]}};
    QJsonObject config{
        {"serverAddr", m_options["server"]}, {"serverPort", m_options["serverPort"]}, {"proxies", QJsonArray{proxy}}};
    // frpc expands Go templates before parsing JSON. Pass only an escaped
    // JSON string payload to this child process, never a command-line secret.
    auto env=QProcessEnvironment::systemEnvironment();
    if (!m_options["token"].toString().isEmpty()) {
        const auto quoted=QJsonDocument(QJsonArray{m_options["token"]}).toJson(QJsonDocument::Compact);
        env.insert("WORKBENCH_FRP_TOKEN",QString::fromUtf8(quoted.mid(2,quoted.size()-4)));
        config["auth"]=QJsonObject{{"method","token"},{"token","{{ .Envs.WORKBENCH_FRP_TOKEN }}"}};
    }
    m_frpc.setProcessEnvironment(env);
    const auto file = m_file + ".frpc.json";
    auto error = writeFile(file, QJsonDocument(config).toJson());
    if (!error.isEmpty())
    {
        m_tunnelStatus = error;
        emit changed();
        return;
    }
    m_frpc.setProcessChannelMode(QProcess::MergedChannels);
    m_tunnelStatus = "正在启动";
    m_frpc.start(exe, {"-c", file});
    emit changed();
}
