#include "fieldscheduler.h"

#include <QDateTime>
#include <limits>

FieldScheduler::FieldScheduler(QObject *parent) : QObject(parent)
{
    m_clock.start();
    m_timer.setSingleShot(true);
    m_timer.setTimerType(Qt::PreciseTimer);
    connect(&m_timer, &QTimer::timeout, this, &FieldScheduler::pump);
}

QString FieldScheduler::nextToken(const QString &prefix)
{
    return prefix + QString::number(++m_serial);
}

void FieldScheduler::arm(qint64 deadline)
{
    const int delay = int(qBound(qint64(0), deadline - m_clock.elapsed(), qint64(std::numeric_limits<int>::max())));
    if (!m_timer.isActive() || m_timer.remainingTime() > delay)
        m_timer.start(delay);
}

void FieldScheduler::configureRoute(const QString &id,const QString &protocol,const QString &order,int gapRegisters)
{
    m_config[id]={protocol,order,gapRegisters};
    if (auto it=m_routes.find(id); it!=m_routes.end()) rebuild(id,*it);
}

void FieldScheduler::rebuild(const QString &id,Route &route)
{
    const auto config=m_config.value(id);
    // A reconnect or new plan supersedes any outstanding sample, even for the same generation.
    route.timings.clear();
    route.degraded.clear();
    route.volume={};
    route.points={};
    route.active={};
    for (const auto &read:Polling::plan(route.rows,config.protocol,config.order,config.gap))
        route.points.push({0,read});
}

void FieldScheduler::replacePolling(const QVariantList &rows, int generation)
{
    m_generation = generation;
    QHash<QString,Route> next;
    for (int i = 0; i < rows.size(); ++i) {
        const auto row = rows.at(i).toMap();
        const auto id = row.value("deviceId").toString();
        if (id.isEmpty() || !row.value("poll").toBool() || row.value("access") == "WO"
            || row.value("kind") == "自由协议" || row.value("address").toString().trimmed().isEmpty()) continue;
        next[id].rows.append(row);
    }
    for (auto it=next.begin(); it!=next.end(); ++it) rebuild(it.key(),it.value());
    // Keep at most one outstanding read per route, even during repeated reconfiguration.
    for (auto it = m_routes.cbegin(); it != m_routes.cend(); ++it) {
        if (it->pending.isEmpty()) continue;
        auto &route = next[it.key()];
        route.pending = it->pending;
    }
    m_routes.swap(next);
    arm(0);
}

void FieldScheduler::Intervals::sample(qint64 now)
{
    if (last>=0) {
        ms[cursor]=int(qMin<qint64>(now-last,INT_MAX));
        cursor=(cursor+1)%ms.size();
        count=qMin(int(ms.size()),count+1);
    }
    last=now;
}

QVariantMap FieldScheduler::Intervals::stats() const
{
    if (!count) return {};
    qint64 sum=0;
    int peak=0;
    for (int i=0;i<count;++i) {sum+=ms[i];peak=qMax(peak,ms[i]);}
    return {{"mean",qRound(double(sum)/count)},{"max",peak},{"count",count}};
}

void FieldScheduler::diagnostics(QVariantMap &links,QVariantMap &periods) const
{
    const auto second=m_clock.elapsed()/1000;
    for (auto it=m_routes.cbegin();it!=m_routes.cend();++it) {
        int points=0,frames=0;
        for (const auto &b:it->volume)
            if (second-b.second<10) {points+=b.points;frames+=b.frames;}
        for (auto t=it->timings.cbegin();t!=it->timings.cend();++t)
            if (t->count) periods.insert(t.key(),t->stats());
        if (!links.contains(it.key())) continue;
        auto stats=links.value(it.key()).toMap();
        if (points) stats["mergeRate"]=100.0*(points-frames)/points;
        if (!it->degraded.isEmpty()) stats["degraded"]=it->degraded.cbegin().value();
        links[it.key()]=stats;
    }
    if (guard.active()) for (auto it=m_config.cbegin();it!=m_config.cend();++it) {
        const auto message=guard.status(it.key());
        if (message.isEmpty()) continue;
        auto stats=links.value(it.key()).toMap();
        stats["pulseWarning"]=message;
        links[it.key()]=stats;
    }
}

