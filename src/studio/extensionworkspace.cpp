#include "extensionworkspace.h"
#include "solutionexporter.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDir>
#include <QDirIterator>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalSocket>
#include <QProcess>
#include <QSaveFile>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QTimer>

namespace {
QString sdkPath() {return QCoreApplication::applicationDirPath()+"/extensions/";}
bool updateFile(const QString &path,const QByteArray &bytes)
{
    QFile old(path);
    if (old.open(QIODevice::ReadOnly) && old.readAll()==bytes) return true;
    old.close();
    QSaveFile file(path);
    return file.open(QIODevice::WriteOnly) && file.write(bytes)==bytes.size() && file.commit();
}

QString codePath()
{
    const auto cmd=QStandardPaths::findExecutable("code.cmd");
    const QStringList paths={qEnvironmentVariable("LOCALAPPDATA")+"/Programs/Microsoft VS Code/Code.exe",
                             qEnvironmentVariable("ProgramFiles")+"/Microsoft VS Code/Code.exe",
                             QFileInfo(cmd).absolutePath()+"/../Code.exe"};
    for(const auto &file:paths) if(QFileInfo(file).isFile()) return QFileInfo(file).canonicalFilePath();
    return {};
}
}

ExtensionWorkspace::ExtensionWorkspace(QObject *parent):QObject(parent)
{
    m_server.setSocketOptions(QLocalServer::UserAccessOption);
    connect(&m_server,&QLocalServer::newConnection,this,&ExtensionWorkspace::accept);
}

QString ExtensionWorkspace::initialize(const QString &project,bool isolated)
{
    if(isolated) {
        m_temp=std::make_unique<QTemporaryDir>();
        if (!m_temp->isValid()) return m_temp->errorString();
        m_root=m_temp->filePath("Extensions");
        m_runtime=m_temp->filePath("Runtime");
    } else {
        if(project.isEmpty()) return "请先打开现场工程";
        const QFileInfo info(project);
        m_root=info.absolutePath()+"/"+info.completeBaseName()+".Extensions";
        const auto key=QCryptographicHash::hash(info.absoluteFilePath().toUtf8(),QCryptographicHash::Sha256).toHex();
        m_runtime=QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation)+"/Runtime/"+key.left(20);
    }
    auto canonical=m_root;
    if(canonical.size()>1 && canonical.at(1)==':') canonical[0]=canonical.at(0).toUpper();
    const auto digest=QCryptographicHash::hash(canonical.toUtf8(),QCryptographicHash::Sha256).toHex();
    m_pipe="CommunicationWorkbench-"+QString::fromLatin1(digest.left(24));
    return {};
}

QVariantList ExtensionWorkspace::exampleSources(const QString &id) const
{
    // Field documents can select a built-in example, never supply executable source or paths.
    if (id != QStringLiteral("BarcodeToPlc")) return {};
    QVariantList files;
    for (const auto &name : {QStringLiteral("BarcodeToPlc.cs"), QStringLiteral("DemoDevices.cs")}) {
        QFile file(QStringLiteral(":/examples/BarcodeToPlc/") + name);
        if (!file.open(QIODevice::ReadOnly)) return {};
        files.append(QVariantMap{{"path", name}, {"source", QString::fromUtf8(file.readAll())}});
    }
    return files;
}

QString ExtensionWorkspace::initializeSources(const QStringList &ids,const QVariantList &projects)
{
    if(m_root.isEmpty() || ids.size()!=projects.size())return "工程列表无效";
    if(QFileInfo::exists(m_root))return "工作区已存在，未覆盖原文件。请备份并移开 "+m_root;
    QTemporaryDir temporary(m_root+"-XXXXXX");
    if(!temporary.isValid())return temporary.errorString();
    SolutionExporter exporter;
    for(qsizetype i=0;i<ids.size();++i){
        const auto result=exporter.write(QUrl::fromLocalFile(temporary.path()),ids[i],projects[i].toList());
        if(result.contains("error"))return result.value("error").toString();
    }
    if(!QDir().rename(temporary.path(),m_root))return "创建工作区失败 "+m_root;
    temporary.setAutoRemove(false);
    return {};
}

QString ExtensionWorkspace::create(const QString &id,const QVariantList &entries)
{
    if(m_root.isEmpty() || !QDir().mkpath(m_root))return "无法创建工作区目录";
    return SolutionExporter().write(QUrl::fromLocalFile(m_root),id,entries).value("error").toString();
}

QString ExtensionWorkspace::refresh(const QStringList &ids,const QString &generated,const QVariantList &devices)
{
    if(m_root.isEmpty()) return "工作区未初始化";
    QFile sdk(sdkPath()+"Workbench.SDK.dll");
    if(!sdk.open(QIODevice::ReadOnly))return "缺少 Workbench.SDK.dll";
    const auto bytes=sdk.readAll();
    QFile docs(sdkPath()+"Workbench.SDK.xml");
    if(!docs.open(QIODevice::ReadOnly))return "缺少 Workbench.SDK.xml";
    const auto comments=docs.readAll();
    QJsonArray folders;
    for(const auto &id:ids) {
        const auto base=m_root+"/"+id+"/";
        if(!QFileInfo::exists(base+id+".sln"))return "解决方案缺失 "+base+id+".sln";
        if(!updateFile(base+"Workbench.g.cs",generated.toUtf8()) ||
           !updateFile(base+"Workbench.SDK.dll",bytes) ||
           !updateFile(base+"Workbench.SDK.xml",comments)) return "无法更新 SDK 或设备绑定 "+id;
        folders.append(QJsonObject{{"path",id}});
    }
    QJsonObject settings{{"folders",folders},
        {"extensions",QJsonObject{{"recommendations",QJsonArray{"ms-dotnettools.csharp"}}}},
        {"settings",QJsonObject{{"files.exclude",QJsonObject{{"**/bin",true},{"**/obj",true}}},
            {"files.readonlyInclude",QJsonObject{{"**/Workbench.g.cs",true}}}}}};
    const auto path=m_root+"/Workbench.code-workspace";
    QFile previous(path);
    if(previous.open(QIODevice::ReadOnly)) {
        auto doc=QJsonDocument::fromJson(previous.readAll());
        if(!doc.isObject())return "工作区文件不是标准 JSON，已保留原文件";
        settings=doc.object();
        settings.insert("folders",folders);
        previous.close();
    }
    if(!updateFile(path,QJsonDocument(settings).toJson()) ||
       !updateFile(m_root+"/devices.json",QJsonDocument::fromVariant(devices).toJson()))
        return "无法更新 VS Code 工作区";
    return {};
}

