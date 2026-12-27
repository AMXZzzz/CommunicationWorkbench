#include "trendstore.h"
#include "csv.h"

#include <QDateTime>
#include <QJsonDocument>
#include <QJsonArray>
#include <QJsonObject>
#include <QElapsedTimer>
#include <QFileInfo>
#include <QDir>
#include <QFileInfo>
#include <QSaveFile>
#include <QSqlDatabase>
#include <QSqlError>
#include <QSqlQuery>
#include <QUuid>
#include <algorithm>
#include <utility>

namespace {
constexpr int maxPending=32768;
constexpr qint64 day=86400000;
QString token() { return QUuid::createUuid().toString(QUuid::Id128); }
QVariantMap failure(const QString &text) {return {{"error",text}};}

struct Connection {
    QSqlDatabase db;
    Connection():db(QSqlDatabase::addDatabase("QSQLITE",token())) {}
    ~Connection() {
        const auto name=db.connectionName();
        db.close();
        db=QSqlDatabase();
        QSqlDatabase::removeDatabase(name);
    }
};

// Keep extrema in chronological order. A bad sample breaks the polyline.
// Event markers never participate in scaling or become measured values.
struct Envelope {
    struct Point { qint64 time,segment; double value; };
    qint64 bucket=-1, segment=0, emitted=0;
    Point first{},last{},lo{},hi{};
    QVariantList points;
    void append(const Point &p) {
        if (emitted!=p.segment) points.append(QVariant(QVariantList{p.segment,QVariant()}));
        points.append(QVariant(QVariantList{p.time,p.value}));
        emitted=p.segment;
    }
    void flush() {
        if (bucket<0) return;
        append(first);
        if (hi.time<lo.time && hi.time>first.time && hi.time<last.time) append(hi);
        if (lo.time>first.time && lo.time<last.time) append(lo);
        if (hi.time>=lo.time && hi.time>first.time && hi.time<last.time) append(hi);
        if (last.time>first.time) append(last);
        bucket=-1;
    }
    void add(qint64 bin,qint64 time,double value) {
        const Point p{time,segment,value};
        if (bucket!=bin) {
            flush();
            first=lo=hi=p;
            bucket=bin;
        }
        if (value<lo.value) lo=p;
        if (value>hi.value) hi=p;
        last=p;
    }
};

QVariantMap readRange(const QString &path,const QVariantList &channels,qint64 from,qint64 until,const QString &file)
{
    Connection reader;
    reader.db.setDatabaseName(path);
    reader.db.setConnectOptions("QSQLITE_OPEN_READONLY;QSQLITE_BUSY_TIMEOUT=2000");
    if (!reader.db.open()) return failure(reader.db.lastError().text());
    QSaveFile csv(file);
    const bool exporting=!file.isEmpty();
    if (exporting) {
        if (!csv.open(QIODevice::WriteOnly)) return failure(csv.errorString());
        csv.write("\xef\xbb\xbf时间,Unix毫秒,设备,变量,地址,单位,类型,值,备注\r\n");
    }
    QVariantList series;
    int total=0;
    for (auto channel:channels) {
        auto meta=channel.toMap();
        const auto wire=meta.take("wire").toString();
        const auto name=meta["name"].toString(),unit=meta["unit"].toString(),device=meta["device"].toString();
        const auto address=meta["address"].toString();
        QSqlQuery query(reader.db);
        query.setForwardOnly(true);
        query.prepare("SELECT t,v,n,k FROM samples WHERE s=(SELECT id FROM series WHERE wire=?) AND t BETWEEN ? AND ? ORDER BY t,rowid");
        query.addBindValue(wire);
        query.addBindValue(from);
        query.addBindValue(until);
        if (!query.exec()) return failure(query.lastError().text());
        Envelope data;
        QVariantList markers;
        int count=0;
        qint64 last=0;
        const qint64 gap=qMax(1000,meta["period"].toInt()*3);
        const int resolution=qMax(1,int((until-from)/560));
        while (query.next()) {
            const auto t=query.value(0).toLongLong();
            const auto text=query.value(1).toString();
            const int kind=query.value(3).toInt();
            ++total;
            if (exporting) {
                const auto row=Csv::line({QDateTime::fromMSecsSinceEpoch(t).toString(Qt::ISODateWithMs),QString::number(t),
                    device,name,address,unit,QStringList{"采样","异常","写入","报警"}.value(kind),text,query.value(2).toString()}).toUtf8();
                if (csv.write(row)!=row.size()) return failure(csv.errorString());
                if (csv.pos()>256LL*1024*1024) return failure("导出超过 256 MiB，请缩短时间范围或减少变量");
                continue;
            }
            if (kind>0) {
                if (markers.size()==120) markers.removeFirst();
                markers.append(QVariant(QVariantList{t,kind,query.value(2).toString()}));
                if (kind!=1) continue;
            }
            if ((kind==1 || (last && t-last>gap)) && last) {
                // One segment identifier per break bounds chart payload even when reads alternate
                // between success and failure within a single pixel.
                data.segment=t;
                last=0;
            }
            if (kind==1) continue;
            ++count;
            const double value=text=="ON" ? 1 : text=="OFF" ? 0 : text.toDouble();
            data.add((t-from)/resolution,t,value);
            last=t;
        }
        if (query.lastError().isValid()) return failure(query.lastError().text());
        if (!exporting) {
            data.flush();
            if (data.segment!=data.emitted) data.points.append(QVariant(QVariantList{data.segment,QVariant()}));
            meta["resolution"]=resolution;
            meta["points"]=data.points;
            meta["markers"]=markers;
            meta["count"]=count;
            series.append(meta);
        }
    }
    if (exporting && !csv.commit()) return failure(csv.errorString());
    return {{"from",from},{"until",until},{"series",series},{"count",total}};
}
}

