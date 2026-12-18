pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Workbench.Editor
import "Bindings.js" as Code

Item {
    id: nav
    required property var studio
    readonly property var book:studio.book
    property var history:[]
    property var origin:null
    property int revision:0
    property int ticket:-1
    property string action:""
    property var hits:[]
    property var previewTarget:null
    property string title:""
    readonly property alias menu:options
    readonly property alias dialog:panel
    readonly property alias viewer:source
    readonly property alias renameField:replacement
    readonly property alias message:feedback.text
    readonly property bool busy:ticket>=0
    Connections {
        target:nav.book
        function onChanged(){++nav.revision}
    }
    Connections {
        target:nav.studio.engine
        function onNavigationReady(serial,result,error) {
            if(serial!==nav.ticket || !nav.busy)return
            nav.ticket=-1
            if(!nav.studio.visible || !nav.studio.editing)return
            if(!nav.valid())return nav.notice("代码已切换或修改，请重新定位。")
            if(error)return nav.notice(error)
            nav.receive(result)
        }
    }
    function valid() {
        return origin && origin.key===book.active && origin.revision===revision
    }
    function notice(text) {
        feedback.text=text
        tip.open()
        timeout.restart()
    }
    function context(editor,x,y) {
        studio.codePane.dismiss()
        editor.forceActiveFocus()
        editor.cursorPosition=editor.positionAt(x,y)
        options.popup(editor,x,y)
    }
    function run(kind) {
        const pane=studio.codePane
        if(!pane || !studio.editing || busy)return
        pane.dismiss()
        tip.close()
        origin={key:book.active,start:pane.editor.cursorPosition,length:0,revision:revision}
        if(kind==="rename") {
            const s=pane.editor.text, pos=origin.start
            const word=s.slice(0,pos).match(/[a-zA-Z0-9_\u0080-\uffff]*$/)[0]+s.slice(pos).match(/^[a-zA-Z0-9_\u0080-\uffff]*/)[0]
            action=kind
            title="重命名符号 · "+word
            replacement.text=word
            panel.open()
            replacement.forceActiveFocus()
            replacement.selectAll()
        } else request(kind)
    }
    function request(kind,name="") {
        if(!valid() || !studio.editing || studio.loadFailed)return notice("工程已变更，请重新定位。")
        action=kind
        ticket=studio.engine.navigate(book.file,origin.start,kind,name)
        origin.catalog=studio.engine.generated
        if(ticket<0)notice("代码服务不可用，请检查 C# 扩展组件。")
    }
    function applyRename() {
        if(!replacement.text.trim())return
        panel.close()
        request("rename",replacement.text.trim())
    }
    function jump(hit,remember=true) {
        if(!book.find(hit.key))return notice("目标文件已移除。")
        if(remember)history=history.concat([{key:origin.key,start:origin.start,length:0}]).slice(-64)
        book.open(hit.key)
        if(studio.showExplorer)studio.revealItem(hit.key)
        Qt.callLater(function(){
            const pane=studio.paneFor(hit.key)
            if(!pane || book.active!==hit.key)return
            const editor=pane.editor
            pane.dismiss()
            editor.forceActiveFocus()
            editor.select(Math.min(hit.start,editor.length),Math.min(hit.start+hit.length,editor.length))
            pane.reveal()
        })
    }
    function back() {
        if(panel.visible){panel.close();return}
        while(history.length) {
            const hit=history[history.length-1]
            history=history.slice(0,-1)
            if(book.find(hit.key))return jump(hit,false)
        }
        notice("没有更早的代码位置。")
    }
    function binding(result) {
        // Resolve generated aliases against the same catalog Roslyn compiled, never a display-name search.
        if(origin.catalog!==Code.generate(Code.snapshot(studio),studio.projects))
            return notice("设备配置已变化，请重新定位。")
        const device=result.owner==="Devices"
        const index=device ? studio.devices.findIndex(d=>d.name===result.name) : Number(result.owner.slice(5))
        const route=studio.devices[index]?.row
        const point=device ? null : studio.pointsFor(index).find(p=>p.name===result.name)?.row
        if(!route || (!device && !point))return notice("设备或变量已移除。")
        studio.locateBinding(route.id,point?.key || "")
    }
    function openHit(hit) {
        panel.close()
        if(!valid())return notice("源码已修改，请重新查找。")
        jump(hit)
    }
    function receive(result) {
        if(result.kind==="events")return request("events")
        if(result.kind==="binding")return binding(result)
        if(result.kind==="rename") {
            for(const change of result.changes){
                book.edit(change.key,change.source)
                studio.paneFor(change.key)?.load(change.source)
            }
            jump(origin,false)
            notice("已更新 "+result.changes.length+" 个文件的草稿。Ctrl+S 保存，运行中的工程需重新启用。")
            return
        }
        if(result.kind==="list") {
            if(!result.items.length)return notice("没有找到匹配位置。")
            action="list"
            hits=result.items
            title=result.title+"  ·  "+hits.length+" 处"
            panel.open()
            results.currentIndex=0
            results.forceActiveFocus()
            return
        }
        if(result.kind==="source" && action!=="peek")return jump(result.target)
        action="preview"
        previewTarget=result.target || null
        const loc=previewTarget || result
        title=(previewTarget ? book.path(loc.key)+"  ·  第 "+loc.line+" 行" : result.title)+"  ·  只读"
        source.text=previewTarget ? book.sources[loc.key] : result.source
        source.select(loc.start,loc.start+loc.length)
        panel.open()
        source.forceActiveFocus()
        Qt.callLater(function(){
            const r=source.positionToRectangle(loc.start)
            scroll.contentY=Math.max(0,Math.min(scroll.contentHeight-scroll.height,r.y-scroll.height*.26))
            scroll.contentX=Math.max(0,Math.min(scroll.contentWidth-scroll.width,r.x-scroll.width*.35))
        })
    }
    Menu {
        id:options;objectName:"codeNavigationMenu"
        width:260;padding:5
        background:Rectangle{radius:6;color:"#22252b";border.color:"#494f5a"}
        StudioAction {text:"转到定义";glyph:"right";hint:"F12";onTriggered:nav.run("definition")}
        StudioAction {text:"速览定义";glyph:"file";hint:"Alt+F12";onTriggered:nav.run("peek")}
        StudioAction {text:"查找所有引用";glyph:"search";hint:"Shift+F12";onTriggered:nav.run("references")}
        StudioAction {text:"查找事件发布和订阅";glyph:"route";onTriggered:nav.run("events")}
        StudioAction {text:"重命名符号";glyph:"edit";hint:"F2";onTriggered:nav.run("rename")}
        MenuSeparator {}
        StudioAction {text:"返回上一代码位置";enabled:nav.history.length>0;hint:"Alt+←";onTriggered:nav.back()}
    }
    Popup {
        id:panel;objectName:"codeNavigationPanel";modal:true;focus:true;padding:14
        anchors.centerIn:parent
        width:Math.min(nav.width-32,nav.action==="rename"?460:920)
        height:nav.action==="rename"?182:Math.min(570,nav.height-60)
        background:Rectangle {radius:8;color:"#22252b";border.color:"#505967"}
        onClosed:if(nav.studio.visible)nav.studio.codePane?.editor.forceActiveFocus()
        contentItem:ColumnLayout {
            spacing:10
            Keys.onPressed:e=>{
                if(e.key===Qt.Key_Left && (e.modifiers & Qt.AltModifier)){panel.close();e.accepted=true}
            }
            RowLayout {
                Layout.fillWidth:true
                Ink {text:nav.title;Layout.fillWidth:true;font.bold:true;color:"#ecf4ff"}
                Tool {visible:nav.action==="preview" && !!nav.previewTarget;text:"转到定义";onClicked:nav.openHit(nav.previewTarget)}
                Tool {glyph:"close";hint:"关闭 (Esc)";onClicked:panel.close()}
            }
            Rectangle {Layout.fillWidth:true;height:1;color:"#414856"}
            TextField {
                id:replacement;visible:nav.action==="rename";Layout.fillWidth:true;Layout.preferredHeight:36
                color:"#f0f6ff";selectByMouse:true;placeholderText:"新的 C# 名称"
                background:Rectangle{color:"#171a20";border.color:"#559cea";radius:4}
                onAccepted:nav.applyRename()
            }
            RowLayout {
                visible:nav.action==="rename";Layout.fillWidth:true
                Ink {text:"同步修改本工程的定义和引用";color:"#afbed1";Layout.fillWidth:true;font.pixelSize:12}
                Tool {text:"取消";onClicked:panel.close()}
                Tool {text:"重命名";primary:true;enabled:!!replacement.text.trim();onClicked:nav.applyRename()}
            }
            ListView {
                id:results;visible:nav.action==="list";Layout.fillWidth:true;Layout.fillHeight:true
                model:nav.hits;clip:true;keyNavigationEnabled:true
                ScrollBar.vertical:ScrollBar {}
                Keys.onReturnPressed:nav.openHit(nav.hits[currentIndex])
                delegate:Rectangle {
                    id:hit;required property var modelData;required property int index
                    width:results.width;height:55;radius:4
                    color:ListView.isCurrentItem?"#174575":hover.hovered?"#303743":"transparent"
                    HoverHandler{id:hover}
                    TapHandler{onTapped:nav.openHit(hit.modelData)}
                    Column {
                        x:10;y:5;width:parent.width-24;spacing:4
                        Ink {width:parent.width;text:hit.modelData.role+"    "+nav.book.path(hit.modelData.key)+"  ·  第 "+hit.modelData.line+" 行"
                            color:hit.modelData.role==="发布"?"#79e0b2":"#9ccaff";font.pixelSize:12}
                        Ink {width:parent.width;text:hit.modelData.text;mono:true;color:"#eef3fd"}
                    }
                }
            }
            Flickable {
                id:scroll;visible:nav.action==="preview";Layout.fillWidth:true;Layout.fillHeight:true
                clip:true;contentWidth:source.width+24;contentHeight:source.height+24
                boundsBehavior:Flickable.StopAtBounds
                ScrollBar.vertical:ScrollBar {}
                ScrollBar.horizontal:ScrollBar {}
                TextEdit {
                    id:source;x:10;y:8;readOnly:true;selectByMouse:true;persistentSelection:true
                    textFormat:TextEdit.PlainText;wrapMode:TextEdit.NoWrap
                    font.family:"Consolas";font.pixelSize:nav.studio.codeSize
                    color:"#dcdfe6";selectionColor:"#285584";selectedTextColor:"white"
                    CSharpHighlighter {id:highlight}
                    Component.onCompleted:highlight.attach(textDocument)
                }
            }
        }
    }
    Popup {
        id:tip;focus:false;closePolicy:Popup.NoAutoClose
        x:Math.max(10,(nav.width-width)/2);y:nav.height-height-40
        width:Math.min(nav.width-24,feedback.implicitWidth+36)
        background:Rectangle{radius:5;color:"#243149";border.color:"#56749b"}
        contentItem:Ink{id:feedback;wrapMode:Text.Wrap;elide:Text.ElideNone;color:"#e2efff"}
    }
    Timer {id:timeout;interval:4300;onTriggered:tip.close()}
    Timer {interval:300;running:nav.busy;onTriggered:nav.notice("正在分析工程…")}
    onBusyChanged:if(!busy)tip.close()
}
