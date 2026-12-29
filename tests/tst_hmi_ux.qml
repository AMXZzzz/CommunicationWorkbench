import QtQuick
import QtTest
import Workbench.Theme
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import Workbench.Mes
import Workbench.Lines
import Workbench.Variables
import Workbench.Log
import Workbench.Settings
import Workbench.Templates
import Workbench.Shell
import "../qml/Workbench/Domain/MesObservations.js" as Observations
import "../remote/trend-plot.js" as Plot

Item {
    id: root
    width: 1280
    height: 820
    property var perfDevices: []

    WorkbenchTheme {
        id: theme
        themeId: "dark"
        motionEnabled: false
    }

    // 1. Topology card under test
    TopologyStationFace {
        id: topoCard
        width: 274; height: 158
        theme: theme
        stationIndex: 0
        stationName: "贴片机"
        protocol: "panasonic-mewtocol"
        bindingStates: ["bound", "bound", "optional", "invalid"]
        alarms: []
        selected: false; hovered: false; dragging: false; focused: false; inViewport: true
        property string editedRole: ""
        onEditPoint: role => editedRole = role
    }

    // 2. Toast banner under test
    ToastBanner {
        id: toast
        theme: theme
    }

    // 3. FieldMonitor under test
    FieldMonitor {
        id: monitor
        width: 1200; height: 700
        visible: false
        theme: theme
        activeWorkspace: true
        devices: [
            { id: "d1", name: "上板机 PLC", protocol: "modbus-tcp", endpoint: "127.0.0.1:502", station: "1", order: "ABCD", online: false },
            { id: "d2", name: "印刷机 PLC", protocol: "siemens-s7-1200", endpoint: "127.0.0.1:102", station: "1", order: "ABCD", online: true }
        ]
        rows: [
            { key: "r_ro", device: 1, deviceId: "d2", name: "只读点", address: "DB1.DBW0", kind: "UInt16", access: "RO", poll: true, period: 200 }
        ]
        lines: [
            {
                id: "L1", name: "测试产线 1", masterDeviceId: "", mapping: ["1", "0", "2"],
                kpis: [], params: [], rules: [], solos: [],
                stations: [
                    { id: "s1", name: "工站 1", deviceId: "d1", bindings: { state: "", start: "", stop: "", reset: "" }, commands: { start: { value: "1", mode: "pulse", pulseMs: 300 } }, rules: [] },
                    { id: "s2", name: "工站 2", deviceId: "d2", bindings: { state: "", start: "r_ro", stop: "", reset: "" }, commands: { start: { value: "1", mode: "pulse", pulseMs: 300 } }, rules: [] }
                ]
            }
        ]
    }

    // 4. LinePage under test for precision jump
    LinePage {
        id: linePage
        width: 1100; height: 680
        visible: false
        theme: theme
        devices: monitor.devices
        variableRows: monitor.rows
        lines: monitor.lines
    }

    // 5. 4000-point VarWorkingSet + VarTable under test
    VarWorkingSet {
        id: perfStore
        devices: root.perfDevices
    }
    VarTable {
        id: perfTable
        width: 900; height: 500
        visible: false
        theme: theme
        pointStore: perfStore
        routeLabel: function(idx) { return "PLC " + idx }
    }

    // 6. C++ LogPage under test
    LogPage {
        id: logPage
        width: 900; height: 500
        visible: false
        theme: theme
    }

    Component { id:settingsView; SettingsPage {logDirectory:"logs"; backupDirectory:"backups"} }
    Component { id:templatesView; TemplatePage {} }
    Component { id:primaryButton; ShellButton {text:"下发"; primary:true; enabled:false} }
    Component { id:writeButton; VarAction {text:"写入"; primary:true; enabled:false} }

    // Existing StringFp points can be edited through the generic variable form.
    VarEditor {
        id: varEditor
        theme: theme
    }

    QtObject {
        id: trendMock
        property var variableRows:[{key:"p",name:"温度",address:"40001",kind:"Int16"}]
        property var live:trendMock
        property var trends:trendMock
        property string problem:""
        function chartable(row){return true}
        function trendQuery(owner,keys,span,end,csv,file){return "request"}
        function take(owner,id){
            return {from:1000,until:601000,count:2,series:[{name:"温度",device:"测试机",unit:"℃",period:200,
                points:[[2000,14],[3000,15],[4000,null],[5000,12]],markers:[[2000,3,"报警"]]}]}
        }
    }
    TrendDialog {id:trend;theme:theme;workspace:trendMock}

    // F1 context-aware interactive user manual under test
    UserManualDialog {
        id: manualDialog
        theme: theme
    }

    TestCase {
        id: tc
        name: "HmiUx"
        when: windowShown

    function test_trend_cursor_expiry(){
        const series = {points:[[2000, 14]]}
        compare(Plot.trendValue(series, 3000), 14)
        compare(Plot.trendValue(series, 3001), null)
        series.resolution = 5000
        compare(Plot.trendValue(series, 7000), 14)
        compare(Plot.trendValue(series, 7001), null)
        series.period = 2000
        compare(Plot.trendValue(series, 8000), 14)
        compare(Plot.trendValue(series, 8001), null)
    }

    function test_trend_plot_and_cursors(){
        trend.showPoint("p")
        tryVerify(()=>trend.data!==null)
        const chart=findChild(trend,"trendPlot")
        verify(chart && chart.width>600 && chart.height>250)
        mouseClick(chart,125,100)
        mouseClick(chart,260,100)
        compare(trend.cursors.length,2)
        verify(trend.cursors[0]<trend.cursors[1])
        compare(trend.until,601000)
        trend.close()
    }
    function test_topology_no_ratio_and_alarm_only() {
        // User explicitly removed 0/4 ratio from topology card top bar.
        compare(findChild(topoCard, "lineBindRatio0"), null)
        const alarmBadge = findChild(topoCard, "lineActiveAlarm0")
        verify(alarmBadge !== null)
        compare(alarmBadge.visible, false)

        // When an active alarm fires, badge pops visible.
        topoCard.alarms = [{ code: "ALM-204", name: "飞达缺料", severity: "alarm" }]
        compare(alarmBadge.visible, true)

        // All 4 Scheme-B semantic binding ports exist.
        verify(findChild(topoCard, "lineStateBinding0") !== null)
        verify(findChild(topoCard, "lineStartBinding0") !== null)
        compare(findChild(topoCard, "lineStopBinding0").invalid, false)
        compare(findChild(topoCard, "lineResetBinding0").invalid, true)
        compare(topoCard.boundCount, 2)

        topoCard.alarms = []
        compare(alarmBadge.visible, false)
    }

    function test_flow_summary_separates_state_and_connection_counts() {
        const width=monitor.width
        try {
            monitor.visible=true
            const connections=findChild(monitor,"fieldConnections_L1")
            const stopped=findChild(monitor,"fieldCount_stop")
            tryVerify(()=>stopped.visible && connections.text.startsWith("·  "))
            verify(connections.text.includes("在线  ·  "))
            monitor.width=510
            tryVerify(()=>!stopped.visible && !connections.text.startsWith("·"))
        } finally {
            monitor.visible=false
            monitor.width=width
        }
    }

    function test_line_scroll_hints_follow_content_edges() {
        const width=linePage.width
        const height=linePage.height
        const item=name=>findChild(linePage,name)
        const topo=item("lineTopoViewport"), form=item("lineProperties")
        const edges=(view,before,after)=>tryVerify(()=>
            item(view.objectName+"LeadingEdge").visible===before &&
            item(view.objectName+"TrailingEdge").visible===after, 2000, view.objectName)
        try {
            linePage.width=900
            linePage.height=660
            linePage.visible=true
            tryVerify(()=>topo.contentWidth>topo.width && form.contentHeight>form.height)
            topo.contentX=0
            form.contentY=0
            edges(topo,false,true)
            edges(form,false,true)
            topo.contentX=(topo.contentWidth-topo.width)/2
            form.contentY=(form.contentHeight-form.height)/2
            edges(topo,true,true)
            edges(form,true,true)
            topo.contentX=topo.contentWidth-topo.width
            form.contentY=form.contentHeight-form.height
            edges(topo,true,false)
            edges(form,true,false)
            linePage.width=1440
            linePage.height=1600
            edges(topo,false,false)
            edges(form,false,false)
        } finally {
            topo.contentX=0
            form.contentY=0
            linePage.visible=false
            linePage.width=width
            linePage.height=height
        }
    }

    function test_overview_uses_solid_theme_surface() {
        const original=theme.themeId
        const summary=findChild(monitor,"fieldOverview")
        try {
            for(const id of ["azure-gaze","light","dark"]){
                theme.themeId=id
                compare(summary.color,theme.surface)
                compare(summary.color.a,1)
            }
        } finally {theme.themeId=original}
    }

    function test_solo_offline_matches_station() {
        const oldTheme=theme.themeId, oldLines=monitor.lines, oldDevices=monitor.devices
        const aux={id:"aux",name:"空压机变频器",online:false,protocol:"panasonic-mewtocol",endpoint:"192.168.0.90:9094"}
        try {
            monitor.devices=oldDevices.concat([aux])
            monitor.lines=[Object.assign({},oldLines[0],{solos:[{id:"solo",deviceId:"aux",metrics:[]}]})]
            monitor.visible=true
            tryVerify(()=>!!findChild(monitor,"fieldSoloPeriod0")?.visible)
            const solo=findChild(monitor,"fieldSoloPeriod0"),station=findChild(monitor,"fieldState_s1")
            for(const id of ["light","dark"]){
                theme.themeId=id
                waitForRendering(solo)
                compare(solo.text,"离线")
                compare(station.text,solo.text)
                compare(solo.color,station.color)
                compare(solo.font.pixelSize,station.font.pixelSize)
                compare(solo.font.bold,station.font.bold)
                compare(solo.parent.border.color,station.parent.border.color)
                compare(solo.parent.color,station.parent.color)
                compare(solo.parent.height,station.parent.height)
                verify(!solo.truncated)
            }
            monitor.devices=oldDevices.concat([Object.assign({},aux,{online:true})])
            tryCompare(findChild(monitor,"fieldSoloPeriod0"),"text","无指标")
            monitor.devices=oldDevices.concat([Object.assign({},aux,{online:true,protocol:"raw-tcp"})])
            tryCompare(findChild(monitor,"fieldSoloPeriod0"),"text","在线")
            verify(findChild(monitor,"fieldSoloChannel0").visible)
            monitor.devices=oldDevices
            tryCompare(findChild(monitor,"fieldSoloPeriod0"),"text","绑定失效")
        } finally {
            monitor.visible=false
            monitor.lines=oldLines
            wait(0) // Allow the old line delegates to be released before restoring the shared device list.
            monitor.devices=oldDevices
            theme.themeId=oldTheme
        }
    }

    function test_solo_raw_reading_and_snapshot() {
        const oldTheme=theme.themeId,oldLines=monitor.lines,oldDevices=monitor.devices,oldRows=monitor.rows
        const aux={id:"aux",name:"TCP 设备",online:true,protocol:"raw-tcp",endpoint:"127.0.0.1:1234"}
        const row={key:"rx",deviceId:"aux",name:"通道 01",kind:"自由协议",access:"RAW",rxHex:false}
        const part=id=>findChild(monitor,"fieldSolo"+id+"0")
        const timestamp=new Date(2026,11,28,22,42,53,186).getTime()
        function patch(reading) {
            Object.assign(monitor.rows[1],reading)
            ++monitor.readingRevision
        }
        try {
            monitor.devices=oldDevices.concat([aux])
            monitor.lines=[Object.assign({},oldLines[0],{stations:[],solos:[
                {id:"stream",deviceId:"aux",metrics:[]},
                {id:"plc",deviceId:"d2",metrics:[{variableKey:"r_ro"}]}
            ]})]
            monitor.visible=true
            tryVerify(()=>!!part("Preview")?.visible)
            compare(part("Preview").text,"未配置自由协议通道")
            monitor.rows=[oldRows[0],row]
            tryCompare(part("Preview"),"text","暂无接收数据")
            compare(part("Inspect").enabled,false)
            compare(part("Time").text,"—")
            compare(part("Channel").text,row.name)
            const height=part("Card").height
            compare(height,findChild(monitor,"fieldSoloCard1").height)

            patch({value:"",rawBytes:0,observedAt:timestamp})
            tryCompare(part("Inspect"),"enabled",true)
            compare(part("Time").text,"22:42:53.186")
            compare(part("Bytes").text,"0 B")
            compare(part("Preview").text,"空报文")
            const data="<b>原文</b>\n"+ "0123456789".repeat(40)
            patch({value:data,rawBytes:414,rawHex:false,rxHex:true})
            compare(part("Format").text,"文本")
            compare(part("Bytes").text,"414 B")
            const preview=part("Preview")
            tryVerify(()=>preview.truncated && preview.lineCount===1)
            compare(preview.textFormat,Text.PlainText)
            verify(preview.text.startsWith("<b>原文</b>↵"))
            compare(part("Card").height,height)
            const button=part("Inspect")
            waitForRendering(button)
            mouseClick(button,button.width/2,button.height/2)
            const detail=findChild(button.parent,"fieldSoloDetail0")
            verify(!!detail)
            tryCompare(detail,"opened",true)
            compare(detail.width,part("Card").width)
            compare(detail.height,height)
            const message=findChild(detail.contentItem,"fieldSoloMessage0")
            verify(message.readOnly && message.selectByMouse && message.textFormat===TextEdit.PlainText)
            compare(message.text,data)
            patch({value:"01 02",rawHex:true,rxHex:false,observedAt:timestamp+1,rawBytes:2})
            compare(message.text,data) // The visible selection stays pinned to the opened frame.
            compare(preview.text,"01 02")
            compare(part("Format").text,"HEX")
            compare(part("Bytes").text,"2 B")
            keyClick(Qt.Key_Escape)
            tryCompare(detail,"visible",false)
            mouseClick(button,button.width/2,button.height/2)
            tryCompare(detail,"opened",true)
            compare(message.text,"01 02")
            mouseClick(findChild(detail.contentItem,"fieldSoloClose0"))
            tryCompare(detail,"visible",false)

            monitor.toggleFreeze()
            patch({value:"DATA",rawBytes:4,rawHex:false,observedAt:timestamp+2})
            compare(preview.text,"01 02")
            compare(part("Time").text,"22:42:53.187")
            monitor.toggleFreeze()
            tryCompare(preview,"text","DATA")
            monitor.devices=oldDevices.concat([Object.assign({},aux,{online:false})])
            tryCompare(part("Format"),"text","历史数据 · 文本")
            compare(preview.color,theme.muted)
            patch({stale:true})
            monitor.devices=oldDevices.concat([aux])
            compare(part("Format").text,"历史数据 · 文本")
            patch({stale:false,observedAt:timestamp+3})
            for (const id of ["light","dark"]) {
                theme.themeId=id
                compare(preview.color,theme.accentInk)
                compare(part("Format").text,"文本")
                compare(part("Time").text,"22:42:53.189")
                compare(part("Card").height,height)
            }
            monitor.devices=oldDevices.concat([Object.assign({},aux,{protocol:"raw-serial",endpoint:"COM1"})])
            verify(part("Inspect").visible)
        } finally {
            monitor.visible=false
            monitor.lines=oldLines
            monitor.frozen=null
            monitor.devices=oldDevices
            monitor.rows=oldRows
            theme.themeId=oldTheme
        }
    }

    function test_light_navigation_and_disabled_controls() {
        const original=theme.themeId
        const button=createTemporaryObject(primaryButton,root,{theme:theme})
        const write=createTemporaryObject(writeButton,root,{theme:theme})
        try {
            theme.themeId="light"
            verify(theme.sidebar.r>.9 && theme.sidebar.g>.9 && theme.sidebar.b>.9)
            verify(theme.navInk.r<.3 && theme.navAccent.r<.3)
            compare(monitor.stateColor("offline"),theme.offlineInk)
            compare(monitor.stateColor("alarm"),theme.red)
            compare(write.contentItem.color.toString(),theme.disabledInk.toString())
            compare(write.background.color.toString(),theme.disabledFill.toString())
            compare(button.background.color.toString(),theme.disabledFill.toString())
            compare(button.opacity,1)
            button.enabled=true
            compare(button.background.color,theme.accent)
            theme.themeId="dark"
            button.enabled=false
            verify(button.opacity<1)
            compare(monitor.stateColor("offline"),theme.muted)
        } finally {theme.themeId=original}
    }

    function test_history_settings_load_and_save(){
        let saved=null
        const store={policy:{capacityMiB:256,intervalMs:250,heartbeatMs:5000,onChange:true},usage:{bytes:1048576},
            inspect:()=>{},configure:o=>{saved=o;return ""}}
        const view=createTemporaryObject(settingsView,root,{theme:theme,width:980,height:720,trends:store})
        view.selected=8
        const editor=findChild(view,"archivePolicy")
        tryVerify(()=>!!editor && editor.visible)
        const capacity=findChild(editor,"archiveCapacity")
        compare(capacity.text,"256")
        capacity.text="768"
        findChild(editor,"archiveSave").clicked()
        compare(saved.capacityMiB,768)
        compare(saved.intervalMs,250)
        compare(saved.heartbeatMs,5000)
        verify(saved.onChange)
    }
    function test_settings_actions_follow_form() {
        const view=createTemporaryObject(settingsView,root,{theme:theme,width:1240,height:800})
        const info=findChild(view,"settingsInformation")
        const tasks=findChild(view,"settingsTasks")
        const actions=findChild(view,"settingsActions")
        tryVerify(()=>tasks.width>0 && actions.height>0)
        tryVerify(()=>Math.abs(tasks.mapToItem(actions,0,tasks.height).y+16)<2)
        view.width=800;view.height=360
        tryVerify(()=>info.contentHeight>info.height && info.height>0)
        verify(actions.mapToItem(view,0,actions.height).y<=view.height)
        info.contentY=info.contentHeight-info.height
        view.selected=2
        tryCompare(info,"contentY",0)
        view.selected=0
        tryVerify(()=>info.contentHeight>info.height && info.height>0)
    }

    function test_empty_states_reflect_filters() {
        const view=createTemporaryObject(templatesView,root,{theme:theme,width:930,height:480})
        const empty=findChild(view,"templateEmptyState")
        verify(empty.visible && empty.glyph==="templates")
        verify(findChild(view,"createFirstTemplate").visible)
        const state=findChild(logPage,"logEmptyState")
        logPage.visible=true
        logPage.reset([])
        try {
            tryCompare(state,"visible",true)
            compare(state.glyph,"log")
            logPage.toggleFreeze()
            compare(state.glyph,"clock")
            logPage.toggleFreeze()
            logPage.searchText="没有这条记录"
            compare(state.glyph,"search")
            logPage.resetFilters()
            logPage.record("日志","INF","通讯")
            tryCompare(state,"visible",false)
        } finally {
            if(logPage.frozen)logPage.toggleFreeze()
            logPage.reset([])
            logPage.visible=false
        }
    }

    function test_disabled_reason_transparency() {
        const st1 = monitor.lines[0].stations[0]
        const st2 = monitor.lines[0].stations[1]
        const r1 = monitor.workflow.stationDisabledReason(st1, "start")
        verify(r1.includes("不参与"))
        const offline = Object.assign({},st1,{bindings:{start:"r_start"}})
        verify(monitor.workflow.stationDisabledReason(offline,"start").includes("离线"))
        const r2 = monitor.workflow.stationDisabledReason(st2, "start")
        verify(r2.includes("只读"))
        const rLine = monitor.workflow.lineDisabledReason(monitor.lines[0], "start")
        verify(rLine.length > 0)

        monitor.visible = true
        wait(40)
        const btn = findChild(monitor, "fieldStation_s2_start")
        compare(findChild(monitor,"fieldState_s1").text, "离线")
        compare(findChild(monitor,"fieldProtocol_s1").text, "Modbus TCP")
        compare(findChild(monitor,"fieldEndpoint_s1").text, "127.0.0.1:502")
        compare(findChild(monitor,"fieldReadout_s1").text, "设备未连接")
        compare(findChild(monitor,"fieldState_s2").text, "在线")
        compare(findChild(monitor,"fieldReadout_s2").text, "—")
        verify(findChild(monitor,"fieldMonitorOnly_s1").visible)
        compare(findChild(monitor,"fieldStation_s1_start"), null)
        compare(findChild(monitor,"fieldStation_s2_stop"), null)
        const header=findChild(monitor,"fieldLineHeader_"+monitor.lines[0].id)
        for(const command of ["stop","reset"]){
            const button=findChild(header,"fieldLine_"+command)
            verify(button.visible && !button.enabled)
            verify(button.disabledReason.includes("未绑定"))
        }
        compare(findChild(monitor,"fieldStation_s1").height, findChild(monitor,"fieldStation_s2").height)
        verify(btn !== null)
        compare(btn.enabled, false)
        verify(btn.disabledReason.includes("只读"))
        const lineStart = findChild(monitor, "fieldLine_start")
        verify(lineStart !== null)
        compare(lineStart.enabled, false)
        verify(lineStart.disabledReason.length > 0)
        monitor.visible = false
    }

    function test_station_alarm_and_reading() {
        const originalRows = monitor.rows
        const originalLines = monitor.lines
        try {
            monitor.rows = [Object.assign({},originalRows[0],{name:"班次产量",unit:"pcs",note:"本班合格数",lastReadAt:Date.now(),lastReadValue:0})]
            const station = Object.assign({},originalLines[0].stations[1],{valueKey:"r_ro",bindings:{state:"r_ro"}})
            monitor.lines = [Object.assign({},originalLines[0],{stations:[station]})]
            monitor.visible = true
            wait(40)
            const flow = findChild(monitor,"fieldStationFlow_L1")
            compare(flow.endpointLabel({endpoint:"COM4 · 9600 8N1",station:"3",protocol:"modbus-rtu"}),"COM4 · 站 3")
            compare(findChild(flow,"fieldState_s2").text, "已停止")
            const valueLabel=findChild(flow,"fieldValue_s2"), readout=findChild(flow,"fieldReadout_s2")
            compare(valueLabel.text, "0")
            compare(readout.text, "班次产量")
            const readoutTip=findChild(readout,"fieldReadout_s2Tip")
            verify(findChild(valueLabel,"fieldValue_s2Tip").text.endsWith("\n备注　本班合格数\n查看变量详情"))
            verify(readoutTip.text.endsWith("\n备注　本班合格数"))
            const alarms = [{name:"低料位",severity:"warning",lineId:"L1",stationId:"s2"},
                            {name:"飞达缺料",severity:"alarm",lineId:"L1",stationId:"s2"}]
            flow.alarmsByStation = Observations.stationAlarms(alarms,"L1")
            compare(readout.text, "飞达缺料")
            verify(!readoutTip.text.includes("本班合格数"))
            compare(findChild(flow,"fieldStationAlarms_s2").alarms.length, 2)
            compare(findChild(flow,"fieldValue_s2").visible, false)
            flow.alarmsByStation = new Map()
            compare(findChild(flow,"fieldValue_s2").visible, true)
        } finally {
            monitor.visible = false
            monitor.rows = originalRows
            monitor.lines = originalLines
        }
    }

    function test_variable_tooltip_wrapping_and_diagnostics() {
        const oldRows=monitor.rows, oldLines=monitor.lines
        const title="AM600进口轨道控制器第一段输送宽度实际反馈值（靠出口）"
        const barcode="LOT-A2455-123456-ABCDEFGHIJ-20261226-00012345"
        const note="0=不可调，1=就绪，2=调宽中，3=完成，4=拒收。".repeat(28)
        const point={deviceId:"d2",key:"value",name:title,address:"400051",kind:"String",
            access:"RO",poll:true,period:2000,lastReadAt:Date.now(),lastReadValue:barcode,note}
        const station={id:"s",name:"检测站",deviceId:"d2",bindings:{state:"r_ro"},valueKey:"value",rules:[]}
        try {
            monitor.rows=[Object.assign({},oldRows[0],{poll:false}),point]
            monitor.lines=[Object.assign({},oldLines[0],{stations:[station],kpis:[],
                solos:[{id:"solo",deviceId:"d2",metrics:[{variableKey:"value",label:"条码"}]}]})]
            monitor.visible=true
            const label=findChild(monitor,"fieldValue_s")
            tryVerify(()=>label?.visible && label.width>0)
            waitForRendering(label)
            mouseMove(label,label.width/2,label.height/2)
            const tip=findChild(label,"fieldValue_sTip")
            tryVerify(()=>tip.visible)
            const part=id=>findChild(tip.contentItem,"variableTip"+id)
            const name=part("Heading"), reading=part("Reading"), diagnostic=part("Diagnostic")
            tryVerify(()=>name.lineCount>1 && reading.lineCount>1 && diagnostic.visible)
            compare(name.text,title)
            compare(reading.text,barcode)
            compare(diagnostic.text,"状态点位未开轮询")
            for(const text of [name,reading,diagnostic,part("Footer")]){
                verify(text.visible && !text.truncated && text.paintedWidth<=text.width+1)
                const pos=text.mapToItem(tip.contentItem,0,0)
                verify(pos.y>=0 && pos.y+text.height<=tip.contentItem.height+1)
            }
            verify(reading.y>=name.height && part("Note").truncated)
            verify(tip.contentItem.truncated && tip.height<=360)
            verify(part("Footer").text.includes("完整详情"))
            const solo=findChild(monitor,"fieldSoloMetric_value")
            verify(!!solo)
            const soloTip=findChild(solo,solo.objectName+"Tip")
            compare(soloTip.note,note)
            compare(soloTip.readingText,barcode)
            compare(soloTip.heading,"条码")
            mouseMove(monitor,1,1)
            tryVerify(()=>!tip.visible)
        } finally {
            monitor.visible=false
            monitor.rows=oldRows
            monitor.lines=oldLines
        }
    }

    function test_station_monitor_cards() {
        const originalRows = monitor.rows, originalLines = monitor.lines, originalDevices = monitor.devices
        const line = linePage.schema.clone(originalLines[0])
        const rows = []
        const names = ["当前宽度","目标宽度","调宽状态","运行模式"]
        const models = ["SC2","AM600"]
        // Alternate ownership in the saved list. Both former subvalues are also KPIs.
        for (let i=0; i<4; ++i) {
            for (const [n,s] of line.stations.entries()) {
                const key=s.deviceId+"-"+i, unit=i<2?"mm":""
                const value=i===2 ? 0 : n*10+i
                rows.push({key,deviceId:s.deviceId,name:names[i],unit,access:"RO",kind:"Int32",
                           address:String(432481+i*2),note:i===2 ? "  "+models[n]+" 调宽状态说明  " : "  ",
                           lastReadAt:Date.now(),lastReadValue:value,poll:true,period:1000})
                line.kpis.push({id:key,deviceId:s.deviceId,source:"variable",name:models[n]+names[i],variableKey:key,unit})
                if (!i) s.valueKey=key
            }
        }
        line.kpis.splice(2,0,{id:"goal",source:"constant",deviceId:"d1",name:"班次目标",constant:"42"})
        line.kpis.push({id:"other",source:"variable",deviceId:"extra",variableKey:"other",name:"线主控"})
        const card = n => findChild(monitor,"fieldStation_s"+n)
        const value = (station,key) => findChild(station,"fieldKpi_"+key)
        try {
            monitor.devices=originalDevices.map((d,i)=>Object.assign({},d,{online:true,name:"设备 "+models[i]}))
            monitor.rows=rows
            monitor.lines=[line]
            monitor.visible=true
            const panel=findChild(monitor,"fieldPanel_L1")
            tryVerify(()=>card(1)?.height>174 && value(card(2),"d2-3")?.visible)
            compare(panel.monitorPlan.general.map(k=>k.id),["goal","other"])
            compare(value(monitor,"goal").text,"42")
            compare(value(card(1),"goal"),null)
            compare(value(card(1),"d2-0"),null)
            compare(value(card(2),"d1-0"),null)
            compare(value(card(2),"d2-0").text,"10")
            compare(value(card(2),"d2-2").text,"0")
            compare(card(1).metrics.length,4)
            compare(card(1).height,card(2).height)
            verify(!findChild(card(1),"fieldValue_s1").visible)
            for(const n of [1,2]){
                let bottom=0
                for(let i=0;i<4;++i){
                    const key="d"+n+"-"+i, v=value(card(n),key)
                    compare(findChild(card(n),"fieldMetricName_"+key).text,names[i])
                    const pos=v.mapToItem(card(n),0,0)
                    verify(pos.y>=bottom && pos.x+v.width<=card(n).width)
                    bottom=pos.y+v.height
                }
                verify(bottom<=card(n).height-54)
            }
            const status=findChild(card(2),"fieldInspect_d2-2")
            const tip=findChild(status,"fieldInspect_d2-2Tip")
            const widthRow=findChild(card(1),"fieldInspect_d1-0")
            compare(findChild(widthRow,"fieldInspect_d1-0Tip").text,"SC2当前宽度  432481  0  mm\n查看变量详情")
            waitForRendering(status)
            mouseMove(status,status.width/2,status.height/2)
            tryVerify(()=>status.hovered && tip.visible)
            compare(tip.contentItem.text,"AM600调宽状态  432485  0\n备注　AM600 调宽状态说明\n查看变量详情")
            monitor.toggleFreeze()
            monitor.rows=rows.map(r=>Object.assign({},r,{note:"新备注",lastReadValue:99,stale:r.key==="d2-0"}))
            compare(tip.contentItem.text,"AM600调宽状态  432485  0\n备注　AM600 调宽状态说明\n查看变量实时详情，监控页保持冻结")
            compare(value(card(2),"d2-0").text,"10")
            monitor.toggleFreeze()
            compare(tip.contentItem.text,"AM600调宽状态  432485  99\n备注　新备注\n查看变量详情")
            verify(tip.visible)
            const longNote="1=可触发调宽，2=调宽中，3=调宽完成，4=拒收。".repeat(3)
            monitor.rows=monitor.rows.map(r=>Object.assign({},r,{note:longNote}))
            tryVerify(()=>tip.contentItem.lineCount>3 && tip.width<=360 && !tip.contentItem.truncated)
            verify(tip.contentItem.text.includes(longNote))
            mouseMove(monitor,1,1)
            tryVerify(()=>!tip.visible)
            compare(value(card(2),"d2-0").text,"—")
            compare(value(card(1),"d1-0").text,"99")
            monitor.devices=originalDevices
            compare(value(card(1),"d1-0").text,"—")
            const fifth={id:"fifth",deviceId:"d2",source:"variable",name:"额外点",variableKey:"extra"}
            monitor.lines=[Object.assign({},line,{stations:line.stations.slice().reverse(),kpis:line.kpis.concat(fifth)})]
            tryVerify(()=>card(2)?.index===0)
            compare(card(2).metrics.length,4)
            compare(value(monitor,"fifth"),null)
            compare(value(card(2),"d2-1").text,"99")
            const flow=findChild(monitor,"fieldStationFlow_L1")
            flow.alarmsByStation = new Map([["s2",[{name:"测试报警",severity:"alarm"}]]])
            compare(findChild(card(2),"fieldReadout_s2").text,"测试报警")
            verify(value(card(2),"d2-1").visible)
        } finally {
            monitor.visible=false
            monitor.frozen=null
            monitor.rows=originalRows
            monitor.devices=originalDevices
            monitor.lines=originalLines
        }
    }

    function test_station_monitor_edit_limit_and_save() {
        const line=linePage.schema.clone(monitor.lines[0])
        const points=Array.from({length:5},(_,i)=>({key:"m"+i,deviceId:"d1",access:"RO",name:"点"+i,unit:"mm",kind:"Int32"}))
        const item=name=>findChild(linePage,name)
        line.stations[0].valueKey="m0"
        try {
            linePage.variableRows=points.concat(monitor.rows,[{key:"wo",name:"写",deviceId:"d1",access:"WO"}])
            linePage.lines=[line]
            linePage.selectedStationId="s1"
            linePage.visible=true
            tryVerify(()=>item("stationMonitorAdd")?.visible)
            compare(item("stationMonitorCount").text,"1 / 4")
            compare(item("stationMonitorAdd").options.map(o=>o.key),["m1","m2","m3","m4"])
            for(const key of ["m1","m2","m3"])item("stationMonitorAdd").picked(key)
            compare(item("stationMonitorCount").text,"4 / 4")
            verify(!item("stationMonitorAdd").visible)
            item("stationMonitorAdd").picked("m4")
            compare(linePage.active.kpis.length,3)
            compare(line.stations[0].valueKey,"m0")
            compare(line.kpis.length,0)
            linePage.selectedStationId=""
            item("addKpi").clicked()
            verify(!item("kpiPoint3").options.some(o=>o.key==="m4"))
            item("kpiPoint3").picked("m4")
            compare(linePage.active.kpis[3].variableKey,"")
            item("kpiPoint3").picked("r_ro")
            compare(linePage.active.kpis[3].deviceId,"d2")
            linePage.selectedStationId="s1"
            item("stationMonitorPoint0").picked("m4")
            compare(item("stationMonitorName0").text,"点4")
            compare(item("stationMonitorUnit0").text,"mm")
            item("stationMonitorName0").text="自定义宽度"
            item("stationMonitorName0").textEdited()
            item("stationMonitorRemove3").clicked()
            compare(linePage.active.stations[0].valueKey,"")
            item("stationMonitorAdd").picked("m0")
            linePage.save()
            verify(!linePage.hasDrafts)
            compare(linePage.lines[0].kpis[0].name,"自定义宽度")
            compare(linePage.monitorPlan.byDevice.get("d1").map(k=>k.variableKey),["m4","m2","m3","m0"])
            compare(linePage.monitorPlan.byDevice.get("d2").length,1)
            const copy=linePage.schema.clone(linePage.lines[0])
            copy.stations[0].valueKey="m4"
            linePage.mergeLines([copy])
            linePage.selectedStationId="s1"
            compare(item("stationMonitorCount").text,"4 / 4")
            item("stationMonitorRemove0").clicked()
            compare(linePage.active.stations[0].valueKey,"")
            compare(item("stationMonitorCount").text,"3 / 4")
            linePage.revert(false)
            compare(item("stationMonitorCount").text,"4 / 4")
            copy.kpis.push({id:"fifth",name:"超额",source:"variable",deviceId:"d1",variableKey:"m1"})
            let rejected=false
            try { linePage.mergeLines([copy]) } catch(e) { rejected=e.message.includes("最多 4 项") }
            verify(rejected)
            compare(linePage.monitorPlan.byDevice.get("d1").length,4)
        } finally {
            linePage.visible=false
            linePage.lines=Qt.binding(()=>monitor.lines)
            linePage.variableRows=Qt.binding(()=>monitor.rows)
        }
    }

    function test_freeze_mode_anti_mistake_banner() {
        monitor.visible = true
        wait(40)
        const banner = findChild(monitor, "fieldFrozenBanner")
        verify(banner !== null)
        compare(banner.visible, false)
        monitor.toggleFreeze()
        compare(banner.visible, true)
        const unfreezeBtn = findChild(monitor, "fieldUnfreezeNow")
        verify(unfreezeBtn !== null)
        unfreezeBtn.clicked()
        compare(banner.visible, false)
        monitor.visible = false
    }

    function test_precision_guide_jump() {
        const line = linePage.schema.clone(monitor.lines[0])
        const catalog = monitor.workflow.catalog
        compare(Observations.controlGuide(catalog, line).stationId, "s2")
        line.stations[1].bindings.start = ""
        compare(Observations.controlGuide(catalog, line), null)
        compare(linePage.stationIssues(line), 0)
        line.stations[0].bindings.start = "removed"
        compare(linePage.stationIssues(line), 1)
        const guide = Observations.controlGuide(catalog, line)
        verify(guide !== null)
        compare(guide.page, "lines")
        compare(guide.lineId, "L1")
        compare(guide.stationId, "s1")
        compare(guide.role, "start")

        linePage.visible = true
        linePage.focusMissingPoint(guide.lineId, guide.stationId, guide.role)
        compare(linePage.selectedStationId, "s1")
        linePage.visible = false
    }

    function test_line_sections_and_kpi_groups() {
        const line = linePage.schema.clone(monitor.lines[0])
        line.stations[1].bindings = {state:"r_ro", start:"", stop:"", reset:""}
        line.kpis = ["宽度", "宽度目标与当前读数", "状态", "模式"].map((name, i) =>
            Object.assign(linePage.schema.metric(name), i < 2
                ? {deviceId:"d1", variableKey:"r_width"} : {deviceId:"d2", variableKey:"r_ro"}))
        const item = name => findChild(linePage, name)
        const pos = name => item(name).mapToItem(item("lineInspectorPanels"), 0, 0)
        const below = (a,b) => pos(a).y > pos(b).y + item(b).height
        const beside = (a,b) => pos(a).x > pos(b).x + item(b).width
        try {
            linePage.variableRows = monitor.rows.concat([
                {key:"r_width", deviceId:"d1", name:"当前宽度", address:"432483", kind:"Int32", access:"RO"}
            ])
            linePage.lines = [line]
            linePage.width = 1480
            linePage.height = root.height
            linePage.visible = true
            tryVerify(() => item("kpiRow0")?.wide && beside("lineKpisSection", "lineBasicsSection"))
            verify(below("stateMappingSection", "lineBasicsSection"))
            verify(below("lineParametersSection", "stateMappingSection"))
            verify(below("lineAlarmPane", "lineParametersSection"))
            compare(item("kpiOwner0").text, monitor.devices[0].name)
            compare(item("kpiOwner2").text, monitor.devices[1].name)
            verify(!item("kpiGroup1").visible && !item("kpiGroup3").visible)
            for (const field of ["kpiSource", "kpiPoint", "kpiUnit", "kpiUp"])
                compare(pos(field+"0").x, pos(field+"1").x)
            const point = item("kpiPoint0")
            verify(point.displayText.includes(monitor.devices[0].name))
            verify(!point.contentItem.text.includes(monitor.devices[0].name))
            verify(point.contentItem.text.includes("432483"))

            // Drag across a heading, then move back. Grouping must follow the saved row order.
            const grip = item("kpiGrip1")
            const target = item("kpiRow2").mapToItem(grip, 12, item("kpiRow2").height - 3)
            mousePress(grip, 10, 10)
            mouseMove(grip, target.x, target.y)
            mouseRelease(grip, target.x, target.y)
            compare(linePage.active.kpis[2].name, line.kpis[1].name)
            verify(item("kpiGroup1").visible && item("kpiGroup3").visible)
            item("kpiUp2").clicked()
            compare(linePage.active.kpis.map(k=>k.id), line.kpis.map(k=>k.id))
            verify(!item("kpiGroup1").visible && !item("kpiGroup3").visible)
            item("addKpi").clicked()
            compare(item("kpiOwner4").text, "待绑定变量")
            item("kpiSource4").picked("constant")
            compare(item("kpiOwner4").text, "常量")
            item("kpiDelete4").clicked()

            linePage.width = 680
            tryVerify(() => !item("kpiRow0").wide && below("lineKpisSection", "lineParametersSection")
                      && below("lineAlarmPane", "lineKpisSection"))
            verify(below("kpiPoint0", "kpiName0"))
            linePage.selectedStationId = "s2"
            linePage.width = 1480
            tryVerify(() => item("lineAlarmPane").visible && beside("lineAlarmPane", "lineBasicsSection"))
            verify(!item("lineKpisSection").visible && item("stationPointstate").visible)
        } finally {
            linePage.visible = false
            linePage.width = 1100
            linePage.height = 680
            linePage.lines = Qt.binding(()=>monitor.lines)
            linePage.variableRows = Qt.binding(()=>monitor.rows)
        }
    }

    function test_line_mapping_follows_status_sources() {
        const line = linePage.schema.clone(monitor.lines[0])
        line.stations[1].bindings.start = ""
        line.mapping = ["10","20","30"]
        try {
            linePage.lines = [line]
            linePage.selectedStationId = ""
            linePage.visible = true
            const mapping = findChild(linePage, "stateMappingHeader")
            const runValue = findChild(linePage, "stateMappingValue0")
            const source = findChild(linePage, "lineStatePoint")
            const owner = findChild(linePage, "lineDevicePick")
            const summary = findChild(linePage, "lineAggregateHint")
            verify(!mapping.visible && !source.visible)
            verify(summary.visible && summary.text.includes("不采集"))
            verify(findChild(linePage, "lineParamAdd").visible)
            verify(findChild(linePage, "addKpi").visible)
            linePage.alter(l=>l.stations[1].bindings.state="r_ro")
            verify(summary.text.includes("1 个工站"))
            verify(mapping.visible && !runValue.readOnly)
            compare(runValue.text, "10")
            linePage.alter(l=>l.stations[1].useLineMapping=false)
            verify(!mapping.visible)
            owner.picked("d2")
            verify(source.visible && !summary.visible)
            verify(source.displayText.includes("1 个工站"))
            source.picked("r_ro")
            verify(mapping.visible)
            compare(runValue.text, "10")
            linePage.alter(l=>l.mapping[0]="11")
            source.picked("")
            verify(!mapping.visible)
            linePage.save()
            compare(linePage.lines[0].mapping[0], "11")
            linePage.selectedStationId = "s2"
            verify(mapping.visible && !runValue.readOnly)
            compare(runValue.text, "1")
            linePage.alterOwner(s=>s.useLineMapping=true)
            verify(runValue.readOnly)
            compare(runValue.text, "11")
            linePage.selectedStationId = ""
            owner.picked("")
            verify(summary.visible && mapping.visible)
            linePage.alter(l=>l.stations[1].bindings.state="")
            verify(!mapping.visible && !source.visible)
        } finally {
            linePage.visible = false
            linePage.lines = Qt.binding(()=>monitor.lines)
        }
    }

    function test_optional_station_bindings() {
        const line = linePage.schema.clone(monitor.lines[0])
        line.stations[1].bindings.start = ""
        line.stations[1].commands.start.pulseMs = 750
        try {
            linePage.variableRows = monitor.rows.concat([{key:"r_start",deviceId:"d2",name:"启动",address:"40002",kind:"UInt16",access:"WO"}])
            linePage.lines = [line]
            linePage.selectedStationId = "s2"
            linePage.visible = true
            tryVerify(()=>findChild(linePage, "stationPointstart")?.visible)
            compare(findChild(linePage, "lineSelect0").issues, 0)
            for (const role of ["state","start","stop","reset"]) {
                const picker = findChild(linePage, "stationPoint"+role)
                compare(picker.currentIndex, 0)
                verify(picker.displayText.includes("不绑定"))
            }
            const start = findChild(linePage, "stationPointstart")
            const value = findChild(linePage, "lineCommandValuestart")
            verify(!value.visible)
            start.activated(start.entries.findIndex(v=>v.key==="r_start"))
            compare(linePage.station.bindings.start, "r_start")
            verify(value.visible)
            linePage.save()
            compare(linePage.lines[0].stations[1].bindings.start, "r_start")
            start.activated(0)
            verify(!value.visible)
            linePage.save()
            verify(!linePage.hasDrafts)
            const reopened = linePage.schema.normalize(JSON.parse(JSON.stringify(linePage.lines[0])),0)
            compare(linePage.stationIssues(reopened), 0)
            compare(reopened.stations[1].bindings.start, "")
            compare(reopened.stations[1].deviceId, "d2")
            compare(reopened.stations[1].commands.start.pulseMs, 750)
            compare(linePage.schema.bindingStates(reopened.stations[1]), ["optional","optional","optional","optional"])
        } finally {
            linePage.visible = false
            linePage.lines = Qt.binding(()=>monitor.lines)
            linePage.variableRows = Qt.binding(()=>monitor.rows)
        }
    }

    function test_toast_anti_flood_dedup() {
        toast.show("PLC 断线", "ERR", "通讯")
        compare(toast.open, true)
        compare(toast.repeatCount, 1)
        toast.show("PLC 断线", "ERR", "通讯")
        toast.show("PLC 断线", "ERR", "通讯")
        compare(toast.repeatCount, 3)
        toast.show("已重新连接", "INF", "通讯")
        compare(toast.repeatCount, 1)
        toast.dismiss()
        compare(toast.open, false)
    }

    function test_4000_point_live_table_responsiveness() {
        const devs = [], cfg = []
        for (let d = 0; d < 20; d++) {
            devs.push({ id: "d" + d, name: "PLC-" + d, online: true, protocol: "modbus-tcp", endpoint: "10.0.0." + d + ":502" })
            for (let i = 0; i < 200; i++) {
                cfg.push({ key: "d" + d + "-" + i, deviceId: "d" + d, name: "点位 " + i, address: String(40001 + i), kind: "Int16", access: "RW", poll: true, period: 200 })
            }
        }
        root.perfDevices = devs
        perfStore.load(cfg)
        perfTable.visible = true
        wait(40)
        compare(perfTable.visibleCount, 4000)

        const t0 = Date.now()
        for (let i = 0; i < 2000; i++) {
            const d = i % 20
            const p = Math.floor(i / 20)
            perfStore.update("d" + d + "-" + p, { value: String(100 + i), age: "0.0s", observedAt: t0, error: false, stale: false })
        }
        perfStore.tableModel.flushNow()
        const elapsed = Date.now() - t0
        console.log("QML 2000-reading burst into 4000-row VarTable: " + elapsed + " ms")
        verify(elapsed < 400)
        compare(perfStore.lookup("d0-0").value, "100")
        compare(perfStore.tableModel.readingOf("d0-0").value, "100")
        const start=Date.now()
        perfStore.refreshAges(t0+61000,devs)
        perfStore.tableModel.flushNow()
        console.log("4000-row live age refresh: " + (Date.now()-start) + " ms")
        compare(perfStore.lookup("d19-99").age,"1m")
        compare(perfStore.tableModel.readingOf("d19-99").age,"1m")
        verify(perfStore.lookup("d19-99").stale)
        verify(perfStore.tableModel.readingOf("d19-99").stale)
        perfTable.visible = false
    }

    function test_line_revert_is_scoped_and_global_discard_is_explicit() {
        const original=linePage.lines
        const find=name=>findChild(linePage,name)
        try {
            linePage.lines=[linePage.schema.line("甲线","A"),linePage.schema.line("乙线","B")]
            linePage.visible=true
            linePage.changeLine(0);linePage.alter(l=>l.name="甲线草稿")
            linePage.changeLine(1);linePage.alter(l=>l.name="乙线草稿")
            compare(linePage.draftCount,2)
            verify(find("lineRevertAll").visible)
            find("lineRevert").clicked()
            compare(linePage.draftCount,1)
            compare(linePage.active.name,"乙线")
            verify(!find("lineRevert").enabled)
            verify(find("lineRevertAll").visible)
            linePage.changeLine(0)
            compare(linePage.active.name,"甲线草稿")
            linePage.changeLine(1)
            find("lineRevertAll").clicked()
            compare(linePage.popupMode,"revertAll")
            compare(linePage.draftCount,1)
            linePage.accept()
            compare(linePage.draftCount,0)
            compare(linePage.lines[0].name,"甲线")
        } finally {linePage.visible=false;linePage.lines=original;linePage.changeLine(0)}
    }

    function test_cpp_log_manual_scroll() {
        logPage.visible=true
        logPage.clearLogs()
        logPage.followEnd=true
        const list=findChild(logPage,"logStream")
        try {
            for(let i=0;i<50;++i)logPage.record("第 "+i+" 条","INF","通讯")
            tryVerify(()=>list.contentHeight>list.height && list.atYEnd)
            waitForRendering(list)
            mouseWheel(list,list.width/2,list.height/2,0,120)
            tryVerify(()=>!logPage.followEnd && !list.atYEnd && !list.moving)
            const y=list.contentY
            logPage.record("新增消息","INF","通讯")
            wait(50)
            compare(list.contentY,y)
            findChild(logPage,"logFollow").clicked()
            tryVerify(()=>list.atYEnd)
        } finally {
            logPage.visible=false
            logPage.followEnd=true
            logPage.clearLogs()
        }
    }

    function test_cpp_log_page() {
        logPage.clearLogs()
        logPage.record("连接成功", "INF", "通讯")
        logPage.record("读取超时", "ERR", "轮询")
        compare(logPage.issueCount, 1)
        logPage.toggleFreeze()
        compare(logPage.frozen, true)
        logPage.record("冻结期间消息", "WRN", "MES 控制")
        compare(logPage.issueCount, 2)
        const list=findChild(logPage,"logStream")
        logPage.searchText="超时"
        tryCompare(list,"count",1)
        logPage.level="WRN"
        tryCompare(list,"count",0)
        findChild(logPage,"logResetFilters").clicked()
        tryCompare(list,"count",2)
        compare(logPage.searchText,"")
        compare(logPage.level,"ALL")
        verify(logPage.frozen)
        logPage.toggleFreeze()
        compare(logPage.frozen, false)
        tryCompare(list,"count",3)
    }

    function test_generic_string_menu_and_legacy_stringfp() {
        verify(varEditor.kinds.includes("String"))
        verify(!varEditor.kinds.includes("StringFp"))
        varEditor.original = {kind:"StringFp"}
        const kind = findChild(varEditor, "variableType")
        compare(kind.model.filter(s=>s==="StringFp").length,1)
        varEditor.original = {}
        verify(!kind.model.includes("StringFp"))
    }

    function test_f1_manual_context_and_search() {
        compare(manualDialog.allChapters.length, 10)
        // Context-aware chapter selection matches the active page.
        manualDialog.openForSection("mes")
        compare(manualDialog.activeChapter.id, "mes")
        manualDialog.openForSection("settings")
        compare(manualDialog.activeChapter.id, "mobile")
        manualDialog.openForSection("lines")
        compare(manualDialog.activeChapter.id, "lines")

        // Full-text search narrows chapters accurately.
        manualDialog.query = "frpc"
        verify(manualDialog.filteredChapters.length >= 1)
        verify(manualDialog.filteredChapters.some(c => c.id === "mobile"))
        manualDialog.query = "New-NetFirewallRule"
        compare(manualDialog.filteredChapters.length, 1)
        compare(manualDialog.activeChapter.id, "mobile")
        manualDialog.query = "绝对不存在的关键词xyz"
        compare(manualDialog.filteredChapters.length, 0)
        compare(manualDialog.activeChapter, null)
        manualDialog.query = ""
        compare(manualDialog.filteredChapters.length, 10)
        manualDialog.close()
    }
    }
}
