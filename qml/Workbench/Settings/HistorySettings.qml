pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Workbench.Primitives

ScrollView {
    id: root
    objectName:"archivePolicy"
    required property var theme
    required property var store
    readonly property var usage: store?.usage||({})
    property string message:""
    property bool failed:false
    signal saved(string message)
    function reload(){
        const p=store?.policy
        if(!p)return
        capacity.text=String(p.capacityMiB)
        interval.text=String(p.intervalMs)
        change.checked=p.onChange
        heartbeat.text=String(p.heartbeatMs)
        message=""
        store.inspect()
    }
    onVisibleChanged:if(visible)reload()
    Component.onCompleted:if(visible)reload()
    Timer {running:root.visible && !!root.store;interval:10000;repeat:true;onTriggered:root.store.inspect()}
    component Caption: BenchText {theme:root.theme;secondary:true;Layout.preferredWidth:140}
    component Info: BenchText {theme:root.theme;Layout.fillWidth:true;wrapMode:Text.Wrap}
    component Input: VarInput {theme:root.theme;Layout.fillWidth:true;Layout.maximumWidth:240}
    ColumnLayout {
        width:root.availableWidth
        spacing:12
        ColumnLayout {
            Layout.fillWidth:true;Layout.margins:16;spacing:12
            Info {font.bold:true;text:root.store?"已用 "+((root.usage.bytes||0)/1048576).toFixed(1)+" MiB  /  "+(root.store?.policy?.capacityMiB||512)+" MiB":"历史记录不可用"}
            Info {text:root.usage.error||(root.usage.oldest?
                "库内记录范围  "+Qt.formatDateTime(new Date(root.usage.oldest),"MM-dd HH:mm:ss")+"  至  "+Qt.formatDateTime(new Date(root.usage.latest),"MM-dd HH:mm:ss"):"暂无历史记录")}
            Info {visible:!!root.store?.problem;color:root.theme.red;text:(root.store?.problem||"")+(root.store?.pendingRetry?" · 待补写 "+root.store.pendingRetry+" 条":"")}
            Info {visible:!!root.store?.dropped;color:root.theme.red;text:"本次运行历史队列溢出，未保存 "+(root.store?.dropped||0)+" 条"}
            Rectangle {Layout.fillWidth:true;implicitHeight:1;color:root.theme.line}
            GridLayout {
                columns:2;rowSpacing:10;Layout.fillWidth:true
                Caption{text:"容量上限 (MiB)"}
                Input{id:capacity;objectName:"archiveCapacity";Accessible.name:"历史容量上限";validator:IntValidator{bottom:64;top:32768}}
                Caption{text:"采样间隔 (ms)"}
                Input{id:interval;Accessible.name:"历史采样间隔";validator:IntValidator{bottom:0;top:60000}}
                Caption{text:"数值未变时"}
                WorkbenchCheckBox{id:change;theme:root.theme;text:"跳过重复读数"}
                Caption{text:"最长间隔 (ms)";visible:change.checked}
                Input{id:heartbeat;visible:change.checked;Accessible.name:"历史最长间隔";validator:IntValidator{bottom:1000;top:3600000}}
            }
            Info {secondary:true;text:"间隔为 0 时跟随变量采样。调大间隔仍保留区间峰谷、异常、报警和写入记录，PLC 轮询周期保持不变。"}
            Info {secondary:true;text:"历史最多保存 24 小时。达到容量上限后会分批清理最早的记录，降低上限可能缩短可查时间。"}
            RowLayout {
                ShellButton {objectName:"archiveSave";theme:root.theme;text:"保存设置";enabled:!!root.store;onClicked:{
                    const p={capacityMiB:Number(capacity.text),intervalMs:Number(interval.text),
                             onChange:change.checked,heartbeatMs:Number(heartbeat.text)}
                    if(!p.onChange)p.heartbeatMs=Math.max(p.intervalMs,p.heartbeatMs||60000)
                    const error=!interval.text.trim()?"请填写采样间隔":root.store.configure(p)
                    root.failed=!!error
                    root.message=error||"历史采样设置已保存"
                    if(!error){
                        root.saved("容量 "+p.capacityMiB+" MiB · 采样 "+p.intervalMs+" ms · "+(p.onChange?"按变化记录，最长 "+p.heartbeatMs+" ms":"保留重复读数"))
                        root.store.inspect()
                    }
                }}
                ShellButton {theme:root.theme;text:"重新载入";onClicked:root.reload()}
            }
            Info {visible:!!root.message;text:root.message;color:root.failed?root.theme.red:root.theme.ink}
        }
    }
}
