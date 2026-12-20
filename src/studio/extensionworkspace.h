#pragma once

#include <QLocalServer>
#include <QPointer>
#include <QTemporaryDir>
#include <QVariantMap>

class ExtensionWorkspace : public QObject
{
    Q_OBJECT
public:
    explicit ExtensionWorkspace(QObject *parent=nullptr);
    Q_INVOKABLE QString initialize(const QString &project, bool isolated);
    Q_INVOKABLE QVariantList exampleSources(const QString &id) const;
    Q_INVOKABLE QString initializeSources(const QStringList &ids,const QVariantList &projects);
    Q_INVOKABLE QString create(const QString &id, const QVariantList &entries);
    Q_INVOKABLE QString refresh(const QStringList &ids, const QString &generated, const QVariantList &devices);
    Q_INVOKABLE QString openCode(bool install=false);
    Q_INVOKABLE QString exportSource(const QUrl &folder, const QString &id);
    Q_INVOKABLE void respond(int ticket, const QVariantMap &data);
    Q_INVOKABLE QString root() const {return m_root;}
    Q_INVOKABLE QString runtime() const {return m_runtime;}
    Q_INVOKABLE void listen(bool enabled);
signals:
    void requested(int ticket,const QVariantMap &data);
    void message(const QString &text);
private:
    void accept();
    std::unique_ptr<QTemporaryDir> m_temp;
    QString m_root, m_runtime, m_pipe;
    QLocalServer m_server;
    int m_serial=0;
    QHash<int,QLocalSocket*> m_clients;
};
