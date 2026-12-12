#pragma once

#include "protocolplugin.h"
#include <QHash>
#include <QPluginLoader>
#include <memory>
#include <vector>

class ProtocolCatalog {
public:
    explicit ProtocolCatalog(const QString &directory);
    static QStringList builtins();
    QVariantMap profile(const QString &id) const;
    QVariantMap profiles() const;
    WorkbenchProtocolPlugin *plugin(const QString &id) const { return m_plugins.value(id); }
    QStringList ids() const;
    QStringList issues() const { return m_issues; }
private:
    QStringList m_issues;
    QHash<QString,WorkbenchProtocolPlugin *> m_plugins;
    std::vector<std::unique_ptr<QPluginLoader>> m_modules;
};
