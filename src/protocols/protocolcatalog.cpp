#include "protocolcatalog.h"

#include <QDir>
#include <QLibrary>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSet>
#include <algorithm>

namespace {
// Shared with both device editors and configuration import/export. A negative port
// requires explicit operator input, a negative slot means no S7 rack/slot fields.
struct Profile {
    QString id;
    QStringList modes;
    int port = -1;
    int slot = -1;
    QString order = "ABCD";
    int bits = 8;
    bool raw = false;
    bool serialFirst = false;
    bool fixedBits = false;

    QVariantMap asMap() const {
        return {{"modes",modes},{"port",port},{"slot",slot},{"order",order},{"bits",bits},
                {"raw",raw},{"serialFirst",serialFirst},{"fixedBits",fixedBits},
                {"opcUa",id=="opc-ua"},{"direct",id=="opc-ua" || id=="omron-fins" || id=="mitsubishi-mc"}};
    }
};
const QList<Profile> known {
    {"modbus-tcp",{"tcp"},502},
    {"modbus-rtu",{"tcp","serial"},-1,-1,"ABCD",8,false,true,true},
    {"modbus-ascii",{"tcp","serial"},-1,-1,"ABCD",7,false,true},
    {"panasonic-mewtocol",{"tcp","serial"},9094,-1,"CDAB"},
    {"siemens-s7-1200",{"tcp"},102,1},
    {"siemens-s7-200smart",{"tcp"},102,0},
    {"mitsubishi-mc",{"tcp"},5000,-1,"CDAB"},
    {"omron-fins",{"tcp"},9600,-1,"CDAB"},
    {"opc-ua",{"tcp"},4840},
    {"raw-tcp",{"tcp"},-1,-1,"ABCD",8,true},
    {"raw-serial",{"serial"},-1,-1,"ABCD",8,true}
};
}
QStringList ProtocolCatalog::builtins()
{
    QStringList result;
    for (const auto &item : known) result.append(item.id);
    return result;
}

QVariantMap ProtocolCatalog::profile(const QString &id) const
{
    for (const auto &item : known) if (item.id==id) return item.asMap();
    if (auto *driver=plugin(id)) return Profile{id,driver->transports(id)}.asMap();
    return {};
}

QVariantMap ProtocolCatalog::profiles() const
{
    QVariantMap result;
    for (const auto &id : builtins()+ids()) result.insert(id,profile(id));
    return result;
}

ProtocolCatalog::ProtocolCatalog(const QString &directory)
{
    const auto reserved=builtins();
    static const QRegularExpression validId(QStringLiteral("^[a-z][a-z0-9-]*$"));
    for (const QFileInfo &file:QDir(directory).entryInfoList(QDir::Files,QDir::Name)) {
        if (!QLibrary::isLibrary(file.fileName())) continue;
        auto module=std::make_unique<QPluginLoader>(file.absoluteFilePath());
        if (module->metaData().value("IID").toString()!=QLatin1String(WorkbenchProtocolPlugin_iid)) {
            m_issues.append(file.fileName()+QStringLiteral(" · 不是兼容的 Qt 协议插件"));
            continue;
        }
        auto *driver=qobject_cast<WorkbenchProtocolPlugin *>(module->instance());
        if (!driver) {m_issues.append(file.fileName()+" · "+module->errorString());continue;}
        const auto ids=driver->protocolIds();
        QSet<QString> local;
        for (const auto &id:ids) {
            const auto modes=driver->transports(id);
            if(!validId.match(id).hasMatch() || reserved.contains(id) || m_plugins.contains(id) || local.contains(id)
               || modes.isEmpty() || std::any_of(modes.begin(),modes.end(),[](const QString &s){return s!="serial" && s!="tcp";})) break;
            local.insert(id);
        }
        if (local.isEmpty() || local.size()!=ids.size()) {
            m_issues.append(file.fileName()+QStringLiteral(" · 协议标识重复或介质无效"));continue;
        }
        for(const auto &id:ids)m_plugins.insert(id,driver);
        m_modules.push_back(std::move(module));
    }
}
QStringList ProtocolCatalog::ids() const
{
    auto result=m_plugins.keys();
    result.sort();return result;
}
