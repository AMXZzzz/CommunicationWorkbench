import QtQuick
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"

// An independent TCP peer in the test extension verifies the actual lines
// received over the wire. No PLC, preconfigured workspace or camera required.
TestCase {
    name:"RawRequests"
    when:windowShown
    QtObject {
        id:store
        property string filePath:"raw-requests-test.json"
        function save(doc){return ""}
        function appendLog(level,source,message){}
        function loadAlarmHistory(){return []}
    }
    WorkbenchSession {id:session;runtime:testDisk.createFieldService();projectStore:store}
    StudioWindow {id:ui;workspace:session;persistent:false}
    property var frames:[]
    property var sends:[]
    Connections {
        target:session.runtime
        function onRawFrame(id,key,text,hex){frames.push(text)}
        function onRawSent(id,key,count,error){sends.push(error||count)}
    }
    function messages(){
        const rows=[]
        for(let i=0;i<ui.outputModel.count;++i)rows.push(ui.outputModel.get(i).body)
        return rows.join("\n")
    }
    function test_requestLifecycle(){
        const endpoint=testDisk.loopbackEndpoints()[0]
        verify(/^127\.0\.0\.1:\d+$/.test(endpoint))
        session.applyDocument({
            devices:[{id:"camera",name:"相机",protocol:"raw-tcp",endpoint,autoConnect:false,autoReconnect:false}],
            variables:[{deviceId:"camera",key:"channel",name:"扫码",kind:"自由协议",access:"RAW",
                        address:"",poll:false,split:true,rxEnd:"0D 0A",txEnd:"0D 0A",rxHex:false}],
            lines:[],templates:[]
        })
        session.workspaceReady=true
        verify(ui.prepare(),messages())
        const index=ui.projects.findIndex(p=>p.id==="Collector")
        verify(index>=0)
        const source=ui.disk.root()+"/Collector/Collector/Collector.cs"
        verify(testDisk.write(source,`
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using Workbench.SDK;

public sealed class Probe : Extension
{
    readonly RawChannel channel = (RawChannel)Variables.GetById("channel");
    TcpListener? listener;
    TcpClient? peer;

    public override async Task OnInitializeAsync()
    {
        var device = DeviceCatalog.GetById("camera");
        var ep = IPEndPoint.Parse(device.Endpoint);
        if (!ep.Address.Equals(IPAddress.Loopback)) throw new InvalidDataException();
        listener = new TcpListener(ep) { ExclusiveAddressUse = true };
        listener.Start();
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(Stopping);
        deadline.CancelAfter(TimeSpan.FromSeconds(8));
        await device.ConnectAsync();
        peer = await listener.AcceptTcpClientAsync(deadline.Token);
        peer.NoDelay = true;
        while (!device.IsConnected) await Task.Delay(20, deadline.Token);
        await channel.StartAsync();
        UI.AddCommand("测试请求", RunAsync);
    }

    static async Task Expect<T>(Func<Task> action) where T : Exception
    {
        try { await action(); }
        catch (T) { return; }
        throw new InvalidDataException("Expected " + typeof(T).Name);
    }

    async Task RunAsync()
    {
        var stream = peer!.GetStream();
        using var reader = new StreamReader(stream, Encoding.ASCII, false, 512, true);
        async Task Received(string expected)
        {
            var actual = await reader.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(4));
            if (actual != expected) throw new InvalidDataException($"Expected {expected}, got {actual}");
        }
        Task Reply(string text) => stream.WriteAsync(Encoding.ASCII.GetBytes(text)).AsTask();
        static bool IsCode(string frame) => frame.StartsWith("CODE,", StringComparison.Ordinal);

        // No FrameReceived subscription, cache access or global frame handler.
        var first = channel.RequestAsync("FIRST", 5000, IsCode, Stopping);
        await Received("FIRST");
        await Expect<InvalidOperationException>(() => channel.RequestAsync("CONCURRENT", 500, IsCode, Stopping));
        await Expect<InvalidOperationException>(() => channel.SendAsync("INTERLEAVE"));
        await Reply("ACK\\r\\nCODE,A\\r\\n");
        if (await first != "CODE,A") throw new InvalidDataException("First response");
        Log.Info("probe:exclusive");

        // Cancel only after the request filter has received the acknowledgement.
        using var cancel = new CancellationTokenSource();
        var acknowledged = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var pending = channel.RequestAsync("CANCEL", 5000, frame => {
            if (frame == "ACK") acknowledged.TrySetResult();
            return IsCode(frame);
        }, cancel.Token);
        await Received("CANCEL");
        await Reply("ACK\\r\\n");
        await acknowledged.Task.WaitAsync(TimeSpan.FromSeconds(4));
        cancel.Cancel();
        await Expect<OperationCanceledException>(() => pending);
        channel.ResetRequestState();
        Log.Info("probe:cancelled");

        var silent = channel.RequestAsync("TIMEOUT", 500, IsCode, Stopping);
        await Received("TIMEOUT");
        await Expect<TimeoutException>(() => silent);
        await Expect<InvalidOperationException>(() => channel.RequestAsync("BLOCKED", 500, IsCode, Stopping));
        channel.ResetRequestState();
        Log.Info("probe:timeout");

        var broken = channel.RequestAsync("MATCH", 5000, _ => throw new FormatException("bad frame"), Stopping);
        await Received("MATCH");
        await Reply("BAD\\r\\n");
        await Expect<FormatException>(() => broken);
        channel.ResetRequestState();
        var binary = channel.RequestFrameAsync("48 45 58", 5000, f => f.Text=="OK", Stopping, hex:true);
        await Received("HEX");
        await Reply("OK\\r\\n");
        var frame = await binary;
        if (frame.Hex.Replace(" ","")!="4F4B0D0A" || frame.Channel!=channel) throw new InvalidDataException("Frame data");

        // The ordinary event still sees filtered, matched and repeated unsolicited frames.
        channel.FrameReceived += frame => Log.Info("probe:event:" + frame);
        var next = channel.RequestAsync("NEXT", 5000, IsCode, Stopping);
        await Received("NEXT");
        await Reply("ACK\\r\\nCODE,B\\r\\n");
        if (await next != "CODE,B") throw new InvalidDataException("Recovery response");
        await Reply("IDLE\\r\\nIDLE\\r\\n");
        var disconnected = channel.RequestAsync("CLOSE", 5000, IsCode, Stopping);
        await Received("CLOSE");
        peer.Dispose();
        await Expect<IOException>(() => disconnected);
        Log.Info("probe:done");
    }

    public override void OnShutdown()
    {
        peer?.Dispose();
        listener?.Stop();
    }
}
`))
        compare(testDisk.generate(ui.disk.root(),"Collector"),"")
        ui.toggleProject(index)
        tryVerify(()=>["运行中","失败"].includes(ui.engine.status("Collector")),45000)
        compare(ui.engine.status("Collector"),"运行中",messages())
        const bridge=ui.engine.bridge
        const action=()=>bridge.actions.find(a=>a.title==="测试请求")
        tryVerify(()=>!!action() && bridge.enabled(action()))
        verify(bridge.trigger(action()))
        tryVerify(()=>!!action() && bridge.enabled(action()),15000)
        for(const step of ["exclusive","cancelled","timeout","done"])
            verify(messages().includes("probe:"+step),messages())
        const callbacks=()=>messages().split("\n").filter(s=>s.includes("probe:event:")).map(s=>s.split("probe:event:")[1])
        tryVerify(()=>callbacks().length>=4)
        compare(callbacks(),["ACK","CODE,B","IDLE","IDLE"])
        compare(frames,["ACK","CODE,A","ACK","BAD","OK","ACK","CODE,B","IDLE","IDLE"])
        compare(sends,["FIRST","CANCEL","TIMEOUT","MATCH","HEX","NEXT","CLOSE"].map(s=>s.length+2))
    }
    function cleanupTestCase(){
        ui.engine.shutdown()
        tryVerify(()=>!ui.engine.workers.size && !session.variables.live.rawChannels.size)
        session.disconnectAll()
    }
}
