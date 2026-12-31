#include "readplan.h"
#include "modbuscodec.h"
#include "plcprotocol.h"
#include "mcprotocol.h"
#include "finsprotocol.h"
#include <QtEndian>
#include <algorithm>

namespace Polling {
QString Part::decode(const QByteArray &block) const
{
    if (mask) {
        const int bits = size == 1 ? quint8(block.at(offset)) : qFromBigEndian<quint16>(block.constData()+offset);
        return bits & mask ? "ON" : "OFF";
    }
    return Values::format(format,block.mid(offset,size));
}

struct Range {
    Part part;
    QString prefix;
    int index, period;
};

QList<Read> plan(const QVariantList &rows,const QString &protocol,const QString &order,int gapRegisters)
{
    QList<Read> result;
    QList<Range> ranges;
    const bool modbus = protocol=="modbus-tcp" || protocol=="modbus-rtu" || protocol=="modbus-ascii";
    const bool mew = protocol=="panasonic-mewtocol";
    const bool mc = protocol=="mitsubishi-mc", fins = protocol=="omron-fins";
    const bool s7 = protocol=="siemens-s7-1200" || protocol=="siemens-s7-200smart";
    // Leave headroom in the smallest supported S7 PDU. MEWTOCOL uses normal frames.
    // Opt-in for validated Modbus register maps only. Other protocols retain exact ranges.
    const int gap=modbus ? qBound(0,gapRegisters,2)*2 : 0;
    const int limit = modbus ? 240 : mew ? 54 : 200;
    for (int i=0; i<rows.size(); ++i) {
        const auto row=rows.at(i).toMap();
        const int period=qMax(1,row.value("period",200).toInt());
        Range range{{row,{}},{},i,period};
        auto &p=range.part;
        if (modbus) {
            Modbus::Request r;
            if (Modbus::prepare(row,order,false,{},r).isEmpty() && !r.bit) {
                range.prefix = r.pdu[0]==3 ? "holding:" : "input:";
                p.format=r;
                p.offset=qFromBigEndian<quint16>(r.pdu.constData()+1)*2;
                p.size=(r.bytes+1)&~1;
                p.mask=r.registerMask;
            }
        } else if (mew || s7 || mc || fins) {
            Plc::Request r;
            const auto error=mc ? Plc::prepareMc(row,order,false,{},r)
                                 : fins ? Plc::prepareFins(row,order,false,{},r)
                                 : mew ? Plc::prepareMew(row,1,order,false,{},r)
                                 : Plc::prepareS7(row,order,false,{},240,r);
            if (error.isEmpty() && !r.blockPrefix.isEmpty()) {
                range.prefix=r.blockPrefix;
                p.format=r;
                p.offset=r.byteOffset;
                p.size=s7 ? r.bytes : (r.bytes+1)&~1;
                if (r.bitIndex>=0) p.mask=1<<r.bitIndex;
            }
        }
        if (range.prefix.isEmpty() || p.size>limit) result.append(Read{i,period,row,{}});
        else ranges.append(range);
    }
    std::stable_sort(ranges.begin(),ranges.end(),[](const Range &a,const Range &b) {
        return std::tie(a.period,a.prefix,a.part.offset)<std::tie(b.period,b.prefix,b.part.offset);
    });
    for (int i=0;i<ranges.size();) {
        const auto &first=ranges.at(i);
        const int start=first.part.offset;
        int end=start;
        Read group{first.index,first.period,first.part.row,{}};
        do {
            const auto &next=ranges.at(i);
            const int last=next.part.offset+next.part.size;
            if (next.prefix!=first.prefix || next.period!=first.period ||
                next.part.offset>end+gap || last-start>limit) break;
            end=qMax(end,last);
            group.index=qMin(group.index,next.index);
            Part part=next.part;
            part.offset-=start;
            group.parts.append(part);
            ++i;
        } while (i<ranges.size());
        if (group.parts.size()==1) group.parts.clear();
        else {
            group.row["kind"]="Hex";
            const int radix=mc && (first.prefix=="W" || first.prefix=="ZR") ? 16 : 10;
            group.row["address"]=first.prefix+QString::number(s7 ? start : start/2,radix).toUpper();
            group.row["byteLength"]=end-start;
        }
        result.append(group);
    }
    return result;
}
}