class TrendStore::Writer final : public QObject
{
    std::unique_ptr<Connection> connection;
    QHash<QString,int> ids;
    qint64 nextPrune=0;
    int capacity=0;
    QList<Sample> retained;
    QString failureText,checkpoint;
    QElapsedTimer elapsed;
    int attempts=0;
    bool restored=false,damaged=false;
    QString recoveryWarning;
    // Keep a recoverable copy on storage errors only. A transactional receipt
    // covers process termination between COMMIT and removing the checkpoint.
    bool persist(const QString &file) {
        QJsonArray rows;
        for (const auto &s:std::as_const(retained))
            rows.append(QJsonArray{s.wire,s.stamp,s.value,s.note,s.kind});
        const auto key=token();
        const auto bytes=QJsonDocument(QJsonObject{{"key",key},{"rows",rows}}).toJson(QJsonDocument::Compact);
        QSaveFile saving(file);
        if (!saving.open(QIODevice::WriteOnly) || saving.write(bytes)!=bytes.size() || !saving.commit()) return false;
        checkpoint=key;
        return true;
    }
    int restore(const QString &file) {
        if (restored) return 0;
        restored=true;
        QFile f(file);
        if (!f.exists()) return 0;
        damaged=true;
        if (!f.open(QIODevice::ReadOnly)) return 0;
        const auto doc=QJsonDocument::fromJson(f.readAll()).object();
        const auto rows=doc["rows"].toArray();
        checkpoint=doc["key"].toString();
        if (checkpoint.isEmpty() || rows.isEmpty() || rows.size()>maxPending) return 0;
        QList<Sample> result;
        for (auto v:rows) {
            const auto a=v.toArray();
            if (a.size()!=5 || a[0].toString().isEmpty() || a[1].toInteger()<=0 ||
                a[4].toInt(-1)<0 || a[4].toInt()>3) return 0;
            result.append({a[0].toString(),a[1].toInteger(),a[2].toString(),a[3].toString(),a[4].toInt()});
        }
        damaged=false;
        retained=std::move(result);
        return retained.size();
    }
public:
    struct Status {int added,done,pending; QString error; int dropped=0;};
    Status submit(const QString &path,QList<Sample> batch,int capacityMiB,bool shutdown) {
        const auto file=path+".pending";
        const int restoredCount=restore(file);
        if (damaged && recoveryWarning.isEmpty()) {
            checkpoint.clear();
            const auto backup=file+".invalid-"+token();
            if (QFile::rename(file,backup)) {
                damaged=false;
                recoveryWarning="历史待写文件损坏，已保留副本 "+backup;
            } else recoveryWarning="历史待写文件无法读取，已保留原文件，请检查 "+file;
        }
        // A previous session's backlog may arrive after new samples have already been queued.
        const int overflow=int(qMax<qsizetype>(0,retained.size()+batch.size()-maxPending));
        if (overflow) batch.resize(batch.size()-overflow);
        retained.append(std::move(batch));
        if (retained.isEmpty()) return {0,0,0,recoveryWarning,overflow};
        // Bounded fast retries, then probe at most once per 30 seconds.
        const int backoff=attempts>4 ? 30000 : 500 << qBound(0,attempts-1,3);
        if (!shutdown && attempts && elapsed.elapsed()<backoff)
            return {restoredCount,0,int(retained.size()),failureText,overflow};
        failureText=write(path,retained,capacityMiB);
        if (!failureText.isEmpty()) {
            attempts=qMin(5,attempts+1);
            elapsed.start();
            if (damaged || !persist(file)) failureText+=" · 待写副本保存失败";
            return {restoredCount,0,int(retained.size()),failureText,overflow};
        }
        attempts=0;
        if (!checkpoint.isEmpty()) {QFile::remove(file);checkpoint.clear();}
        const int done=retained.size();
        retained.clear();
        return {restoredCount,done,0,recoveryWarning,overflow};
    }
    QString open(const QString &path) {
        if (connection) return {};
        if (!QDir().mkpath(QFileInfo(path).absolutePath())) return "无法创建历史目录";
        auto handle=std::make_unique<Connection>();
        auto &db=handle->db;
        db.setDatabaseName(path);
        db.setConnectOptions("QSQLITE_BUSY_TIMEOUT=2000");
        if (!db.open()) return db.lastError().text();
        QSqlQuery q(db);
        for (auto sql:{"PRAGMA journal_mode=WAL","PRAGMA synchronous=NORMAL","PRAGMA journal_size_limit=8388608",
                "CREATE TABLE IF NOT EXISTS series(id INTEGER PRIMARY KEY, wire TEXT UNIQUE NOT NULL)",
                "CREATE TABLE IF NOT EXISTS samples(s INTEGER,t INTEGER,v TEXT,n TEXT,k INTEGER)",
                "CREATE INDEX IF NOT EXISTS series_time ON samples(s,t)",
                "CREATE INDEX IF NOT EXISTS samples_time ON samples(t)",
                "CREATE TABLE IF NOT EXISTS replay(id INTEGER PRIMARY KEY, token TEXT NOT NULL, n INTEGER NOT NULL)"})
            if (!q.exec(sql)) return q.lastError().text();
        connection=std::move(handle);
        return {};
    }
    QVariantMap usage(const QString &path) {
        if (!QFileInfo::exists(path)) return {{"bytes",0}};
        if (const auto error=open(path);!error.isEmpty()) return {{"error",error}};
        QSqlQuery q(connection->db);
        if (!q.exec("SELECT (page_count-freelist_count)*page_size, "
                    "(SELECT MIN(t) FROM samples), "
                    "(SELECT MAX(t) FROM samples) "
                    "FROM pragma_page_count,pragma_freelist_count,pragma_page_size") || !q.next())
            return {{"error",q.lastError().text()}};
        return {{"bytes",q.value(0)},{"oldest",q.value(1)},{"latest",q.value(2)}};
    }
    QString write(const QString &path,const QList<Sample> &batch,int capacityMiB) {
        if (capacity!=capacityMiB) {capacity=capacityMiB;nextPrune=0;}
        if (const auto err=open(path);!err.isEmpty()) return err;
        auto &db=connection->db;
        if (!db.transaction()) return db.lastError().text();
        const auto abort=[&](const QString &error) {
            db.rollback(); ids.clear(); return error;
        };
        int skip=0;
        if (!checkpoint.isEmpty()) {
            QSqlQuery ack(db);
            if (!ack.exec("SELECT token,n FROM replay WHERE id=1")) return abort(ack.lastError().text());
            if (ack.next() && ack.value(0).toString()==checkpoint) skip=ack.value(1).toInt();
            ack.finish();
            ack.prepare("INSERT OR REPLACE INTO replay VALUES(1,?,?)");
            ack.addBindValue(checkpoint);
            ack.addBindValue(batch.size());
            if (!ack.exec()) return abort(ack.lastError().text());
        }
        QSqlQuery insert(db),series(db),lookup(db);
        insert.prepare("INSERT INTO samples(s,t,v,n,k) VALUES(?,?,?,?,?)");
        series.prepare("INSERT OR IGNORE INTO series(wire) VALUES(?)");
        lookup.prepare("SELECT id FROM series WHERE wire=?");
        for (const auto &sample:batch) {
            if (skip>0) {--skip;continue;}
            int id=ids.value(sample.wire);
            if (!id) {
                series.bindValue(0,sample.wire);
                if (!series.exec()) return abort(series.lastError().text());
                lookup.bindValue(0,sample.wire);
                if (!lookup.exec() || !lookup.next()) return abort(lookup.lastError().text());
                id=lookup.value(0).toInt();
                lookup.finish();
                ids.insert(sample.wire,id);
            }
            insert.bindValue(0,id);
            insert.bindValue(1,sample.stamp);
            insert.bindValue(2,sample.value);
            insert.bindValue(3,sample.note);
            insert.bindValue(4,sample.kind);
            if (!insert.exec()) return abort(insert.lastError().text());
        }
        const qint64 now=QDateTime::currentMSecsSinceEpoch();
        if (now>=nextPrune) {
            QSqlQuery q(db);
            // Buffered extrema may arrive out of order. Evict by sample time.
            if (!q.exec("SELECT (page_count-freelist_count)*page_size FROM pragma_page_count,pragma_freelist_count,pragma_page_size") || !q.next())
                return abort(q.lastError().text());
            const bool full=q.value(0).toLongLong()>qint64(capacity)*1024*1024;
            q.finish();
            const auto where=full ? QString() : QString(" AND t<%1").arg(now-day-60000);
            if (!q.exec("DELETE FROM samples WHERE rowid IN (SELECT rowid FROM samples ORDER BY t,rowid LIMIT 32768)"+where))
                return abort(q.lastError().text());
            nextPrune=now+(q.numRowsAffected()>=32768?0:60000);
        }
        if (!db.commit()) return abort(db.lastError().text());
        return {};
    }
};

