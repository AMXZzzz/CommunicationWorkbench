#pragma once
#include <QElapsedTimer>
#include <QVariantMap>
#include <algorithm>
#include <array>
#include <cmath>
#include <vector>

// Worker-thread rolling counters. Bound both storage and percentile work on very fast links.
class TrafficWindow
{
    struct Bucket { int frames=0, failures=0, timeouts=0, registers=0, maxWait=0; qint64 wait=0; QList<int> rtt; };
    std::array<Bucket,10> buckets;
    QElapsedTimer age;
    qint64 second=0;
    void advance() {
        const auto now=age.elapsed()/1000;
        second=qMax(second,now-10);
        while (second<now) buckets[++second%10]=Bucket{};
    }
public:
    TrafficWindow() { age.start(); }
    void record(int micros,bool failed,bool timeout,int registers,int wait=0) {
        advance();
        auto &b=buckets[second%10];
        ++b.frames;
        b.wait+=wait;
        b.maxWait=qMax(b.maxWait,wait);
        b.failures+=failed;
        b.timeouts+=timeout;
        if (!failed) {
            b.registers+=registers;
            if (b.rtt.size()<512) b.rtt.append(micros);
            else b.rtt[(b.frames-b.failures-1)%512]=micros;
        }
    }
    QVariantMap snapshot() {
        advance();
        int frames=0, errors=0, timedOut=0, registers=0;
        qint64 wait=0; int worst=0;
        std::vector<int> rtt;
        for (const auto &b:buckets) {
            wait+=b.wait; worst=qMax(worst,b.maxWait);
            frames+=b.frames; errors+=b.failures; timedOut+=b.timeouts; registers+=b.registers;
            rtt.insert(rtt.end(),b.rtt.cbegin(),b.rtt.cend());
        }
        if (!frames) return {};
        std::sort(rtt.begin(),rtt.end());
        const auto percentile=[&](int p){ return rtt.empty() ? -1.0 : rtt[(rtt.size()*p-1)/100]/1000.0; };
        const double seconds=qMax(1.0,age.elapsed()/1000.0-qMax(qint64(0),second-9));
        return {{"queueMs",double(wait)/frames},{"maxQueueMs",worst},{"frames",frames},{"errors",errors},{"timeouts",timedOut},{"timeoutRate",100.0*timedOut/frames},
                {"p50",percentile(50)},{"p95",percentile(95)},{"fps",frames/seconds},{"rps",registers/seconds}};
    }
};
