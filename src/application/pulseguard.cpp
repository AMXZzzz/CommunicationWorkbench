#include "pulseguard.h"
#include "modbuscodec.h"
#include "mcprotocol.h"
#include "finsprotocol.h"
#include <QUrl>
#include <QJsonDocument>
#include <QSaveFile>
#include <QFile>
#include <QDir>
#include <QFileInfo>
#include <algorithm>

void PulseGuard::open(const QString &file)
{
    path=file;
    QFile source(file);
    if (path.isEmpty() || !source.exists()) return;
    if (source.open(QIODevice::ReadOnly)) {
        const auto doc=QJsonDocument::fromJson(source.readAll());
        if (doc.isArray()) {
            pending=doc.toVariant().toList();
            if (std::all_of(pending.cbegin(),pending.cend(),[](const QVariant &v) {
                auto r=v.toMap();
                return r.contains("route") && r.contains("start") && r.contains("end")
                    && r.contains("area") && r.contains("bit") && r.contains("kind");
            })) return;
        }
    }
    pending.clear();
    failure="未确认脉冲记录读取失败，请检查 "+file;
}

void PulseGuard::save()
{
    if (path.isEmpty()) return;
    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile file(path);
    const auto data=QJsonDocument::fromVariant(pending).toJson(QJsonDocument::Compact);
    if (!file.open(QIODevice::WriteOnly) || file.write(data)!=data.size() || !file.commit())
        failure="未确认脉冲记录保存失败，退出前请核对现场";
    else failure.clear();
}

void PulseGuard::route(const QString &id,const QVariantMap &device)
{
    QStringList parts;
    for (auto k:{"protocol","endpoint","station","rack","slot"})
        parts<<device.value(k).toString().trimmed().toLower();
    if (parts[0]=="opc-ua" || parts[0]=="omron-fins" || parts[0]=="mitsubishi-mc") {
        const auto endpoint=device.value("endpoint").toString().trimmed();
        const bool ua=parts[0]=="opc-ua";
        QUrl url(ua && endpoint.startsWith("opc.tcp://",Qt::CaseInsensitive) ? endpoint : "tcp://"+endpoint);
        url.setScheme(ua ? "opc.tcp" : "tcp");
        if (url.port()<0) url.setPort(ua ? 4840 : parts[0]=="omron-fins" ? 9600 : 5000);
        parts={parts[0],url.toString(QUrl::FullyEncoded)};
    }
    if (parts[1].isEmpty()) parts[1]=id;
    routes[id]=parts.join('|');
}

QVariantMap PulseGuard::point(const QString &id,const QVariantMap &row) const
{
    const auto route=routes.value(id,id);
    auto address=row.value("address").toString().trimmed();
    // A string NodeId is case-sensitive. Never acknowledge a pulse using a
    // different node whose spelling happens to differ only in case.
    if (!route.startsWith("opc-ua|")) address=address.toLower();
    int area=0,offset=0,bit=-1,n=1;
    QString region=address;
    Values::Format format;
    Values::configure(format,row);
    if (route.startsWith("modbus-") && Modbus::parseAddress(address,area,offset,bit)) {
        region=QString::number(area);
        if (area>=3) n=qMax(1,(format.bytes+1)/2);
    }
    if (route.startsWith("mitsubishi-mc|")) {
        bool discrete=false;
        if (Plc::parseMcAddress(address,region,offset,discrete) && !discrete) n=qMax(1,(format.bytes+1)/2);
    } else if (route.startsWith("omron-fins|")) {
        Plc::Request request;
        if (Plc::prepareFins(row,"CDAB",false,{},request).isEmpty()) {
            region=request.blockPrefix;
            offset=request.byteOffset/2;
            bit=request.bitIndex;
            n=qMax(1,(request.bytes+1)/2);
        }
    } else if (route.startsWith("opc-ua|")) {
        const int semicolon=address.indexOf(';');
        const bool explicitNs=address.startsWith("ns=") && semicolon>0;
        const auto identifier=explicitNs ? address.mid(semicolon+1) : address;
        region="ns="+QString::number(explicitNs ? address.mid(3,semicolon-3).toUInt() : 0)+";"+
            (identifier.startsWith("i=") ? "i="+QString::number(identifier.mid(2).toUInt()) : identifier);
    }
    return {{"route",route},{"address",address},{"area",region},{"start",offset},{"end",offset+n},
            {"bit",bit},{"kind",format.kind},{"bytes",format.bytes}};
}

QString PulseGuard::blocked(const QString &id,const QVariantMap &row) const
{
    if (!failure.isEmpty() && pending.isEmpty()) return failure;
    if (pending.isEmpty()) return {};
    const auto p=point(id,row);
    for (const auto &v:pending) {
        const auto q=v.toMap();
        if (p["route"]!=q["route"] || p["area"]!=q["area"] ||
            p["start"].toInt()>=q["end"].toInt() || q["start"].toInt()>=p["end"].toInt()) continue;
        if (p["bit"].toInt()>=0 && q["bit"].toInt()>=0 && p["bit"].toInt()!=q["bit"].toInt()) continue;
        return q["address"].toString()+" 脉冲结果未知，请核对现场并读取原点位，确认归零前禁止重发";
    }
    return {};
}

void PulseGuard::uncertain(const QString &id,const QVariantMap &row)
{
    if (!blocked(id,row).isEmpty()) return;
    pending.append(point(id,row));
    save();
}

void PulseGuard::observe(const QString &id,const QVariantMap &row,const QString &value)
{
    if (pending.isEmpty() || value.isEmpty()) return;
    const auto kind=row.value("kind").toString();
    if (kind=="Hex") {
        QByteArray bytes;
        if (!Values::parseHex(value,bytes) || bytes.isEmpty() || bytes.size()!=row.value("byteLength",2).toInt() ||
            bytes!=QByteArray(bytes.size(),0)) return;
    } else if (kind!="Bool" || value!="OFF") {
        bool ok=false;
        if (value.toDouble(&ok)!=0 || !ok) return;
    }
    const auto p=point(id,row);
    const auto removed=pending.removeIf([&](const QVariant &v) {
        const auto q=v.toMap();
        for (auto k:{"route","area","start","end","bit","kind","bytes"})
            if (p[k]!=q[k]) return false;
        return true;
    });
    if (removed) save();
}

QString PulseGuard::status(const QString &id) const
{
    if (!failure.isEmpty()) return failure;
    QStringList addresses;
    for (const auto &v:pending) {
        const auto p=v.toMap();
        if (p["route"]==routes.value(id,id)) addresses<<p["address"].toString();
    }
    return addresses.isEmpty()?QString():"脉冲待核对 · "+addresses.join("、")+" · 需读回零值";
}