static bool validPolicy(const QVariantMap &o)
{
    auto within=[&](const QString &key,int lo,int hi){
        bool ok=false;
        const auto n=o.value(key).toInt(&ok);
        return ok && n>=lo && n<=hi && double(n)==o.value(key).toDouble();
    };
    return within("capacityMiB",64,32768) && within("intervalMs",0,60000)
        && within("heartbeatMs",qMax(1000,o.value("intervalMs").toInt()),3600000)
        && o.value("onChange").metaType().id()==QMetaType::Bool;
}

void TrendStore::applyPolicy(const QVariantMap &options)
{
    for(auto it=m_policy.begin();it!=m_policy.end();++it) it.value()=options.value(it.key());
    m_interval=m_policy["intervalMs"].toInt();
    m_heartbeat=m_policy["heartbeatMs"].toInt();
    m_onChange=m_policy["onChange"].toBool();
    emit policyChanged();
}

QString TrendStore::configure(const QVariantMap &options)
{
    if (!validPolicy(options)) return "容量 64–32768 MiB，间隔 0–60000 ms，最长间隔 1000–3600000 ms 且不能小于采样间隔";
    if (!QDir().mkpath(QFileInfo(m_path).absolutePath())) return "无法创建历史目录";
    QSaveFile file(m_path+".policy.json");
    const auto bytes=QJsonDocument::fromVariant(options).toJson();
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes)!=bytes.size() || !file.commit()) return file.errorString();
    finishWindows();
    flush();
    applyPolicy(options);
    return {};
}