void FieldScheduler::pump()
{
    const auto now = m_clock.elapsed();
    for (auto it = m_pulses.begin(); it != m_pulses.end(); ++it) {
        auto &p = it.value();
        if (p.stage != Pulse::Waiting) continue;
        if (p.due > now) { arm(p.due); continue; }
        p.stage = Pulse::Resetting;
        p.token = nextToken("pulse/");
        emit writeRequested(it.key(),p.token,p.row,p.reset);
    }
    for (auto it = m_routes.begin(); it != m_routes.end(); ++it) {
        auto &route = it.value();
        const auto &id = it.key();
        if (!m_online.contains(id) || route.points.empty() || !route.pending.isEmpty() || m_pulses.contains(id)) continue;
        if (route.points.top().due > now) { arm(route.points.top().due); continue; }
        if (channelBusy && channelBusy(id)) { arm(now+50); continue; }
        auto task = route.points.top();
        route.points.pop();
        task.due = now + task.read.period;
        route.active = task;
        route.pending = nextToken("poll/");
        route.generation = m_generation;
        emit readRequested(id,route.pending,task.read.row);
    }
}

void FieldScheduler::manualRead(const QString &id,const QString &token,const QVariantMap &row)
{
    if (guard.active()) m_manual.insert({id,token},row);
    emit readRequested(id,token,row);
}

void FieldScheduler::manualWrite(const QString &id,const QString &token,const QVariantMap &row,const QString &input)
{
    const auto blocked=guard.blocked(id,row);
    if (blocked.isEmpty()) emit writeRequested(id,token,row,input);
    else emit variableResult(id,token,"write",{},blocked);
}

void FieldScheduler::pulse(const QString &id, const QString &ticket, const QVariantMap &row,
                           const QString &value, int milliseconds)
{
    if (milliseconds <= 0 || m_pulses.contains(id)) {
        emit variableResult(id,ticket,"write",{},"脉冲时长无效或上一次脉冲尚未完成");
        return;
    }
    const auto blocked=guard.blocked(id,row);
    if (!blocked.isEmpty()) {
        emit variableResult(id,ticket,"write",{},blocked);
        return;
    }
    Values::Format format;
    format.order=m_config.value(id).order;
    Values::configure(format,row);
    if (format.bytes<=0 || format.bytes>65535 || format.kind=="String" || format.kind=="StringFp") {
        emit variableResult(id,ticket,"write",{},"脉冲仅支持布尔、数值或定长 Hex，未置位");
        return;
    }
    const QString reset=format.kind=="Hex" ? QString(format.bytes*2,'0') : QStringLiteral("0");
    QByteArray bytes;
    QString error=Values::encode(format,value,bytes);
    if (error.isEmpty()) error=Values::encode(format,reset,bytes);
    if (!error.isEmpty()) {
        emit variableResult(id,ticket,"write",{},"脉冲编码失败，未置位："+error);
        return;
    }
    Pulse p{ticket,nextToken("pulse/"),reset,row,milliseconds};
    p.row.remove("_lease"); // An acknowledged pulse must reset even after logout.
    m_pulses.insert(id,p);
    emit writeRequested(id,p.token,row,value);
}