QString ExtensionWorkspace::exportSource(const QUrl &folder,const QString &id)
{
    QDir source(m_root+"/"+id);
    QDir target(folder.toLocalFile());
    if(!folder.isLocalFile() || !source.exists() || !target.exists() || target.exists(id)
       || (target.canonicalPath()+"/").startsWith(source.canonicalPath()+"/",Qt::CaseInsensitive))
        return "请选择工程外的目录，且不能有同名文件夹";
    QTemporaryDir temp(target.filePath(".export-XXXXXX"));
    if(!temp.isValid())return temp.errorString();
    QDirIterator it(source.absolutePath(),QDir::Dirs|QDir::Files|QDir::Hidden|QDir::NoDotAndDotDot|QDir::NoSymLinks,QDirIterator::Subdirectories);
    while(it.hasNext()) {
        const auto file=it.next();
        const auto name=source.relativeFilePath(file);
        const auto parts=name.split('/');
        if(parts.contains("bin")||parts.contains("obj")||parts.contains(".git")||parts.contains(".vs"))continue;
        if(it.fileInfo().isDir() ? !QDir().mkpath(temp.filePath(name)) : !QFile::copy(file,temp.filePath(name)))
            return "导出失败 "+name;
    }
    if(!QDir().rename(temp.path(),target.filePath(id)))return "无法写入导出目录";
    temp.setAutoRemove(false);
    return {};
}

QString ExtensionWorkspace::openCode(bool install)
{
    const auto exe=codePath();
    if(exe.isEmpty())return "未找到 VS Code，请手动打开工作区文件";
    if(!install) return QProcess::startDetached(exe,{m_root+"/Workbench.code-workspace"})?QString():"启动 VS Code 失败";
    const QDir base(QFileInfo(exe).absolutePath());
    const QString relative="resources/app/out/cli.js";
    auto script=base.filePath(relative);
    // Recent Windows builds put resources under a commit-specific directory.
    if(!QFileInfo::exists(script)){
        QFile launcher(base.filePath("bin/code.cmd"));
        if(launcher.open(QIODevice::ReadOnly)){
            const auto match=QRegularExpression(R"(([a-f0-9]{8,40})\\resources\\app\\out\\cli\.js)").match(QString::fromUtf8(launcher.readAll()));
            if(match.hasMatch()) script=base.filePath(match.captured(1)+"/"+relative);
        }
    }
    if(!QFileInfo::exists(script))return "请在 VS Code 中手动安装 "+sdkPath()+"Workbench.vsix";
    auto *cli=new QProcess(this);
    auto env=QProcessEnvironment::systemEnvironment();
    env.insert("ELECTRON_RUN_AS_NODE","1");
    cli->setProcessEnvironment(env);
    connect(cli,&QProcess::finished,cli,[this,cli](int code){
        emit message(code ? "安装失败 "+QString::fromUtf8(cli->readAllStandardError()) : "插件已安装，请重新加载 VS Code 窗口");
        cli->deleteLater();
    });
    cli->start(exe,{script,"--install-extension",sdkPath()+"Workbench.vsix"});
    return {};
}

void ExtensionWorkspace::listen(bool enabled)
{
    if(!enabled) {
        m_server.close();
        for(auto *client:m_clients.values())client->abort();
    } else if(!m_pipe.isEmpty() && !m_server.isListening() && !m_server.listen(m_pipe))
        emit message("本机 VS Code 通道打开失败 "+m_server.errorString());
}

void ExtensionWorkspace::accept()
{
    while(auto *socket=m_server.nextPendingConnection()) {
        const auto ticket=++m_serial;
        socket->setReadBufferSize(8192);
        m_clients.insert(ticket,socket);
        connect(socket,&QLocalSocket::disconnected,this,[this,socket,ticket]{
            m_clients.remove(ticket);
            socket->deleteLater();
        });
        auto receive=[this,socket,ticket]{
            if(socket->property("received").toBool() || !socket->canReadLine())return;
            socket->setProperty("received",true);
            emit requested(ticket,QJsonDocument::fromJson(socket->readLine()).object().toVariantMap());
        };
        connect(socket,&QLocalSocket::readyRead,this,receive);
        QTimer::singleShot(120000,socket,&QLocalSocket::abort);
        receive();
    }
}

void ExtensionWorkspace::respond(int ticket,const QVariantMap &data)
{
    if(auto *socket=m_clients.value(ticket)) {
        socket->write(QJsonDocument::fromVariant(data).toJson(QJsonDocument::Compact)+"\n");
        socket->disconnectFromServer();
    }
}
