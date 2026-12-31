#include "projectstore.h"
#include "csv.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLockFile>
#include <algorithm>
#include <QSaveFile>
#include <QSettings>
#include <QStandardPaths>
#include <QSet>
#include <QUuid>

namespace {
bool sameFile(const QString &a, const QString &b)
{
    const QFileInfo left(a), right(b);
    if (left.exists() && right.exists()) return left == right;
#ifdef Q_OS_WIN
    constexpr auto sensitivity = Qt::CaseInsensitive;
#else
    constexpr auto sensitivity = Qt::CaseSensitive;
#endif
    return QDir::cleanPath(left.absoluteFilePath()).compare(QDir::cleanPath(right.absoluteFilePath()), sensitivity) == 0;
}
bool objectArray(const QJsonObject &record, const QString &key)
{
    if (!record.contains(key)) return true;
    const auto value = record.value(key);
    if (!value.isArray()) return false;
    for (const auto entry : value.toArray())
        if (!entry.isObject()) return false;
    return true;
}

QString validateLines(const QJsonArray &lines)
{
    const auto validId = [](const QJsonValue &id, QSet<QString> &used) {
        if (id.isUndefined() || id.isNull() || (id.isString() && id.toString().isEmpty())) return true;
        if (!id.isString() || used.contains(id.toString())) return false;
        used.insert(id.toString());
        return true;
    };
    QSet<QString> lineIds;
    for (const auto entry : lines) {
        const auto line = entry.toObject();
        if (line.value("name").toString().trimmed().isEmpty() || !line.value("stations").isArray())
            return QStringLiteral("产线名称或工站列表无效");
        if (!validId(line.value("id"), lineIds)) return QStringLiteral("产线 ID 无效或重复");
        if (!objectArray(line, "kpis")) return QStringLiteral("KPI 列表格式无效");
        for (const auto item : line.value("kpis").toArray()) {
            const auto kpi = item.toObject();
            const auto source = kpi.value("source").toString();
            if (kpi.value("name").toString().trimmed().isEmpty() || (source != "variable" && source != "constant"))
                return QStringLiteral("KPI 名称或数据来源无效");
        }
        if (!objectArray(line, "rules") || !objectArray(line, "alarms") || !objectArray(line, "solos") || !objectArray(line, "solo"))
            return QStringLiteral("产线报警规则或离散设备格式无效");
        for (const auto key : {"solos","solo"}) {
            for (const auto item : line.value(key).toArray()) {
                const auto solo = item.toObject();
                if (!objectArray(solo, "metrics") || (solo.contains("fieldVariableIds") && !solo.value("fieldVariableIds").isArray()))
                    return QStringLiteral("离散设备指标格式无效");
            }
        }
        QSet<QString> stationIds;
        for (const auto station : line.value("stations").toArray()) {
            const auto st = station.toObject();
            if (st.value("name").toString().trimmed().isEmpty() || !objectArray(st, "rules") || !objectArray(st,"alarms"))
                return QStringLiteral("工站名称或报警规则格式无效");
            if (!validId(st.value("id"), stationIds)) return QStringLiteral("工站 ID 无效或重复");
        }
        if (line.contains("params") && !line.value("params").isArray())
            return QStringLiteral("产线参数列表格式无效");
        for (const auto p : line.value("params").toArray()) {
            // Early projects used [name, unit, precision] for each parameter.
            if (!p.isObject() && !(p.isArray() && !p.toArray().isEmpty() && p.toArray().first().isString()))
                return QStringLiteral("产线参数格式无效");
        }
    }
    return {};
}

QString validate(const QJsonObject &p)
{
    if (p.value("format") != QStringLiteral("CommunicationWorkbench") || p.value("version").toInt() != 1)
        return QStringLiteral("无法识别工程格式或版本");
    for (const auto key : {"devices", "variables", "lines", "templates"}) {
        if (!p.value(key).isArray())
            return QStringLiteral("工程缺少配置数组：") + QString::fromLatin1(key);
        for (const auto entry : p.value(key).toArray()) {
            if (!entry.isObject())
                return QStringLiteral("配置项目格式有误：") + QString::fromLatin1(key);
        }
    }
    QSet<QString> devices,directDevices;
    for (const auto row : p.value("devices").toArray()) {
        const auto d = row.toObject();
        const auto id = d.value("id").toString();
        if (id.isEmpty() || devices.contains(id) || d.value("name").toString().trimmed().isEmpty()
            || d.value("protocol").toString().isEmpty() || d.value("endpoint").toString().isEmpty())
            return QStringLiteral("设备标识重复，或名称、协议、端点不完整");
        if (d.contains("readGapRegisters")) {
            const auto gap=d.value("readGapRegisters").toInt(-1);
            const auto protocol=d.value("protocol").toString();
            if (gap<0 || gap>2 || (protocol!="modbus-tcp" && protocol!="modbus-rtu" && protocol!="modbus-ascii"))
                return QStringLiteral("Modbus 跨空址合并只允许 0 至 2 个寄存器：")+id;
        }
        if (d.contains("bitWriteMode")) {
            const auto protocol=d.value("protocol").toString();
            const auto mode=d.value("bitWriteMode").toString();
            if ((mode!="fc22" && mode!="rmw") ||
                (protocol!="modbus-tcp" && protocol!="modbus-rtu" && protocol!="modbus-ascii"))
                return QStringLiteral("设备的寄存器位写入方式无效：")+id;
        }
        const auto protocol=d.value("protocol").toString().trimmed().toLower();
        if (protocol=="mitsubishi-mc" || protocol=="omron-fins" || protocol=="opc-ua")
            directDevices.insert(id);
        devices.insert(id);
    }
    QSet<QString> keys, rawDevices;
    for (const auto row : p.value("variables").toArray()) {
        const auto v = row.toObject();
        const auto device = v.value("deviceId").toString();
        const auto key = v.value("key").toString();
        const bool unbound = !device.isEmpty() && v.value("orphan").toBool();
        if (key.isEmpty() || keys.contains(key) || (!unbound && !devices.contains(device)) || v.value("name").toString().isEmpty())
            return QStringLiteral("变量缺少有效的标识、名称或所属设备");
        keys.insert(key);
        if (!unbound && directDevices.contains(device) &&
            (v.value("kind")=="自由协议" || v.value("kind")=="StringFp"))
            return QStringLiteral("当前协议不支持该变量类型：")+v.value("name").toString();
        if (v.value("kind") == QStringLiteral("自由协议")) {
            if (rawDevices.contains(device)) return QStringLiteral("同一设备存在多条自由协议变量");
            rawDevices.insert(device);
        }
    }
    if (const auto issue = validateLines(p.value("lines").toArray()); !issue.isEmpty()) return issue;
    if (!objectArray(p, "operationHooks")) return QStringLiteral("Hook 绑定格式无效");
    for (const auto entry : p.value("operationHooks").toArray()) {
        const auto rule = entry.toObject();
        const auto phase = rule.value("phase").toString();
        if ((rule.contains("slotTemplate") || rule.contains("slotKey")) &&
            (rule.value("slotTemplate").toString().trimmed().isEmpty() || rule.value("slotKey").toString().trimmed().isEmpty()))
            return QStringLiteral("Hook 模板点位标识不完整");
        if (rule.value("project").toString().isEmpty() || rule.value("action").toString().trimmed().isEmpty() ||
            !rule.value("lineId").isString() || !rule.value("targetId").isString() || !rule.value("priority").isDouble() ||
            (phase != "before" && phase != "replace"))
            return QStringLiteral("Hook 绑定缺少工程、操作名、范围或阶段");
    }
    if (p.contains("importedAlarmHistory")) {
        const auto archive = p.value("importedAlarmHistory");
        if (!archive.isArray() || archive.toArray().size() > 200)
            return QStringLiteral("导入的报警记录格式无效");
        for (const auto item : archive.toArray()) {
            const auto event = item.toObject();
            if (event.value("key").toString().isEmpty() || event.value("name").toString().isEmpty()
                || !event.value("raisedAt").isDouble() || !event.value("endedAt").isDouble()
                || event.value("endedAt").toDouble() < event.value("raisedAt").toDouble())
                return QStringLiteral("导入的报警记录缺少标识、名称或有效时间");
        }
    }
    for (const auto record : p.value("templates").toArray()) {
        const auto t = record.toObject();
        if (t.value("name").toString().isEmpty() || !t.value("points").isArray())
            return QStringLiteral("寄存器模板名称或功能槽格式无效");
        for (const auto &slot : t.value("points").toArray())
            if (!slot.isArray() || slot.toArray().size() < 4) return QStringLiteral("模板功能槽内容不完整");
    }
    return {};
}

QByteArray revision(const QByteArray &bytes)
{
    return QCryptographicHash::hash(bytes, QCryptographicHash::Sha256);
}

QVariantMap readProject(const QString &path, QByteArray *stamp = nullptr)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) return {{"error", file.errorString()}};
    const auto bytes = file.readAll();
    if (file.error() != QFileDevice::NoError) return {{"error", file.errorString()}};
    if (stamp) *stamp = revision(bytes);
    QJsonParseError err;
    const auto data = QJsonDocument::fromJson(bytes, &err);
    if (err.error != QJsonParseError::NoError)
        return {{"error", QStringLiteral("JSON 第 %1 字节：%2").arg(err.offset).arg(err.errorString())}};
    const auto problem = validate(data.object());
    return problem.isEmpty() ? QVariantMap{{"project", data.object().toVariantMap()}} : QVariantMap{{"error", problem}};
}