void FieldScheduler::complete(const QString &id, const QString &token, const QString &operation,
                              const QString &value, const QString &error)
{
    if (token.startsWith("poll/")) {
        auto route = m_routes.find(id);
        if (route == m_routes.end() || route->pending != token) return;
        route->pending.clear();
        if (!route->active.read.row.isEmpty() && route->generation == m_generation && m_online.contains(id)) {
            const auto task=route->active;
            const auto &read=task.read;
            const auto stamp=QDateTime::currentMSecsSinceEpoch();
            const auto now=m_clock.elapsed(),second=now/1000;
            auto &bucket=route->volume[second%10];
            if (bucket.second!=second) bucket={second};
            ++bucket.frames;
            ++bucket.points;
            if (read.parts.isEmpty()) {
                if (!task.once) route->points.push(task);
                if (error.isEmpty()) {
                    guard.observe(id,read.row,value);
                    route->timings[read.row.value("key").toString()].sample(m_clock.elapsed());
                }
                emit pollResult(id,read.row.value("key").toString(),m_generation,value,error,stamp);
            } else {
                const auto bytes=QByteArray::fromHex(value.toLatin1());
                if (!error.isEmpty() || bytes.size()!=read.row.value("byteLength").toInt()) {
                    const bool temporary=error.contains("超时") || error.contains("timeout",Qt::CaseInsensitive)
                        || error.contains("异常码 06") || error.contains("繁忙");
                    route->degraded[read.index]=temporary ? "通讯超时或忙，单点补采后重试合并" :
                        "块读取被拒，已拆分 · "+(error.isEmpty()?QString("长度异常"):error.left(64));
                    int index=route->rows.size()+read.index;
                    for (const auto &part:read.parts)
                        route->points.push({now,{index++,read.period,part.row,{}},temporary});
                    if (temporary)route->points.push({now+read.period,read});
                } else {
                    route->degraded.remove(read.index);
                    bucket.points+=int(read.parts.size())-1;
                    route->points.push(task);
                    const auto generation=m_generation;
                    for (const auto &part:read.parts) {
                        const auto observation=part.decode(bytes);
                        guard.observe(id,part.row,observation);
                        route->timings[part.row.value("key").toString()].sample(now);
                        emit pollResult(id,part.row.value("key").toString(),generation,observation,{},stamp);
                    }
                }
            }
        }
        arm(0);
        return;
    }
    if (!token.startsWith("pulse/")) {
        if (operation=="read" && !m_manual.isEmpty()) {
            const auto row=m_manual.take({id,token});
            if (!row.isEmpty() && error.isEmpty()) guard.observe(id,row,value);
        }
        emit variableResult(id,token,operation,value,error);
        return;
    }
    auto it = m_pulses.find(id);
    if (it == m_pulses.end() || it->token != token || operation != "write") return;
    auto &p = it.value();
    p.token.clear();
    const auto ticket = p.ticket;
    // A qualified UA success (e.g. GoodClamped) can still energize a point.
    // Schedule the reset, retain the warning and require an actual zero readback.
    const bool acceptedWithWarning=error.startsWith("OPC UA 已接受写入");
    if (p.stage == Pulse::Asserting && (error.isEmpty() || acceptedWithWarning)) {
        p.acceptedWarning=error;
        p.stage = Pulse::Waiting;
        p.due = m_clock.elapsed() + p.duration;
        arm(p.due);
        emit pulseNotice(id,ticket,acceptedWithWarning ? error+"，等待复位" : QStringLiteral("脉冲置位已确认，等待复位"));
        return;
    }
    // A competing change can belong to a different writer. Do not clear it on retry.
    if (p.stage == Pulse::Resetting && !error.isEmpty() && !p.retried && !acceptedWithWarning && !error.startsWith("读改写冲突")) {
        p.retried = true;
        p.stage = Pulse::Waiting;
        p.due = m_clock.elapsed() + 200;
        arm(p.due);
        emit pulseNotice(id,ticket,"脉冲复位未确认，正在重试");
        return;
    }
    const bool asserted = p.stage != Pulse::Asserting;
    // A local validation failure or explicit protocol rejection is not a lost acknowledgement.
    const bool refused=error.contains("未写入") || error.contains("未发送") ||
        error.startsWith("Modbus 异常码") || error.startsWith("读改写冲突");
    const auto warning=p.acceptedWarning;
    if (!warning.isEmpty() || (!error.isEmpty() && (asserted || !refused))) guard.uncertain(id,p.row);
    const auto blocked=guard.blocked(id,p.row);
    m_pulses.erase(it);
    const auto outcome = error.isEmpty() ? (warning.isEmpty()?QString():warning+" · "+blocked) :
        (asserted ? "脉冲复位未确认：" : "脉冲置位未确认：") + error + (blocked.isEmpty()?QString("，请核对现场"):" · "+blocked);
    emit variableResult(id,ticket,"write",value,outcome);
    arm(0);
}

void FieldScheduler::cancelPulse(const QString &id)
{
    if (!m_pulses.contains(id)) return;
    const auto p = m_pulses.take(id);
    guard.uncertain(id,p.row);
    emit variableResult(id,p.ticket,"write",{},"脉冲复位未确认，请核对现场");
    arm(0);
}

void FieldScheduler::linkState(const QString &id, const QString &state)
{
    auto pulse = m_pulses.find(id);
    if (state == "online") {
        m_online.insert(id);
        if (pulse != m_pulses.end() && pulse->stage == Pulse::Reconnecting) {
            pulse->stage = Pulse::Waiting;
            pulse->due = 0;
            emit pulseNotice(id,pulse->ticket,"设备已重连，正在补发脉冲复位");
        }
        arm(0);
        return;
    }
    m_online.remove(id);
    if (auto route=m_routes.find(id); route!=m_routes.end()) {
        route->pending.clear();
        rebuild(id,*route);
    }
    if (pulse == m_pulses.end()) return;
    if (state == "connecting" && pulse->stage == Pulse::Reconnecting) return;
    if (state == "reconnecting" && pulse->stage != Pulse::Asserting) {
        pulse->stage = Pulse::Reconnecting;
        pulse->token.clear();
        emit pulseNotice(id,pulse->ticket,"脉冲复位将在自动重连后补发");
    } else cancelPulse(id);
}