void TrendStore::inspect()
{
    flush();
    QMetaObject::invokeMethod(m_writer,[this]{
        const auto result=m_writer->usage(m_path);
        QMetaObject::invokeMethod(this,[this,result]{m_usage=result;emit usageChanged();});
    });
}

TrendStore::TrendStore(QString path,QObject *parent)
    :QObject(parent),m_writer(new Writer),m_path(std::move(path))
{
    QFile settings(m_path+".policy.json");
    if (settings.exists()) {
        if (settings.open(QIODevice::ReadOnly)) {
            const auto options=QJsonDocument::fromJson(settings.readAll()).toVariant().toMap();
            if (validPolicy(options)) applyPolicy(options);
            else m_problem="历史采样配置无效，已使用默认策略";
        } else m_problem=settings.errorString();
    }
    m_writer->moveToThread(&m_thread);
    connect(&m_thread,&QThread::finished,m_writer,&QObject::deleteLater);
    m_thread.start();
    m_readers.setMaxThreadCount(2);
    if (QFile::exists(m_path+".pending")) postBatch({});
    connect(&m_timer,&QTimer::timeout,this,[this]{
        // Polling may be stopped or the device unplugged before the next interval.
        if (m_interval) {
            const auto now=QDateTime::currentMSecsSinceEpoch();
            for (auto &w:m_windows)
                if (w.latest.stamp && now-w.latest.stamp>=m_interval) drain(w,true);
        }
        flush();
        if (m_pendingRetry && !m_retryPosted) {m_retryPosted=true;postBatch({});}
        expire();
    });
    m_timer.start(750);
}