QString writeProject(const QString &path, const QByteArray &bytes)
{
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit())
        return file.errorString();
    return {};
}
QString siblingDirectory(const QString &projectPath, const QString &name)
{
    return QDir(QFileInfo(projectPath).absolutePath()).filePath(name);
}
// Only the generated numeric suffix is a pattern. Project names (including
// brackets) are literal, and another project's prefix can never match.
QStringList projectFiles(const QDir &dir,const QString &prefix,const QString &suffix,bool newestFirst=false)
{
    QStringList names;
    for (const auto &file:dir.entryList(QDir::Files|QDir::NoSymLinks|QDir::Hidden,QDir::Name)) {
        if (file.size()!=prefix.size()+suffix.size() || !file.startsWith(prefix)) continue;
        bool match=true;
        for (qsizetype i=0; i<suffix.size(); ++i) {
            const auto c=file.at(prefix.size()+i);
            if (suffix.at(i)=='?' ? c<'0' || c>'9' : c!=suffix.at(i)) {match=false;break;}
        }
        if (match) names.append(file);
    }
    if (newestFirst) std::reverse(names.begin(),names.end());
    return names;
}
const QString batchSuffix=QString(18,'?')+".json";

void prune(const QDir &dir,const QString &prefix,const QString &suffix,int keep)
{
    const auto old=projectFiles(dir,prefix,suffix,true);
    for (int i=keep;i<old.size();++i) QFile::remove(dir.filePath(old[i]));
}
// The first save of each day keeps a copy of the previous state; the newest 10 copies are kept.
void backupBeforeSave(const QString &projectPath)
{
    if (!QFileInfo::exists(projectPath)) return;
    const QString stem = QFileInfo(projectPath).completeBaseName();
    QDir dir(siblingDirectory(projectPath, QStringLiteral("backups")));
    const QString today = QDate::currentDate().toString(QStringLiteral("yyyyMMdd"));
    if (dir.exists() && !projectFiles(dir,stem+"-"+today,"-??????.json").isEmpty()) return;
    if (!dir.mkpath(QStringLiteral("."))) return;
    const QString name = stem + QLatin1Char('-') + QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd-HHmmss")) + QStringLiteral(".json");
    if (QFile::copy(projectPath, dir.filePath(name))) prune(dir,stem,"-????????-??????.json",10);
}
}

