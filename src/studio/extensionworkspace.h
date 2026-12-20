#pragma once

#include <QFutureWatcher>
#include <QFileSystemWatcher>
#include <QLocalServer>
#include <QPointer>
#include <QProcess>
#include <QTemporaryDir>
#include <QTimer>
#include <QVariantMap>

class ExtensionWorkspace : public QObject
{
    Q_OBJECT
public:
    explicit ExtensionWorkspace(QObject *parent=nullptr);
    ~ExtensionWorkspace() override;
    Q_INVOKABLE QString initialize(const QString &project, bool isolated);
    Q_INVOKABLE QVariantList exampleSources(const QString &id, bool simulate=false) const;
    Q_INVOKABLE QString initializeSources(const QStringList &ids,const QVariantList &projects);
    Q_INVOKABLE QString create(const QString &id, const QVariantList &entries);
    Q_INVOKABLE QString initializeTopics(const QString &seed);
    Q_INVOKABLE void monitorTopics(bool enabled);
    Q_INVOKABLE QString refresh(const QStringList &ids, const QString &generated, const QVariantList &devices);
    Q_INVOKABLE void openCode(bool install=false);
    Q_INVOKABLE void cancelCode() { m_codeJob.cancel(); }
    Q_INVOKABLE QString exportSource(const QUrl &folder, const QString &id);
    Q_INVOKABLE void respond(int ticket, const QVariantMap &data);
    Q_INVOKABLE QString root() const {return m_root;}
    Q_INVOKABLE QString runtime() const {return m_runtime;}
    Q_INVOKABLE void listen(bool enabled);
signals:
    void requested(int ticket,const QVariantMap &data);
    void message(const QString &text);
    void topicsRead(const QVariantList &rows);
    void codeFinished(const QString &error);
private:
    void accept();
    void readTopics();
    QFileSystemWatcher m_watcher;
    QTimer m_debounce;
    QProcess m_index;
    bool m_monitor = false;
    bool m_pending = false;
    std::unique_ptr<QTemporaryDir> m_temp;
    QString m_root, m_runtime, m_pipe;
    QFutureWatcher<QString> m_codeJob;
    QLocalServer m_server;
    int m_serial=0;
    QHash<int,QLocalSocket*> m_clients;
};
