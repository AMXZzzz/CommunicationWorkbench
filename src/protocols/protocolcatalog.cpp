#include "protocolcatalog.h"

#include <QDir>
#include <QLibrary>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSet>
#include <algorithm>

ProtocolCatalog::ProtocolCatalog(const QString &directory,const QStringList &builtins)
{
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
            if(!validId.match(id).hasMatch() || builtins.contains(id) || m_plugins.contains(id) || local.contains(id)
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
