#include "extensionframes.h"
#include "hookcoordinator.h"

#include <QBuffer>
#include <QtTest>

class StudioCoreTests : public QObject
{
    Q_OBJECT
private slots:
    void fragmentedOutput()
    {
        ExtensionFrames frames;
        QByteArray line;
        const QByteArray first = QStringLiteral("{\"地址\":\"一\"}\r\n").toUtf8();
        QBuffer source;
        source.setData(first.left(3));
        QVERIFY(source.open(QIODevice::ReadOnly));
        QCOMPARE(frames.read(source, line), ExtensionFrames::Waiting);
        QCOMPARE(frames.buffered(), 3);
        source.buffer().append(first.mid(3) + "{}\n{");
        QCOMPARE(frames.read(source, line), ExtensionFrames::Ready);
        QCOMPARE(line, first);
        QCOMPARE(frames.read(source, line), ExtensionFrames::Ready);
        QCOMPARE(line, "{}\n");
        QCOMPARE(frames.read(source, line), ExtensionFrames::Waiting);
        QCOMPARE(frames.buffered(), 1);
        source.buffer().append("}\n");
        QCOMPARE(frames.read(source, line), ExtensionFrames::Ready);
        QCOMPARE(line, "{}\n");
        QCOMPARE(frames.buffered(), 0);
    }

    void outputLimit()
    {
        constexpr auto limit = ExtensionFrames::limit;
        for (const auto &tail : {QByteArray("\n"), QByteArray(" "), QByteArray(" \n{}\n")}) {
            QBuffer source;
            source.buffer() = "{}" + QByteArray(limit - 3, ' ');
            QVERIFY(source.open(QIODevice::ReadOnly));
            ExtensionFrames frames;
            QByteArray line;
            QCOMPARE(frames.read(source, line), ExtensionFrames::Waiting);
            QCOMPARE(frames.buffered(), limit - 1);
            source.buffer().append(tail);
            if (tail == "\n") {
                QCOMPARE(frames.read(source, line), ExtensionFrames::Ready);
                QCOMPARE(line.size(), limit);
                QCOMPARE(frames.buffered(), 0);
            } else {
                QCOMPARE(frames.read(source, line), ExtensionFrames::Oversize);
                QVERIFY(line.isEmpty()); // Never pass a valid-looking prefix to the decoder.
            }
        }
    }

    void scopedStops()
    {
        HookCoordinator hooks;
        QObject host;
        const auto line = hooks.begin("整线启动", "L", "", nullptr, 0);
        const auto first = hooks.begin("工站启动", "L", "A", nullptr, 0);
        const auto second = hooks.begin("工站启动", "L", "B", nullptr, 0);
        const auto other = hooks.begin("工站启动", "M", "A", nullptr, 0);
        const auto reset = hooks.begin("工站复位", "L", "A", nullptr, 0);
        QVERIFY(hooks.begin("工站启动", "L", "A", nullptr, 0).isEmpty());
        QCOMPARE(hooks.activeCount(), 5);
        const int before = hooks.open(first, &host, false);
        int after = 0;
        connect(&hooks, &HookCoordinator::aborted, this, [&](int route, const QString &) {
            QCOMPARE(route, before);
            QVERIFY(hooks.beginAfter(first));
            after = hooks.open(first, &host, false);
        });
        hooks.cancelStarts("L", "A");
        QVERIFY(!hooks.cancellation(first).isEmpty());
        QVERIFY(!hooks.cancellation(line).isEmpty());
        QVERIFY(hooks.cancellation(second).isEmpty());
        QVERIFY(hooks.cancellation(other).isEmpty());
        QVERIFY(hooks.cancellation(reset).isEmpty());
        QVERIFY(!hooks.complete(before, &host));
        QVERIFY(!hooks.beginAfter(first));
        QVERIFY(after > 0 && !hooks.leased(after, &host));
        hooks.cancelStarts("L", "");
        QVERIFY(!hooks.cancellation(second).isEmpty());
        QVERIFY(hooks.complete(after, &host));
        hooks.finish(first);
        QCOMPARE(hooks.pendingCount(), 0);
        QCOMPARE(hooks.activeCount(), 4);
        QVERIFY(!hooks.begin("工站启动", "L", "A", nullptr, 0).isEmpty());
    }

    void ownershipAndShutdown()
    {
        HookCoordinator hooks;
        QObject caller, worker;
        QSignalSpy aborted(&hooks, &HookCoordinator::aborted);
        const auto id = hooks.begin("custom", "", "", &caller, 7);
        const int route = hooks.open(id, &worker, false);
        QVERIFY(!hooks.complete(route, &caller));
        QVERIFY(!hooks.forward(route, &worker, id));
        hooks.cancelInvoke(&worker, 7);
        hooks.cancelInvoke(&caller, 8);
        QVERIFY(hooks.leased(route, &worker));
        hooks.cancelInvoke(&caller, 7);
        QCOMPARE(aborted.size(), 1);
        QVERIFY(!hooks.leased(route, &worker));
        QVERIFY(!hooks.open(id, &worker, false));
        const auto id2 = hooks.begin("other", "", "", &caller, 8);
        const int next = hooks.open(id2, &worker, false);
        hooks.release(&worker);
        QCOMPARE(aborted.size(), 2);
        QVERIFY(!hooks.complete(next, &worker));
        hooks.release(&caller);
        QVERIFY(!hooks.cancellation(id2).isEmpty());
        QCOMPARE(hooks.pendingCount(), 0);
    }

    void replaceDeadline()
    {
        HookCoordinator hooks;
        QObject worker, other;
        QSignalSpy aborted(&hooks, &HookCoordinator::aborted);
        hooks.setTimeoutMs(100);
        const auto id = hooks.begin("参数下发", "L", "width", nullptr, 0);
        const int outer = hooks.open(id, &worker, true);
        QVERIFY(!hooks.forward(outer, &other, id));
        QVERIFY(!hooks.forward(outer, &worker, "unrelated"));
        QVERIFY(hooks.forward(outer, &worker, id));
        QVERIFY(!hooks.forward(outer, &worker, id));
        const int inner = hooks.open(id, &other, false);
        QTRY_COMPARE(aborted.size(), 1);
        QCOMPARE(aborted.first().at(0).toInt(), inner);
        QVERIFY(hooks.leased(outer, &worker));
        hooks.resume(outer);
        QVERIFY(!hooks.forward(outer, &worker, id));
        QTRY_COMPARE(aborted.size(), 2);
        QCOMPARE(aborted.last().at(0).toInt(), outer);
        QVERIFY(!hooks.complete(outer, &worker));
        QCOMPARE(hooks.pendingCount(), 0);
    }
};

QTEST_GUILESS_MAIN(StudioCoreTests)
#include "studio_core_tests.moc"