ProjectStore::ProjectStore(const QString &path, QObject *parent) : QObject(parent)
{
    const QDir appDir(QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation));
    m_path = path.isEmpty() ? appDir.filePath(QStringLiteral("project.json")) : QFileInfo(path).absoluteFilePath();
    // Never overwrite the previous example workspace through an export.
    m_legacyWorkspacePath = path.isEmpty() ? appDir.filePath(QStringLiteral("demo-workspace.json")) : m_path + QStringLiteral(".demo.json");
    m_preferencesPath = path.isEmpty() ? appDir.filePath(QStringLiteral("appearance.ini")) : m_path + QStringLiteral(".ini");
}

TrendStore *ProjectStore::trends()
{
    if (!m_trends) {
        const auto path=QDir(siblingDirectory(m_path,"history")).filePath(QFileInfo(m_path).fileName()+".sqlite");
        m_trends=new TrendStore(path,this);
    }
    return m_trends;
}

QVariantMap ProjectStore::preferences() const
{
    QSettings settings(m_preferencesPath, QSettings::IniFormat);
    const bool light = settings.value("light", false).toBool();
    bool hasTransparency = false;
    const int transparency = settings.value("wallpaperTransparency").toInt(&hasTransparency);
    return {{"light", light},
            {"hasTheme", settings.contains("theme") || settings.contains("light")},
            {"wallpaperDarkLocked", settings.value("wallpaperDarkLocked", false).toBool()},
            {"wallpaperTransparency", hasTransparency && transparency >= 0 && transparency <= 100 ? transparency : -1},
            {"closeAction", settings.value("closeAction", QStringLiteral("ask")).toString()},
            {"theme", settings.value("theme", light ? QStringLiteral("light") : QStringLiteral("dark")).toString()}};
}

