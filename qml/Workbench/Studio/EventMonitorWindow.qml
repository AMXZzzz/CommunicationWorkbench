pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ApplicationWindow {
    id:win
    objectName:"eventMonitor"
    required property var studio
    readonly property var history:studio.engine.history
    transientParent:null
    title:"事件监控  ·  通讯调试工具"
    width:Math.min(1130,Screen.desktopAvailableWidth-44)
    height:Math.min(746,Screen.desktopAvailableHeight-70)
    minimumWidth:790;minimumHeight:535
    color:"#101721"
    font.family:"Microsoft YaHei UI"
    font.pixelSize:13
    palette.window:"#1d2938";palette.windowText:"#e4ebf5";palette.text:"#e4ebf5"
    palette.base:"#111722";palette.button:"#243247";palette.buttonText:"#e4ebf5"
    palette.highlight:"#265e91";palette.highlightedText:"white"

    property string topic:""
    property string project:""
    property bool paused:false
    property bool following:true
    property bool raw:false
    property double selected:0
    property double revision:-1
    property var stats:({})
    property var chosen:({})
    property var topics:[]
    property var projects:[]
    readonly property real tableWidth:table.width-32
    readonly property color muted:"#99aec6"
    readonly property color accent:"#65c4ff"
    function tint(kind) {
        return ({returned:"#65dab9",issue:"#ff918c",pending:"#ffcb77",none:"#bac5d8"})[kind]||muted
    }
    function options(defaults,recent,current){
        const set=new Set(defaults)
        for(const name of recent)set.add(name)
        if(current)set.add(current)
        return Array.from(set)
    }
    function openTopic(name){
        topic=name
        project=""
        search.clear()
        statusBox.currentIndex=0
        raw=false
        following=true
        refresh()
        if(!visible || visibility===Window.Minimized)showNormal()
        raise()
        requestActivate()
    }
    function freeze(value){
        history.pause(value)
        paused=value
        refresh()
    }
    function choose(seq){
        following=false
        selected=seq
        chosen=history.detail(seq)
    }
    function refresh(){
        revision=history.revision()
        const kind=["","pending","returned","issue","none"][statusBox.currentIndex]||""
        const data=history.snapshot(topic,project,kind,search.text.trim())
        const nextTopics=options(studio.topics.map(t=>t.name),data.topics,topic)
        const nextProjects=options(studio.projects.map(p=>p.id),data.projects,project)
        if(JSON.stringify(topics)!==JSON.stringify(nextTopics))topics=nextTopics
        if(JSON.stringify(projects)!==JSON.stringify(nextProjects))projects=nextProjects
        topicBox.currentIndex=topics.indexOf(topic)+1
        projectBox.currentIndex=projects.indexOf(project)+1
        // Keep existing delegates and the inspected row stable as new publications arrive.
        const rows=data.rows
        let match=false
        for(let i=0;i<rows.length;++i){
            const r=rows[i]
            if(r.seq===selected)match=true
            while(i<records.count && records.get(i).seq>r.seq)records.remove(i)
            const route=r.publisher+"  →  "+(r.receivers.join("、")||(r.kind==="none"?"无订阅":"…"))
            const entry={seq:r.seq,stamp:r.stamp,topicName:r.topic,route,preview:r.preview,stateText:r.state,kind:r.kind}
            if(i>=records.count || records.get(i).seq!==r.seq)records.insert(i,entry)
            else if(records.get(i).stateText!==r.state || records.get(i).route!==route)records.set(i,entry)
        }
        if(records.count>rows.length)records.remove(rows.length,records.count-rows.length)
        if(following){
            selected=rows[0]?.seq||0
            table.positionViewAtBeginning()
        }
        chosen=selected && (following || match)?history.detail(selected):{}
        stats=data
    }
    function filter(){
        following=true
        refresh()
    }
    function reset(){
        topic=""
        project=""
        statusBox.currentIndex=0
        search.clear()
        filter()
    }
    function deliveryText(list){
        if(!list?.length)return chosen.seq?"所有运行工程均已确认无订阅。":""
        return list.map(d=>{
            const who=d.project+(d.method?"."+d.method:"")+(d.slot?"  #"+d.slot:"")
            const ms=["returned","failed"].includes(d.code)?"   "+d.ms.toFixed(2)+" ms":""
            return who+"\n"+d.state+ms+(d.detail?"  ·  "+d.detail:"")
        }).join("\n\n")
    }
    onVisibleChanged:studio.disk.monitorTopics(visible)
    Connections {
        target:win.studio
        function onTopicsChanged(){if(win.visible && !win.paused)win.refresh()}
    }
    onClosing:if(paused)freeze(false)
    ListModel {id:records}
    Timer {
        interval:200;repeat:true;running:win.visible && !win.paused
        onTriggered:if(win.history.revision()!==win.revision)win.refresh()
    }
    Timer {id:debounce;interval:150;onTriggered:win.filter()}
    Timer {id:copied;interval:1300}
    component Muted:Ink {color:win.muted;font.pixelSize:12}
    component Picker:ComboBox {
        implicitHeight:32
        font.pixelSize:12
        background:Rectangle {color:"#192534";radius:5;border.color:parent.activeFocus?win.accent:"#34465b"}
    }
    component DataText:TextArea {
        readOnly:true;selectByMouse:true
        textFormat:TextEdit.PlainText
        wrapMode:TextEdit.Wrap
        font.family:"Consolas";font.pixelSize:14
        color:"#e0ecfb";padding:12
        background:Rectangle {color:"#101a27";radius:4}
        onTextChanged:cursorPosition=0
    }
    component Cell:Ink {font.pixelSize:12;Layout.minimumWidth:0}
    ColumnLayout {
        anchors.fill:parent;anchors.margins:16;spacing:10
        RowLayout {
            spacing:10
            Ink {text:"事件监控";font.pixelSize:21;font.bold:true}
            Rectangle {width:7;height:7;radius:4;color:win.paused?"#ffcb77":"#63dbb5"}
            Ink {text:win.paused?"已暂停显示":"实时";font.pixelSize:12;color:win.paused?"#ffcb77":"#63dbb5"}
            Item {Layout.fillWidth:true}
            Tool {objectName:"followEvents";selected:win.following;text:"跟随最新";onClicked:win.filter()}
            Tool {objectName:"pauseEvents";primary:true;text:win.paused?"继续显示":"暂停显示"
                hint:"只暂停显示，事件仍会正常处理和记录";onClicked:win.freeze(!win.paused)}
            Tool {objectName:"clearEvents";text:"清空记录";hint:"清空当前会话的全部监控记录，工程继续运行"
                onClicked:{win.history.clear();win.filter()}}
        }
        RowLayout {
            spacing:8
            Picker {
                id:topicBox;objectName:"topicFilter";Layout.preferredWidth:Math.min(200,win.width*0.19)
                model:["全部事件"].concat(win.topics)
                readonly property var definition:win.studio.topics.find(t=>t.name===win.topic)
                ToolTip.visible:hovered
                ToolTip.text:definition ? definition.name+" · "+definition.type+(definition.note?"\n"+definition.note:"") : "事件在 Shared/Topics.cs 中维护"
                onActivated:i=>{win.topic=win.topics[i-1]||"";win.filter()}
            }
            Picker {
                id:projectBox;objectName:"projectFilter";Layout.preferredWidth:Math.min(190,win.width*0.185)
                model:["全部工程"].concat(win.projects)
                onActivated:i=>{win.project=win.projects[i-1]||"";win.filter()}
            }
            Picker {
                id:statusBox;objectName:"statusFilter";Layout.preferredWidth:130
                model:["全部状态","处理中","回调返回","异常或中断","无订阅"]
                onActivated:win.filter()
            }
            TextField {
                id:search;objectName:"eventSearch";Layout.fillWidth:true;Layout.minimumWidth:110
                implicitHeight:32;leftPadding:10;selectByMouse:true
                placeholderText:"搜索数据、方法、错误…";placeholderTextColor:"#99aec6"
                background:Rectangle {color:"#101923";radius:5;border.color:search.activeFocus?win.accent:"#34465b"}
                onTextEdited:debounce.restart()
                onAccepted:win.filter()
            }
            Tool {text:"重置";onClicked:win.reset()}
        }
        RowLayout {
            spacing:15
            Muted {text:"累计 "+(win.stats.total||0)}
            Muted {text:"保留 "+(win.stats.retained||0)+" / 500"}
            Muted {text:"已移出 "+(win.stats.evicted||0);visible:!!win.stats.evicted}
            Muted {text:"处理中 "+(win.stats.pending||0);color:win.tint("pending")}
            Muted {text:"异常或中断 "+(win.stats.issues||0);color:win.tint("issue")}
            Muted {text:"无订阅 "+(win.stats.unhandled||0)}
            Item {Layout.fillWidth:true}
            Muted {text:"匹配 "+records.count+" 条";color:win.accent}
        }
        Rectangle {
            Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:128
            color:"#151f2d";radius:7
            Rectangle {
                id:header;width:parent.width;height:34;radius:6;color:"#233145"
                RowLayout {
                    anchors.fill:parent;anchors.leftMargin:14;anchors.rightMargin:18;spacing:10
                    Muted {text:"发布时间";Layout.preferredWidth:102}
                    Muted {text:"事件";Layout.preferredWidth:win.tableWidth*0.16}
                    Muted {text:"发布方  →  订阅方";Layout.preferredWidth:win.tableWidth*0.31}
                    Muted {text:"数据预览";Layout.fillWidth:true}
                    Muted {text:"状态";Layout.preferredWidth:78}
                }
            }
            ListView {
                id:table;objectName:"eventRows"
                anchors.fill:parent;anchors.topMargin:header.height;clip:true
                model:records
                ScrollBar.vertical:ScrollBar {}
                delegate:Rectangle {
                    id:row
                    required property int index
                    required property double seq
                    required property string stamp
                    required property string topicName
                    required property string route
                    required property string preview
                    required property string stateText
                    required property string kind
                    width:table.width;height:36
                    color:win.selected===seq?"#203e5c":mouse.containsMouse?"#25354a":index%2?"#192535":"transparent"
                    Rectangle {width:3;height:parent.height;color:win.accent;visible:win.selected===row.seq}
                    RowLayout {
                        anchors.fill:parent;anchors.leftMargin:14;anchors.rightMargin:18;spacing:10
                        Cell {text:row.stamp;mono:true;color:"#9fb6cf";Layout.preferredWidth:102}
                        Cell {text:row.topicName;Layout.preferredWidth:win.tableWidth*0.16}
                        Cell {text:row.route;Layout.preferredWidth:win.tableWidth*0.31;color:"#bbd3ed"}
                        Cell {text:row.preview;mono:true;Layout.fillWidth:true;font.pixelSize:13}
                        Cell {text:row.stateText;Layout.preferredWidth:78;color:win.tint(row.kind)}
                    }
                    MouseArea {
                        id:mouse;anchors.fill:parent;hoverEnabled:true
                        onClicked:win.choose(row.seq)
                    }
                }
                onMovementStarted:win.following=false
            }
            Ink {
                visible:!records.count
                anchors.centerIn:table;color:win.muted
                text:win.stats.retained?"没有匹配记录，试试重置筛选":win.paused?"显示已暂停，继续后查看新事件":"等待事件发布。扫码示例请先启动 Traceability，再启动 Collector。"
            }
        }
        Rectangle {
            Layout.fillWidth:true;Layout.preferredHeight:Math.min(284,Math.max(170,win.height*0.34))
            radius:7;color:"#192535"
            ColumnLayout {
                anchors.fill:parent;anchors.margins:12;spacing:7
                visible:!!win.chosen.seq
                RowLayout {
                    spacing:10
                    Ink {text:"#"+win.chosen.seq;mono:true;color:win.accent}
                    Ink {text:(win.chosen.topic||"")+"  ·  "+(win.chosen.publisher||"");font.bold:true;Layout.fillWidth:true;Layout.minimumWidth:60}
                    Muted {text:(win.chosen.type||"")+"  ·  "+(win.chosen.bytes||0)+" B";Layout.maximumWidth:185}
                    Ink {visible:!!win.chosen.truncated;text:"仅显示前 128 K 字符";color:win.tint("pending");font.pixelSize:12}
                    Tool {objectName:"eventValue";text:win.chosen.type==="byte[]"?"十六进制":"数据";selected:!win.raw && !win.chosen.truncated
                        enabled:!win.chosen.truncated;onClicked:win.raw=false}
                    Tool {objectName:"eventJson";text:"原始 JSON";selected:win.raw||!!win.chosen.truncated;onClicked:win.raw=true}
                    Tool {objectName:"copyEvent";text:copied.running?"已复制":"复制";enabled:payload.length>0
                        onClicked:{payload.selectAll();payload.copy();payload.deselect();copied.restart()}}
                }
                RowLayout {
                    Layout.fillHeight:true;spacing:10
                    ScrollView {
                        Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumWidth:100
                        contentWidth:availableWidth;clip:true
                        DataText {
                            id:payload;objectName:"eventPayload";font.pixelSize:16
                            text:((win.raw || win.chosen.truncated)?win.chosen.raw:win.chosen.value)??""
                        }
                    }
                    ScrollView {
                        Layout.preferredWidth:win.width*0.42;Layout.fillHeight:true;Layout.minimumWidth:170
                        contentWidth:availableWidth;clip:true
                        DataText {objectName:"eventCallbacks";text:win.deliveryText(win.chosen.deliveries);color:"#c2daf4"}
                    }
                }
                Muted {text:"回调返回表示方法正常结束。PLC 写入与回读结果请查看工程输出。";Layout.fillWidth:true}
            }
            Ink {anchors.centerIn:parent;color:win.muted;visible:!win.chosen.seq
                text:win.selected?"所选记录已移出当前列表，点击「跟随最新」继续查看":"选择一条记录查看数据和订阅回执"}
        }
    }
}
