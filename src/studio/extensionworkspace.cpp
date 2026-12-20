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
#include <QTemporaryFile>
#include <QTimer>
#include <QXmlStreamReader>
#include <QtConcurrentRun>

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

// Add a linked source to existing projects without serializing the user's MSBuild
// file again. An exported solution has its own Shared folder at solution level.
QString linkTopics(const QString &path, bool exporting=false)
{
    QFile project(path);
    if(!project.open(QIODevice::ReadOnly))return "无法读取项目文件 "+path;
    auto bytes=project.readAll();
    project.close();
    const auto source=QStringLiteral("../../Shared/Topics.cs");
    QXmlStreamReader xml(bytes);
    bool linked=false;
    while(!xml.atEnd()){
        xml.readNext();
        if(xml.isStartElement() && xml.name()==u"Compile"
           && QDir::fromNativeSeparators(xml.attributes().value("Include").toString())==source)
            linked=true;
    }
    const auto end=bytes.lastIndexOf("</Project>");
    if(xml.hasError() || end<0)return "请检查项目文件格式 "+path;
    if(linked && !exporting)return {};
    if(linked){
        bytes.replace("../../Shared/Topics.cs","../Shared/Topics.cs");
        bytes.replace("..\\..\\Shared\\Topics.cs","..\\Shared\\Topics.cs");
    } else {
        const auto relative=exporting ? "../Shared/Topics.cs" : "../../Shared/Topics.cs";
        bytes.insert(end,QByteArray("  <ItemGroup><Compile Include=\"")+relative+
                     "\" Link=\"Topics.cs\" /></ItemGroup>"+(bytes.contains("\r\n")?"\r\n":"\n"));
    }
    return updateFile(path,bytes)?QString():"无法链接 Shared/Topics.cs 到 "+path;
}

QString codePath()
{
    // A PATH entry can point to an offline network drive. Try local installs first.
    for (const auto &path : {qEnvironmentVariable("LOCALAPPDATA")+"/Programs/Microsoft VS Code/Code.exe",
                             qEnvironmentVariable("ProgramFiles")+"/Microsoft VS Code/Code.exe"}) {
        const QFileInfo file(path);
        if (file.isFile()) return file.canonicalFilePath();
    }
    const auto cmd=QStandardPaths::findExecutable("code.cmd");
    if(cmd.isEmpty())return {};
    return QFileInfo(QFileInfo(cmd).absolutePath()+"/../Code.exe").canonicalFilePath();
}
}

ExtensionWorkspace::ExtensionWorkspace(QObject *parent):QObject(parent)
{
    m_server.setSocketOptions(QLocalServer::UserAccessOption);
    connect(&m_server,&QLocalServer::newConnection,this,&ExtensionWorkspace::accept);
    connect(&m_codeJob,&QFutureWatcher<QString>::finished,this,[this] {
        emit codeFinished(m_codeJob.isCanceled() ? QStringLiteral("操作已取消") : m_codeJob.result());
    });
    m_debounce.setSingleShot(true);
    m_debounce.setInterval(250);
    const auto schedule=[this]{m_pending=true;m_debounce.start();};
    connect(&m_watcher,&QFileSystemWatcher::directoryChanged,this,schedule);
    connect(&m_watcher,&QFileSystemWatcher::fileChanged,this,schedule);
    connect(&m_debounce,&QTimer::timeout,this,&ExtensionWorkspace::readTopics);
    connect(&m_index,&QProcess::errorOccurred,this,[this](QProcess::ProcessError error){
        if(m_monitor && error==QProcess::FailedToStart)emit message("无法启动事件分析，请检查 .NET 环境");
    });
    connect(&m_index,&QProcess::finished,this,[this](int code){
        const auto result=QJsonDocument::fromJson(m_index.readAllStandardOutput()).object();
        if(!m_monitor)return;
        if(m_pending){m_debounce.start();return;}
        if(code || !result.value("definitions").isArray()){
            emit message("无法读取 Shared/Topics.cs "+result.value("error").toString());
            return;
        }
        emit topicsRead(result.value("definitions").toArray().toVariantList());
    });
}