void ProjectStore::setPreferences(bool light, const QString &theme)
{
    QSettings settings(m_preferencesPath, QSettings::IniFormat);
    settings.setValue("light", light);
    settings.setValue("theme", theme.isEmpty() ? (light ? QStringLiteral("light") : QStringLiteral("dark")) : theme);
    emit preferencesChanged();
}

void ProjectStore::setWallpaperDarkLocked(bool locked)
{
    QSettings settings(m_preferencesPath, QSettings::IniFormat);
    settings.setValue("wallpaperDarkLocked", locked);
    emit preferencesChanged();
}

void ProjectStore::setWallpaperTransparency(int percent)
{
    QSettings settings(m_preferencesPath, QSettings::IniFormat);
    if (percent < 0)
        settings.remove("wallpaperTransparency");
    else
        settings.setValue("wallpaperTransparency", qMin(percent, 100));
    emit preferencesChanged();
}

void ProjectStore::setCloseAction(const QString &action)
{
    const QString normalized = (action == QLatin1String("tray") || action == QLatin1String("exit"))
                               ? action : QStringLiteral("ask");
    QSettings settings(m_preferencesPath, QSettings::IniFormat);
    settings.setValue("closeAction", normalized);
    emit preferencesChanged();
}

bool ProjectStore::isExportDestination(const QUrl &url) const
{
    return url.isLocalFile() && !sameFile(url.toLocalFile(), m_path)
        && !sameFile(url.toLocalFile(), m_legacyWorkspacePath);
}
QString ProjectStore::logDirectory() const { return siblingDirectory(m_path, QStringLiteral("logs")); }
QString ProjectStore::backupDirectory() const { return siblingDirectory(m_path, QStringLiteral("backups")); }
QString ProjectStore::quarantineDirectory() const { return siblingDirectory(m_path, QStringLiteral("quarantine")); }
QVariantMap ProjectStore::quarantineCurrent()
{
    if (!QFileInfo::exists(m_path)) {
        m_loaded = true;
        m_readable = true;
        m_revision.clear();
        return {{QStringLiteral("movedTo"), QString()}};
    }
    QLockFile lock(m_path + QStringLiteral(".lock"));
    if (!lock.tryLock()) return {{QStringLiteral("error"), QStringLiteral("另一窗口正在保存工程，请重试")}};
    QDir dir(quarantineDirectory());
    if (!dir.mkpath(QStringLiteral("."))) return {{QStringLiteral("error"), QStringLiteral("无法创建隔离存档目录")}};
    const QString stem = QFileInfo(m_path).completeBaseName();
    const QString stamp = QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd-HHmmss"));
    QString dest = dir.filePath(stem + QLatin1Char('-') + stamp + QStringLiteral(".corrupt.json"));
    for (int seq = 1; QFileInfo::exists(dest); ++seq)
        dest = dir.filePath(stem + QLatin1Char('-') + stamp + QLatin1Char('-') + QString::number(seq) + QStringLiteral(".corrupt.json"));
    if (!QFile::rename(m_path, dest)) {
        if (!QFile::copy(m_path, dest) || !QFile::remove(m_path))
            return {{QStringLiteral("error"), QStringLiteral("无法移动损坏的工程文件到隔离目录")}};
    }
    m_loaded = true;
    m_readable = true;
    m_revision.clear();
    return {{QStringLiteral("movedTo"), dest}};
}
QVariantMap ProjectStore::readText(const QUrl &url) const
{
    if (!url.isLocalFile()) return {{"error",QStringLiteral("请选择本地文件")}};
    QFile input(url.toLocalFile());
    if (!input.open(QIODevice::ReadOnly)) return {{"error",input.errorString()}};
    const auto bytes=input.readAll();
    if (input.error()!=QFileDevice::NoError) return {{"error",input.errorString()}};
    return {{"text",QString::fromUtf8(bytes)}};
}

