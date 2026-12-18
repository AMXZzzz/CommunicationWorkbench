#pragma once

#include <QObject>
#include <QUrl>
#include <QVariantMap>

class SolutionExporter : public QObject
{
    Q_OBJECT
public:
    using QObject::QObject;
    Q_INVOKABLE QVariantMap write(const QUrl &parent, const QString &id, const QVariantList &entries) const;
};