ExtensionWorkspace::~ExtensionWorkspace()
{
    cancelCode();
    monitorTopics(false);
    if(m_index.state()!=QProcess::NotRunning){m_index.kill();m_index.waitForFinished(500);}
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

QVariantList ExtensionWorkspace::exampleSources(const QString &id, bool simulate) const
{
    // Field documents can select a built-in example, never supply executable source or paths.
    if (id != "BarcodeToPlc" && id != "Collector" && id != "Traceability") return {};
    QStringList names{id + ".cs"};
    if (id == "BarcodeToPlc" || (id == "Collector" && simulate)) names.append("DemoDevices.cs");
    QVariantList files;
    for (const auto &name : names) {
        QFile file(QStringLiteral(":/examples/BarcodeToPlc/") + name);
        if (!file.open(QIODevice::ReadOnly)) return {};
        auto source = QString::fromUtf8(file.readAll());
        if (simulate && name == "Collector.cs") source.prepend("#define BARCODE_DEMO\n");
        files.append(QVariantMap{{"path", name}, {"source", source}});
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

QString ExtensionWorkspace::initializeTopics(const QString &seed)
{
    const auto folder=m_root+"/Shared";
    if(m_root.isEmpty() || !QDir().mkpath(folder))return "无法创建 Shared 目录";
    const QFileInfo dest(folder+"/Topics.cs");
    if(dest.exists())return dest.isFile()?QString():"Shared/Topics.cs 不是文件";
    auto text=seed.toUtf8();
    if(text.isEmpty()){
        QFile example(":/examples/BarcodeToPlc/Shared/Topics.cs");
        if(!example.open(QIODevice::ReadOnly))return "找不到 Shared/Topics.cs 示例";
        text=example.readAll();
    }
    // Unlike the generated bindings this is user source. Publish once, without
    // replacing any file created by the editor while we were preparing it.
    QTemporaryFile file(folder+"/.topics-XXXXXX");
    if(!file.open() || file.write(text)!=text.size() || !file.flush() || !file.rename(dest.filePath()))
        return "无法创建 Shared/Topics.cs "+file.errorString();
    file.setAutoRemove(false);
    return {};
}

void ExtensionWorkspace::monitorTopics(bool enabled)
{
    m_monitor=enabled;
    if(enabled){
        m_pending=true;
        readTopics();
    }else{
        m_debounce.stop();
        const auto paths=m_watcher.files()+m_watcher.directories();
        if(!paths.isEmpty())m_watcher.removePaths(paths);
    }
}

void ExtensionWorkspace::readTopics()
{
    if(!m_monitor || m_index.state()!=QProcess::NotRunning)return;
    m_pending=false;
    const auto directory=m_root+"/Shared";
    QFile file(directory+"/Topics.cs");
    // Watch both paths because editors may replace the file on save.
    if(!m_watcher.directories().contains(directory))m_watcher.addPath(directory);
    if(!file.open(QIODevice::ReadOnly)){
        emit topicsRead({});
        emit message("无法读取 "+file.fileName());
        return;
    }
    if(!m_watcher.files().contains(file.fileName()))m_watcher.addPath(file.fileName());
    // Parse saved text with the same Roslyn indexer as VS Code. Never build or run user code.
    const QJsonObject sources{{"Shared/Topics.cs",QString::fromUtf8(file.readAll())}};
    m_index.setWorkingDirectory(sdkPath()+"analyzer");
    m_index.start("dotnet",{"Workbench.EventIndex.dll"});
    m_index.write(QJsonDocument(sources).toJson(QJsonDocument::Compact)+'\n');
    m_index.closeWriteChannel();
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
    for(const auto &id:ids) {
        const auto base=m_root+"/"+id+"/";
        if(!QFileInfo::exists(base+id+".sln"))return "解决方案缺失 "+base+id+".sln";
        const auto problem=linkTopics(base+id+"/"+id+".csproj");
        if(!problem.isEmpty())return problem;
        if(!updateFile(base+"Workbench.g.cs",generated.toUtf8()) ||
           !updateFile(base+"Workbench.SDK.dll",bytes) ||
           !updateFile(base+"Workbench.SDK.xml",comments)) return "无法更新 SDK 或设备绑定 "+id;
    }
    QJsonObject workspace{
        {"extensions",QJsonObject{{"recommendations",QJsonArray{"ms-dotnettools.csharp"}}}},
        {"settings",QJsonObject{{"files.readonlyInclude",QJsonObject{{"**/Workbench.g.cs",true}}}}}};
    const auto path=m_root+"/Workbench.code-workspace";
    QFile previous(path);
    if(previous.open(QIODevice::ReadOnly)) {
        auto doc=QJsonDocument::fromJson(previous.readAll());
        if(!doc.isObject())return "工作区文件不是标准 JSON，已保留原文件";
        workspace=doc.object();
        previous.close();
    }
    auto settings=workspace.value("settings").toObject();
    auto excluded=settings.value("files.exclude").toObject();
    // Open the source folder directly. If the user explicitly shows a solution-level
    // file, keep the solution root so that file remains accessible.
    bool showSolution=false;
    for(const auto &pattern:{"*.sln","**/Workbench.SDK.dll","**/Workbench.SDK.xml","**/Workbench.g.cs"}) {
        if(!excluded.value(pattern).toBool(true))showSolution=true;
        if(!excluded.contains(pattern))excluded.insert(pattern,true);
    }
    for(const auto &pattern:{"**/bin","**/obj","**/*.csproj"}) {
        if(!excluded.contains(pattern)) excluded.insert(pattern,true);
    }
    QJsonArray folders;
    for(const auto &id:ids)
        folders.append(QJsonObject{{"path",showSolution?id:id+"/"+id}});
    // Keep a project first: dotnet.defaultSolution is relative to the first workspace folder.
    folders.append(QJsonObject{{"path","Shared"}});

    // C# Dev Kit uses the Explorer exclusions for project discovery. Give it a
    // solution relative to the opened folders, independent of the build .sln files.
    const QString indexName="Workbench.g.slnx";
    const QString sourceIndex="../../"+indexName, solutionIndex="../"+indexName;
    const QString current=QDir::fromNativeSeparators(settings.value("dotnet.defaultSolution").toString());
    bool managed=current.isEmpty() || current==sourceIndex || current==solutionIndex;
    if(!showSolution) {
        // A selection written against the former solution root is invalid after flattening.
        for(const auto &id:ids)
            if(current==id+"/"+id+".sln")managed=true;
    }
    if(managed) {
        QString xml="<Solution>\n";
        for(const auto &id:ids)
            xml+="  <Project Path=\""+(id+"/"+id+"/"+id+".csproj").toHtmlEscaped()+"\" />\n";
        xml+="</Solution>\n";
        if(!updateFile(m_root+"/"+indexName,xml.toUtf8()))return "无法更新 VS Code 工程索引";
        settings.insert("dotnet.defaultSolution",showSolution?solutionIndex:sourceIndex);
    }
    workspace.insert("folders",folders);
    settings.insert("files.exclude",excluded);
    workspace.insert("settings",settings);
    if(!updateFile(path,QJsonDocument(workspace).toJson()) ||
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
    if(!QDir(temp.path()).mkdir("Shared")
       || !QFile::copy(m_root+"/Shared/Topics.cs",temp.filePath("Shared/Topics.cs")))
        return "无法导出 Shared/Topics.cs";
    const auto problem=linkTopics(temp.filePath(id+"/"+id+".csproj"),true);
    if(!problem.isEmpty())return problem;
    if(!QDir().rename(temp.path(),target.filePath(id)))return "无法写入导出目录";
    temp.setAutoRemove(false);
    return {};
}

namespace {
QString runCode(const QString &root, const QString &sdk, bool install, QPromise<QString> &job)
{
    const auto path=root+"/Workbench.code-workspace";
    if(!install) {
        QFile workspace(path);
        if(!workspace.open(QIODevice::ReadOnly))return "无法读取工作区，请重新打开扩展工程 "+path;
        if(!QJsonDocument::fromJson(workspace.readAll()).isObject())return "工作区文件不是标准 JSON，已保留原文件";
    }
    const auto exe=codePath();
    if(job.isCanceled())return {};
    if(exe.isEmpty())return "未找到 VS Code，请手动打开工作区文件";
    if(!install) return QProcess::startDetached(exe,{path})?QString():"启动 VS Code 失败";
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
    if(!QFileInfo::exists(script))return "请在 VS Code 中手动安装 "+sdk+"Workbench.vsix";
    QProcess cli;
    auto env=QProcessEnvironment::systemEnvironment();
    env.insert("ELECTRON_RUN_AS_NODE","1");
    cli.setProcessEnvironment(env);
    if(job.isCanceled())return {};
    cli.start(exe,{script,"--install-extension",sdk+"Workbench.vsix"});
    if(!cli.waitForStarted())return "无法启动 VS Code 插件安装程序 "+cli.errorString();
    // Only this worker waits for the CLI. Closing the workbench cancels the install.
    while(cli.state()!=QProcess::NotRunning && !cli.waitForFinished(200)) {
        if(job.isCanceled()) {
            cli.kill();
            cli.waitForFinished();
            return {};
        }
    }
    if(cli.exitStatus()!=QProcess::NormalExit || cli.exitCode()!=0)
        return "插件安装失败 "+QString::fromUtf8(cli.readAllStandardError()).trimmed();
    return {};
}
}

void ExtensionWorkspace::openCode(bool install)
{
    if(m_codeJob.isRunning())return;
    // No QML objects or workspace members are accessed from the worker.
    m_codeJob.setFuture(QtConcurrent::run([root=m_root,sdk=sdkPath(),install](QPromise<QString> &job) {
        job.addResult(runCode(root,sdk,install,job));
    }));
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