TrendStore::~TrendStore()
{
    finishWindows();
    postBatch(std::exchange(m_batch,{}),true);
    QMetaObject::invokeMethod(m_writer,[]{},Qt::BlockingQueuedConnection);
    m_thread.quit();
    m_thread.wait();
    m_readers.waitForDone();
}

void TrendStore::setProblem(const QString &text)
{
    if (m_problem==text) return;
    m_problem=text;
    emit problemChanged();
}

void TrendStore::push(const QString &wire,qint64 stamp,const QString &value,const QString &note,int kind)
{
    if (wire.isEmpty() || stamp<=0 || kind<0 || kind>3) return;
    bool number=false;
    if (kind==0 && value!="ON" && value!="OFF") {
        const auto v=value.toDouble(&number);
        if (!number || !qIsFinite(v)) return;
    }
    Sample s{wire,stamp,value.left(128),note.left(160),kind};
    if (!m_interval && !m_onChange) {append(s);return;}
    // Never coalesce alarms, operator writes, errors or the first good sample after an error.
    if (!m_windows.contains(wire) && m_windows.size()>=maxPending) finishWindows();
    auto &w=m_windows[wire];
    if (kind!=0) {
        drain(w,true);
        append(s);
        if (kind==1) w.recovering=true;
        return;
    }
    if (!w.last.stamp || w.recovering || stamp<w.last.stamp) {
        drain(w,true);
        append(s); w.last=s; w.recovering=false;
        return;
    }
    const auto elapsed=stamp-w.last.stamp;
    if (elapsed>=m_interval) {
        drain(w,false);
        if (!m_onChange || w.last.value!=s.value || stamp-w.last.stamp>=m_heartbeat) {
            append(s); w.last=s;
        }
        return;
    }
    // Preserve short excursions inside an archive interval in observation order.
    auto num=[](const QString &v){return v=="ON" ? 1.0 : v.toDouble();};
    if (num(s.value)<num(w.low.stamp?w.low.value:w.last.value)) w.low=s;
    if (num(s.value)>num(w.high.stamp?w.high.value:w.last.value)) w.high=s;
    w.latest=s;
}

void TrendStore::drain(Window &w,bool includeLast)
{
    if (!w.latest.stamp) return;
    if (w.low.stamp>w.high.stamp) std::swap(w.low,w.high);
    for (const auto *s:{&w.low,&w.high,&w.latest}) {
        if (s==&w.latest && !includeLast) break;
        if (s->stamp && s->stamp>=w.last.stamp && s->value!=w.last.value) {
            append(*s);w.last=*s;
        }
    }
    w.low={}; w.high={}; w.latest={};
}

void TrendStore::finishWindows()
{
    for (auto &w:m_windows) drain(w,true);
    m_windows.clear();
}

void TrendStore::append(const Sample &sample)
{
    if (m_pending+m_batch.size()>=maxPending) {
        ++m_dropped;
        if (m_dropped==1 || !(m_dropped%256)) emit problemChanged();
        return;
    }
    m_batch.append(sample);
    if (m_batch.size()>=1024) flush();
}

void TrendStore::flush()
{
    if (!m_batch.isEmpty()) postBatch(std::exchange(m_batch,{}));
}

