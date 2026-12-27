#include "trendstore.h"
#include "csv.h"

#include <QDateTime>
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
public:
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
                "CREATE INDEX IF NOT EXISTS series_time ON samples(s,t)"})
            if (!q.exec(sql)) return q.lastError().text();
        connection=std::move(handle);
        return {};
    }
    QString write(const QString &path,const QList<Sample> &batch) {
        if (const auto err=open(path);!err.isEmpty()) return err;
        auto &db=connection->db;
        if (!db.transaction()) return db.lastError().text();
        const auto abort=[&](const QString &error) {
            db.rollback(); ids.clear(); return error;
        };
        QSqlQuery insert(db),series(db),lookup(db);
        insert.prepare("INSERT INTO samples(s,t,v,n,k) VALUES(?,?,?,?,?)");
        series.prepare("INSERT OR IGNORE INTO series(wire) VALUES(?)");
        lookup.prepare("SELECT id FROM series WHERE wire=?");
        for (const auto &sample:batch) {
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
            // Append order follows observation time. Reuse free pages rather than vacuuming a live database.
            if (!q.exec("SELECT (page_count-freelist_count)*page_size FROM pragma_page_count,pragma_freelist_count,pragma_page_size") || !q.next())
                return abort(q.lastError().text());
            const bool full=q.value(0).toLongLong()>512LL*1024*1024;
            q.finish();
            const auto where=full ? QString() : QString(" AND t<%1").arg(now-day-60000);
            if (!q.exec("DELETE FROM samples WHERE rowid IN (SELECT rowid FROM samples ORDER BY rowid LIMIT 32768)"+where))
                return abort(q.lastError().text());
            nextPrune=now+(q.numRowsAffected()>=32768?0:60000);
        }
        if (!db.commit()) return abort(db.lastError().text());
        return {};
    }
};

TrendStore::TrendStore(QString path,QObject *parent)
    :QObject(parent),m_writer(new Writer),m_path(std::move(path))
{
    m_writer->moveToThread(&m_thread);
    connect(&m_thread,&QThread::finished,m_writer,&QObject::deleteLater);
    m_thread.start();
    m_readers.setMaxThreadCount(2);
    connect(&m_timer,&QTimer::timeout,this,[this]{flush();expire();});
    m_timer.start(750);
}

TrendStore::~TrendStore()
{
    flush();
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
    if (m_pending+m_batch.size()>=maxPending) {setProblem("历史队列已满，部分采样未记录");return;}
    m_batch.append(Sample{wire,stamp,value.left(128),note.left(160),kind});
    if (m_batch.size()>=1024) flush();
}

void TrendStore::flush()
{
    if (m_batch.isEmpty()) return;
    m_pending+=m_batch.size();
    QMetaObject::invokeMethod(m_writer,[this,batch=std::exchange(m_batch,QList<Sample>{})]{
        const auto error=m_writer->write(m_path,batch);
        QMetaObject::invokeMethod(this,[this,count=batch.size(),error]{
            m_pending-=count;
            if (!error.isEmpty()) setProblem(error);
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
