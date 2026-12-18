pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Workbench.Editor
import Workbench.Primitives
import "StudioCatalog.js" as Catalog

Rectangle {
    id: pane
    required property var studio
    required property string fileKey
    Component.onCompleted: load(studio.book.sources[fileKey])
    readonly property alias editor: code
    readonly property string before: code.text.slice(0,code.cursorPosition)
    readonly property int line: before.split("\n").length
    readonly property int column: code.cursorPosition - before.lastIndexOf("\n")
    readonly property string chain: /[a-zA-Z0-9_.\u4e00-\u9fff]*$/.exec(before)[0]
    property var matches: []
    readonly property bool suggesting: matches.length > 0 && visible && code.activeFocus
    property bool updating: false
    property int size: 16
    color: "#1e1f23"
    function load(source) {
        updating = true
        code.text = source
        code.cursorPosition = 0
        updating = false
        matches = []
        scroll.contentX = scroll.contentY = 0
    }
    property int requestId:-1
    property int requestPosition:-1
    function dismiss() {
        requestId=-1
        debounce.stop()
        matches=[]
    }
    Timer {
        id:debounce
        interval:110
        onTriggered:{
            if(!pane.visible || !code.activeFocus || code.inputMethodComposing || pane.studio.workspace.transientPreview)return
            pane.requestPosition=code.cursorPosition
            pane.requestId=pane.studio.engine.complete(pane.studio.book.find(pane.fileKey),code.cursorPosition,pane.chain.split(".").pop())
        }
    }
    Connections {
        target:pane.studio.engine
        function onCompletions(serial,items){
            if(serial!==pane.requestId || !pane.visible || !code.activeFocus || code.cursorPosition!==pane.requestPosition)return
            const selected=pane.matches[list.currentIndex]?.name
            const existing=new Set(pane.matches.map(m=>m.name.replace(/\(\)$/,"")))
            const expression=Catalog.expandAlias(pane.chain,pane.before).split(".")
            if(expression[0]==="Devices" && expression.length===4){
                const index=pane.studio.devices.findIndex(d=>d.name===expression[1])
                const row=pane.studio.pointsFor(index).find(p=>p.name===expression[2])?.row
                if(row?.access==="RO" || row?.access==="RAW")existing.add("WriteAsync")
                if(row?.access==="WO" || row?.access==="RAW")existing.add("ReadAsync")
            }
            const labels={Method:"方法",Class:"类",Keyword:"关键字",Property:"属性",Field:"字段",Local:"局部变量",Namespace:"命名空间",Parameter:"参数",Event:"事件",Interface:"接口"}
            const more=items.filter(m=>!existing.has(m.name)).map(m=>({name:m.name,info:labels[m.info]||m.info}))
            if(more.length) {
                pane.matches=pane.matches.concat(more)
                list.currentIndex=Math.max(0,pane.matches.findIndex(m=>m.name===selected))
            }
        }
    }
    function suggest() {
        requestId=-1
        debounce.restart()
        code.forceActiveFocus()
        const expression = Catalog.expandAlias(chain, before)
        matches = Catalog.suggest(expression, studio.devices, i => studio.pointsFor(i), studio.projects)
        list.currentIndex = 0
    }
    function accept(index) {
        const item = matches[index]
        if (!item) return
        const start = code.cursorPosition - chain.split(".").pop().length
        updating = true
        const suffix = code.text.slice(code.cursorPosition).match(/^[a-zA-Z0-9_\u4e00-\u9fff]*/)[0]
        code.remove(start, code.cursorPosition + suffix.length)
        const method=item.name.endsWith("()")
        const hasParens=method && code.text[start]==="("
        const insert=hasParens?item.name.slice(0,-2):item.name
        code.insert(start,insert)
        const needsInput=/^(Info|Warn|Error|WriteAsync|SendAsync|Subscribe|Publish|GetById|AddAsync)\(\)$/.test(item.name)
        code.cursorPosition = start + insert.length + (hasParens ? 1 : needsInput ? -1 : 0)
        studio.book.edit(fileKey,code.text)
        dismiss()
        updating = false
        code.forceActiveFocus()
    }
    function insertExpression(value) {
        code.forceActiveFocus()
        if (code.selectedText) code.remove(code.selectionStart,code.selectionEnd)
        code.insert(code.cursorPosition,value)
        matches = []
    }
    function reveal() {
        const r = code.cursorRectangle
        if (r.y < scroll.contentY) scroll.contentY = r.y
        else if (r.y + r.height + 24 > scroll.contentY + scroll.height)
            scroll.contentY = r.y + r.height + 24 - scroll.height
        if (r.x < scroll.contentX) scroll.contentX = r.x
        else if (r.x + 96 > scroll.contentX + scroll.width)
            scroll.contentX = r.x + 96 - scroll.width
    }
    Flickable {
        id: scroll
        anchors.fill: parent
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: Math.max(width,code.contentWidth+100)
        contentHeight: Math.max(height,code.contentHeight+60)
        ScrollBar.vertical: ScrollBar {}
        ScrollBar.horizontal: ScrollBar {}
        Rectangle {
            width: scroll.contentWidth
            y: code.y + code.cursorRectangle.y
            height: code.cursorRectangle.height
            color: "#272a32"
        }
        TextEdit {
            id: code
            objectName: "studioCode"
            x: 66
            y: 15
            textFormat: TextEdit.PlainText
            color: "#dcdfe6"
            font { family: "Consolas"; pixelSize: pane.size }
            selectionColor: "#285584"
            selectedTextColor: "#ffffff"
            selectByMouse: true
            persistentSelection: true
            width: Math.max(scroll.width - 80, implicitWidth)
            height: Math.max(scroll.height - 20, contentHeight)
            wrapMode: TextEdit.NoWrap
            onCursorRectangleChanged: if (!pane.updating && activeFocus) pane.reveal()
            onActiveFocusChanged: if (!activeFocus) pane.dismiss()
            onTextChanged: {
                if (pane.updating || pane.studio.book.sources[pane.fileKey] === text) return
                pane.dismiss()
                pane.studio.book.edit(pane.fileKey,text)
                Qt.callLater(function() {
                    if (!code || !code.activeFocus || pane.updating) return
                    if (pane.chain && !code.inputMethodComposing && !/^\d+$/.test(pane.chain))
                        pane.suggest()
                    else pane.dismiss()
                })
            }
            Keys.onPressed: event => {
                if (code.inputMethodComposing) return
                const k = event.key
                if (k === Qt.Key_F12) {
                    pane.studio.navigation.run(event.modifiers & Qt.AltModifier ? "peek" : event.modifiers & Qt.ShiftModifier ? "references" : "definition")
                } else if (k === Qt.Key_F2) pane.studio.navigation.run("rename")
                else if (k === Qt.Key_Left && (event.modifiers & Qt.AltModifier)) pane.studio.navigation.back()
                else if (k === Qt.Key_Space && (event.modifiers & Qt.ControlModifier)) pane.suggest()
                else if (pane.suggesting && k === Qt.Key_Down) list.incrementCurrentIndex()
                else if (pane.suggesting && k === Qt.Key_Up) list.decrementCurrentIndex()
                else if (pane.suggesting && [Qt.Key_Tab, Qt.Key_Return, Qt.Key_Enter].includes(k)) pane.accept(list.currentIndex)
                else if (k === Qt.Key_Tab) pane.insertExpression("    ")
                else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                    const last = pane.before.split("\n").pop()
                    pane.insertExpression("\n" + last.match(/^\s*/)[0] + (last.trim().endsWith("{") ? "    " : ""))
                } else {
                    if ([Qt.Key_Left,Qt.Key_Right,Qt.Key_Escape,Qt.Key_Home,Qt.Key_End].includes(k)) pane.dismiss()
                    return
                }
                event.accepted = true
            }
            TapHandler { onTapped: pane.dismiss() }
            TapHandler {
                acceptedButtons:Qt.RightButton
                onTapped:point=>{
                    const p=point.position
                    pane.studio.navigation.context(code,p.x,p.y)
                }
            }
            TapHandler {
                acceptedButtons:Qt.LeftButton;acceptedModifiers:Qt.ControlModifier
                onTapped:point=>{
                    code.cursorPosition=code.positionAt(point.position.x,point.position.y)
                    pane.studio.navigation.run("definition")
                }
            }
            CSharpHighlighter { id: highlight }
            Component.onCompleted: highlight.attach(textDocument)
        }
    }
    Rectangle {
        width: 52
        height: parent.height
        color: pane.color
        clip: true
        // Position numbers from the actual text layout, including fallback fonts.
        readonly property var starts: {
            const s = code.text
            const lines = [0]
            for (let i = s.indexOf("\n"); i >= 0; i = s.indexOf("\n",i+1)) lines.push(i+1)
            return lines
        }
        id: gutter
        readonly property int first: Math.max(0,pane.lineAt(scroll.contentY-code.y)-1)
        Repeater {
            model: Math.max(0,Math.min(gutter.starts.length-gutter.first,Math.ceil(pane.height/pane.size)+4))
            delegate: Ink {
                required property int index
                readonly property int n: gutter.first+index
                readonly property rect pos: {
                    const fontSize = code.font.pixelSize
                    return code.positionToRectangle(gutter.starts[n] ?? 0)
                }
                width: 41
                horizontalAlignment: Text.AlignRight
                y: pos.y+code.y-scroll.contentY
                height: pos.height
                text: n+1
                mono: true
                font.pixelSize: pane.size-1
                color: pane.line===n+1 ? "#e4e9f4" : "#858fa1"
            }
        }
    }
    function lineAt(y) {
        const pos = code.positionAt(0,Math.max(0,y))
        let lo=0, hi=gutter.starts.length
        while (lo<hi) {
            const mid = (lo+hi)>>1
            if(gutter.starts[mid]<=pos) lo=mid+1
            else hi=mid
        }
        return lo-1
    }
    Rectangle {
        id: hints
        objectName: "completionList"
        visible: pane.suggesting
        width: Math.min(410,parent.width-10)
        height: Math.min(parent.height, Math.min(8,pane.matches.length)*30+32)
        x: Math.max(4,Math.min(parent.width-width-5,code.x+code.cursorRectangle.x-scroll.contentX-6))
        readonly property int caretTop: code.y+code.cursorRectangle.y-scroll.contentY
        y: Math.max(0, Math.min(parent.height-height,caretTop+height+26 < parent.height ? caretTop+code.cursorRectangle.height+2 : caretTop-height))
        color: "#252830"
        border.color: "#505762"
        radius: 5
        ListView {
            id: list
            anchors.fill: parent
            anchors.margins: 3
            anchors.bottomMargin: 29
            clip: true
            model: pane.matches
            keyNavigationWraps: true
            highlightMoveDuration: 0
            ScrollBar.vertical: ScrollBar {}
            delegate: Rectangle {
                id: candidate
                required property int index
                required property var modelData
                width:list.width; height:30; radius:3
                color: ListView.isCurrentItem ? "#085c9c" : hover.hovered ? "#353b45" : "transparent"
                HoverHandler {id:hover}
                TapHandler {onTapped:pane.accept(candidate.index)}
                RowLayout {
                    anchors.fill:parent; anchors.margins:6
                    Glyph { name:candidate.modelData.row ? "layers":"workspace";size:14;color:"#95cfff" }
                    Ink { text:candidate.modelData.name; Layout.fillWidth:true; font.pixelSize:14; color:"white" }
                    Ink { text:candidate.modelData.info; Layout.maximumWidth: list.width*0.56; color:"#c7d6e8";font.pixelSize:12 }
                }
            }
        }
        Ink {anchors.bottom:parent.bottom;anchors.right:parent.right;anchors.margins:6;color:"#b3becd";font.pixelSize:11;text:"↑ ↓ 选择     Tab 插入     Esc 关闭"}
    }
}