QString ProjectStore::writeText(const QUrl &url,const QString &text) const
{
    if (!isExportDestination(url))
        return QStringLiteral("请选择独立的导出文件");
    return writeProject(url.toLocalFile(),text.toUtf8());
}

QVariantMap ProjectStore::readWebDirectory(const QUrl &url) const
{
    if (!url.isLocalFile()) return {{"error",QStringLiteral("请选择 Web 的 config 目录")}};
    const QDir dir(url.toLocalFile());
    QVariantMap result;
    bool found=false;
    for (const QString group:{"devices","variables","templates","lines","alarm-log"}) {
        const QString filename="web-"+group+".json";
        QFile input(dir.filePath(filename));
        if (!input.exists()) { result[group]=QVariantList{}; continue; }
        if (group!="alarm-log") found=true;
        if (!input.open(QIODevice::ReadOnly)) return {{"error",filename+" · "+input.errorString()}};
        QJsonParseError error;
        const auto bytes=input.readAll();
        if (input.error()!=QFileDevice::NoError) return {{"error",filename+" · "+input.errorString()}};
        const auto json=QJsonDocument::fromJson(bytes,&error);
        if (error.error!=QJsonParseError::NoError || (!json.isArray() && !(group=="templates" && json.isObject())))
            return {{"error",filename+QStringLiteral(" 格式无效，工程尚未导入")}};
        result[group]=json.toVariant();
    }
    if(!found) return {{"error",QStringLiteral("目录中未找到 Web 设备、变量、模板或产线配置")}};
    return result;
}

QVariantList ProjectStore::loadAlarmHistory() const
{
    QFile input(m_path+".alarms.json");
    if (!input.open(QIODevice::ReadOnly)) return {};
    return QJsonDocument::fromJson(input.readAll()).array().toVariantList();
}