void TrendStore::postBatch(QList<Sample> batch,bool shutdown)
{
    m_pending+=batch.size();
    const bool probe=batch.isEmpty();
    QMetaObject::invokeMethod(m_writer,[this,batch=std::move(batch),capacity=m_policy["capacityMiB"].toInt(),probe,shutdown]() mutable {
        const auto status=m_writer->submit(m_path,std::move(batch),capacity,shutdown);
        QMetaObject::invokeMethod(this,[this,status,probe]{
            if (probe) m_retryPosted=false;
            m_pending+=status.added-status.done-status.dropped;
            m_dropped+=status.dropped;
            const bool changed=m_pendingRetry!=status.pending || status.dropped;
            const bool recovering=m_pendingRetry>0;
            m_pendingRetry=status.pending;
            if ((!status.error.isEmpty() || recovering) && status.error!=m_problem) setProblem(status.error);
            else if (changed) emit problemChanged();
        });
    });
}

void TrendStore::expire()
{
    const auto now=QDateTime::currentMSecsSinceEpoch();
    for (auto it=m_jobs.begin();it!=m_jobs.end();)
        if (it->expires<now && !it->result.isEmpty()) it=m_jobs.erase(it); else ++it;
}

QString TrendStore::request(const QString &owner,const QVariantList &channels,int seconds,qint64 until,
                            bool csv,const QUrl &saveTo)
{
    if (channels.isEmpty() || channels.size()>4 || !QList<int>{600,3600,86400}.contains(seconds)
        || m_jobs.size()>=12 || owner.isEmpty()) return {};
    const auto now=QDateTime::currentMSecsSinceEpoch();
    if (until<=0 || until>now) until=now;
    if (owner!="desktop") {
        int outstanding=0;
        for (const auto &pending:std::as_const(m_jobs))
            if (pending.owner==owner && ++outstanding>=2) return {};
    }
    Job job;
    job.owner=owner;
    job.expires=now+120000;
    QString file;
    if (csv) {
        if (owner=="desktop") {
            if (!saveTo.isLocalFile() || !saveTo.toLocalFile().endsWith(".csv",Qt::CaseInsensitive)) return {};
            file=saveTo.toLocalFile();
        } else {
            job.directory=QSharedPointer<QTemporaryDir>::create();
            if (!job.directory->isValid()) return {};
            file=job.directory->filePath("trend.csv");
            job.download=QSharedPointer<QFile>::create(file);
        }
    }
    const auto id=token();
    m_jobs.insert(id,job);
    flush();
    QMetaObject::invokeMethod(m_writer,[this,channels,seconds,until,id,file]{
        const auto error=m_writer->open(m_path);
        m_readers.start([this,channels,seconds,until,id,file,error]{
            auto result=error.isEmpty()?readRange(m_path,channels,until-seconds*1000LL,until,file):failure(error);
            QMetaObject::invokeMethod(this,[this,id,result]{
                auto it=m_jobs.find(id);
                if (it==m_jobs.end()) return;
                if (it->abandoned) m_jobs.erase(it);
                else {it->result=result;it->expires=QDateTime::currentMSecsSinceEpoch()+120000;}
            });
        });
    });
    return id;
}

// A pending export owns a temporary directory until its writer has finished.
void TrendStore::discard(const QString &owner,const QString &ticket)
{
    for (auto it=m_jobs.begin();it!=m_jobs.end();) {
        if (it->owner!=owner || (!ticket.isEmpty() && it.key()!=ticket)) {++it;continue;}
        if (!it->result.isEmpty()) it=m_jobs.erase(it);
        else {it->abandoned=true;++it;}
    }
}

QVariantMap TrendStore::take(const QString &owner,const QString &id)
{
    auto it=m_jobs.find(id);
    if (it==m_jobs.end() || it->owner!=owner || it->abandoned) return failure("请求已过期，请重新查询");
    if (it->result.isEmpty()) return {{"pending",true}};
    auto data=it->result;
    if (it->download && !data.contains("error")) {
        auto &file=*it->download;
        if (!file.isOpen() && !file.open(QIODevice::ReadOnly)) data=failure(file.errorString());
        else {
            const auto bytes=file.read(96*1024);
            if (bytes.isEmpty() || file.error()!=QFileDevice::NoError) {
                m_jobs.erase(it);
                return failure("历史文件读取中断，请重新导出");
            }
            data["chunk"]=QString::fromLatin1(bytes.toBase64());
            if (!file.atEnd()) {
                it->expires=QDateTime::currentMSecsSinceEpoch()+60000;
                data["more"]=true;
                return data;
            }
        }
    }
    m_jobs.erase(it);
    return data;
}
