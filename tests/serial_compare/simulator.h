#pragma once
#include <QElapsedTimer>
#include <QJsonArray>
#include <QString>

// Only the port owner appends wire events. The runner reads them after the runtime stops.
struct WireTrace {
    QElapsedTimer clock;
    QString scenario, protocol;
    QJsonArray events, received;
    int opens = 0;
    int badFrames = 0;
    double now() const { return clock.nsecsElapsed()/1e6; }
};
extern WireTrace trace;