QString ProjectStore::saveAlarmHistory(const QVariantList &events) const
{
    if(!QDir().mkpath(QFileInfo(m_path).absolutePath())) return QStringLiteral("无法创建报警历史目录");
    return writeProject(m_path+".alarms.json",QJsonDocument(QJsonArray::fromVariantList(events)).toJson());
}
QString ProjectStore::appendLog(const QString &level, const QString &source, const QString &message)
{
    QDir dir(logDirectory());
    if (!dir.mkpath(QStringLiteral("."))) return QStringLiteral("无法创建日志目录");
    const auto now = QDateTime::currentDateTime();
    const QString stem = QFileInfo(m_path).completeBaseName();
    const QString day = now.toString(QStringLiteral("yyyy-MM-dd"));
    if (day != m_lastLogDay) {
        m_lastLogDay = day;
        prune(dir,stem,"-????-??-??.log",30);
    }
    QFile file(dir.filePath(stem + QLatin1Char('-') + day + QStringLiteral(".log")));
    if (!file.open(QIODevice::WriteOnly | QIODevice::Append | QIODevice::Text)) return file.errorString();
    QString text = message;
    text.replace(QLatin1Char('\n'), QLatin1Char(' '));
    const QByteArray line = (now.toString(QStringLiteral("yyyy-MM-dd HH:mm:ss.zzz")) + QLatin1Char('\t') + level
                             + QLatin1Char('\t') + source + QLatin1Char('\t') + text + QLatin1Char('\n')).toUtf8();
    if (file.write(line) != line.size()) return file.errorString();
    return {};
}
// Durably queue each batch before touching the user-visible JSONL file.
// A single ProjectStore owns this project's audit stream.
QString ProjectStore::stageActions(const QVariantList &rows)
{
    if (rows.isEmpty()) return {};
    QDir dir(logDirectory());
    if (!dir.mkpath(".")) return "无法创建运行记录目录";
    const QString prefix=QFileInfo(m_path).fileName()+".audit-pending-";
    const auto files=projectFiles(dir,prefix,batchSuffix);
    const qint64 seq=files.isEmpty() ? 1 : files.last().mid(prefix.size(),18).toLongLong()+1;
    QJsonArray batch;
    for (const auto &v:rows) {
        auto row=QJsonObject::fromVariantMap(v.toMap());
        if (row["auditId"].toString().isEmpty())
            row["auditId"]=QUuid::createUuid().toString(QUuid::Id128);
        if (row["stamp"].toString().isEmpty())
            row["stamp"]=QDateTime::currentDateTime().toString("yyyy-MM-dd HH:mm:ss.zzz");
        batch.append(row);
    }
    QSaveFile pending(dir.filePath(prefix+QString::number(seq).rightJustified(18,'0')+".json"));
    const auto bytes=QJsonDocument(batch).toJson(QJsonDocument::Compact);
    if (!pending.open(QIODevice::WriteOnly) || pending.write(bytes)!=bytes.size() || !pending.commit())
        return pending.errorString();
    return {};
}

namespace {
// Only the oldest pending batch can have an incomplete append. Its prefix
// is always at the end of the day's file. Never truncate unrelated records.
QString appendDay(const QString &path,const QByteArray &chunk)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadWrite)) return file.errorString();
    const qint64 end=file.size();
    if (!file.seek(qMax<qint64>(0,end-chunk.size()-1))) return file.errorString();
    const QByteArray tail=file.readAll();
    if (file.error()!=QFileDevice::NoError) return file.errorString();
    if (tail.endsWith(chunk)) return {};
    qsizetype matched=0;
    // Locate the longest already-written prefix, including a torn last line.
    for (qsizetype i=0;i<tail.size();++i) {
        if ((i ? tail.at(i-1)=='\n' : end==tail.size()) && QByteArrayView(chunk).startsWith(QByteArrayView(tail).sliced(i))) {
            matched=tail.size()-i;
            break;
        }
    }
    if (end && !matched && !tail.endsWith('\n'))
        return "审计文件末行不完整，请检查原始记录";
    const auto n=chunk.size()-matched;
    if (!file.seek(end) || file.write(chunk.constData()+matched,n)!=n || !file.flush())
        return file.errorString();
    return {};
}
}

QString ProjectStore::recoverActions()
{
    QDir dir(logDirectory());
    const auto base=QFileInfo(m_path).fileName();
    const auto stem=base+".tasks-";
    const auto batches=projectFiles(dir,base+".audit-pending-",batchSuffix);
    for (const auto &name:batches) {
        QFile file(dir.filePath(name));
        if (!file.open(QIODevice::ReadOnly)) return file.errorString();
        const auto array=QJsonDocument::fromJson(file.readAll()).array();
        file.close();
        if (array.isEmpty()) return "审计待写批次损坏，已保留原文件";
        QMap<QString,QByteArray> days;
        for (const auto &item:array) {
            const auto row=item.toObject();
            const auto day=row["stamp"].toString().left(10);
            const auto date=QDate::fromString(day,Qt::ISODate);
            if (!date.isValid() || date.toString(Qt::ISODate)!=day || row["auditId"].toString().isEmpty())
                return "审计记录格式错误，已保留原文件";
            days[day]+=QJsonDocument(row).toJson(QJsonDocument::Compact)+'\n';
        }
        for (auto it=days.cbegin();it!=days.cend();++it) {
            const auto error=appendDay(dir.filePath(stem+it.key()+".jsonl"),it.value());
            if (!error.isEmpty()) return error;
        }
        if (!file.remove()) return file.errorString();
    }
    const auto today=QDate::currentDate().toString(Qt::ISODate);
    if (!batches.isEmpty() && today!=m_lastActionDay) {
        m_lastActionDay=today;
        prune(dir,stem,"????-??-??.jsonl",30);
    }
    return {};
}

QString ProjectStore::appendActions(const QVariantList &rows)
{
    const auto error=stageActions(rows);
    return error.isEmpty() ? recoverActions() : error;
}

QVariantMap ProjectStore::auditCsv(const QString &day) const
{
    const auto date=QDate::fromString(day,Qt::ISODate);
    if (!date.isValid() || date.toString(Qt::ISODate)!=day) return {{"error","日期格式应为 yyyy-MM-dd"}};
    QFile file(QDir(logDirectory()).filePath(QFileInfo(m_path).fileName()+".tasks-"+day+".jsonl"));
    if (!file.open(QIODevice::ReadOnly)) return {{"error","该日期没有可读取的审计记录"}};
    if (file.size()>32*1024*1024) return {{"error","当天记录超过 32 MiB，请使用本机 logs 中的原始 JSONL 文件"}};
    QString data=QString(QChar(0xfeff))+Csv::line({"时间","账号","角色","来源","来源 IP","关联号","扩展工程",
        "类别","设备","变量","地址","上次读值","采样时间戳(ms)","请求值","结果","说明"});
    int count=0;
    while (!file.atEnd()) {
        const auto row=QJsonDocument::fromJson(file.readLine()).object();
        if (row.isEmpty()) continue;
        QStringList line;
        for (const auto key:{"stamp","actor","role","source","ip","request","project","kind","device","point",
                              "address","oldValue","observedAt","newValue","result","message"})
            line.append(row[key].toString());
        if (line[14].isEmpty()) line[14]=row["failed"].toBool()?"失败":"成功";
        data+=Csv::line(line);
        ++count;
    }
    return {{"csv",data},{"count",count}};
}

QVariantList ProjectStore::recentActions() const
{
    QVariantList result;
    const QDir dir(logDirectory());
    const auto files=projectFiles(dir,QFileInfo(m_path).fileName()+".tasks-","????-??-??.jsonl",true);
    for(const auto &name:files){
        QFile file(dir.filePath(name));
        if(!file.open(QIODevice::ReadOnly))continue;
        if(file.size()>1024*1024) { file.seek(file.size()-1024*1024);file.readLine(); }
        const auto lines=file.readAll().split('\n');
        for(auto i=lines.crbegin();i!=lines.crend();++i){
            const auto row=QJsonDocument::fromJson(*i);
            if(row.isObject())result.append(row.toVariant());
            if(result.size()>=300)return result;
        }
    }
    return result;
}
QString ProjectStore::checkConfiguration(const QVariantMap &document) const
{
    return validate(QJsonObject::fromVariantMap(document));
}

QVariantMap ProjectStore::load()
{
    m_loaded = true;
    m_revision.clear();
    if (!QFileInfo::exists(m_path)) {
        m_readable = true;
        return {{"missing", true}};
    }
    const auto result = readProject(m_path, &m_revision);
    m_readable = result.contains("project");
    return result;
}

QString ProjectStore::save(const QVariantMap &project, bool replaceUnreadable)
{
    const auto obj = QJsonObject::fromVariantMap(project);
    const auto problem = validate(obj);
    if (!problem.isEmpty()) return problem;
    if (!m_loaded) return QStringLiteral("请先打开工程");
    if (!m_readable && !replaceUnreadable) return QStringLiteral("原工程无法读取，请导入有效工程恢复");
    if (!QDir().mkpath(QFileInfo(m_path).absolutePath())) return QStringLiteral("无法创建工程目录");
    QLockFile lock(m_path + QStringLiteral(".lock"));
    if (!lock.tryLock()) return QStringLiteral("另一窗口正在保存工程，请重试");
    QByteArray onDisk;
    if (QFileInfo::exists(m_path)) {
        QFile file(m_path);
        if (!file.open(QIODevice::ReadOnly)) return file.errorString();
        onDisk = revision(file.readAll());
        if (file.error() != QFileDevice::NoError) return file.errorString();
    }
    if (onDisk != m_revision)
        return QStringLiteral("现场工程已在其他窗口修改，请先导出当前配置，再重新打开工程");
    const auto bytes = QJsonDocument(obj).toJson();
    backupBeforeSave(m_path);
    const auto result = writeProject(m_path, bytes);
    if (result.isEmpty()) {
        m_revision = revision(bytes);
        m_readable = true;
    }
    return result;
}

QVariantMap ProjectStore::importFile(const QUrl &url) const
{
    if (!url.isLocalFile()) return {{"error", QStringLiteral("请选择本地工程文件")}};
    return readProject(url.toLocalFile());
}

QString ProjectStore::exportFile(const QUrl &url, const QVariantMap &project) const
{
    if (!url.isLocalFile()) return QStringLiteral("请选择本地保存位置");
    const auto obj = QJsonObject::fromVariantMap(project);
    const auto problem = validate(obj);
    if (!problem.isEmpty()) return problem;
    if (!isExportDestination(url))
        return QStringLiteral("此文件是当前工程，请另选备份位置");
    return writeProject(url.toLocalFile(), QJsonDocument(obj).toJson());
}
QVariantMap ProjectStore::importLines(const QUrl &url) const
{
    if (!url.isLocalFile()) return {{"error", QStringLiteral("请选择本地文件")}};
    QFile file(url.toLocalFile());
    if (!file.open(QIODevice::ReadOnly)) return {{"error", file.errorString()}};
    QJsonParseError error;
    const auto doc = QJsonDocument::fromJson(file.readAll(), &error);
    if (error.error != QJsonParseError::NoError) return {{"error", error.errorString()}};
    const auto root = doc.object();
    QJsonArray lines;
    if (doc.isArray()) {
        lines = doc.array();
    } else if (root.contains("format") || root.contains("schema")) {
        const bool current = root.value("format") == QStringLiteral("CommunicationWorkbench.Lines") && root.value("version").toInt() == 1;
        const bool legacy = !root.contains("format") && root.value("schema") == QStringLiteral("communicationkernel.lines.v1");
        if ((!current && !legacy) || !root.value("lines").isArray()) return {{"error", QStringLiteral("请选择产线配置文件")}};
        lines = root.value("lines").toArray();
    } else if ((root.contains("name") && root.contains("stations")) || (root.contains("Name") && root.contains("Stations"))) {
        lines.append(root);
    } else {
        return {{"error", QStringLiteral("请选择产线配置文件")}};
    }
    // The Web store omits station names. The QML importer resolves them against Device Management.
    if (!lines.isEmpty() && lines.first().toObject().contains("Stations")) {
        for (const auto entry : lines) {
            const auto webLine = entry.toObject();
            if (webLine.value("Name").toString().trimmed().isEmpty() || !webLine.value("Stations").isArray()
                || !objectArray(webLine, "Stations") || !objectArray(webLine, "Solo")
                || !objectArray(webLine, "Alarms") || !objectArray(webLine, "Params"))
                return {{"error", QStringLiteral("Web 产线配置格式无效")}};
        }
    } else if (const auto problem = validateLines(lines); !problem.isEmpty()) {
        return {{"error", problem}};
    }
    return {{"lines", lines.toVariantList()}};
}

QString ProjectStore::exportLines(const QUrl &url, const QVariantList &lines) const
{
    if (!isExportDestination(url))
        return QStringLiteral("请选择独立的产线配置文件");
    const auto array = QJsonArray::fromVariantList(lines);
    if (const auto issue = validateLines(array); !issue.isEmpty()) return issue;
    const QJsonObject document{{"format", "CommunicationWorkbench.Lines"}, {"version", 1}, {"lines", array}};
    return writeProject(url.toLocalFile(), QJsonDocument(document).toJson());
}
