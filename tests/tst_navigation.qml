import QtQuick
import QtTest
import Workbench.Shell

TestCase {
    name:"StudioNavigation"
    when:windowShown
    WorkbenchSession {id:session;runtime:null;projectStore:null;transientPreview:true}
    Main {id:field;workspace:session;transientPreview:true;accessGate:isolatedAccounts;width:1140;height:740;systemAnimationsEnabled:false}
    readonly property var ui:field.studioWindow
    readonly property var nav:ui?.navigation
    function initTestCase() {
        session.applyDocument({
            devices:[{id:"one",name:"一号线",protocol:"modbus-tcp",endpoint:"localhost:2502"},
                     {id:"two",name:"二号线",protocol:"modbus-tcp",endpoint:"localhost:2503"}],
            variables:[{deviceId:"one",name:"速度",key:"v1",address:"40001",kind:"Int16",access:"RO"},
                       {deviceId:"two",name:"温度",key:"v2",address:"40002",kind:"Float",access:"RW"},
                       {deviceId:"two",name:"速度",key:"v3",address:"40003",kind:"Int16",access:"RO"}],
            lines:[],templates:[]})
        field.openStudio()
        tryVerify(()=>ui && ui.visible)
        ui.width=1200;ui.height=720
        ui.showWatch=false
        ui.showExplorer=false
        wait(150)
    }
    function cleanupTestCase(){if(ui){ui.engine.shutdown();ui.close()}}
    function focusWord(index,word) {
        ui.openFile(index)
        ui.requestActivate()
        const e=ui.codePane.editor
        e.forceActiveFocus()
        verify(e.text.includes(word),word)
        e.cursorPosition=e.text.indexOf(word)+1
        tryCompare(e,"activeFocus",true)
        return e
    }
    function done(){
        tryCompare(nav,"busy",false,15000)
        wait(50)
    }
    function closePanel(){
        nav.dialog.close()
        tryCompare(nav.dialog,"visible",false)
    }
    function test_01_sdk() {
        const e=focusWord(1,"Extension")
        const pos=e.cursorRectangle
        mouseClick(e,pos.x,pos.y+5,Qt.RightButton)
        tryCompare(nav.menu,"opened",true)
        wait(140)
        mouseClick(nav.menu.itemAt(0),22,14)
        tryCompare(nav.menu,"visible",false)
        done()
        verify(nav.dialog.visible,nav.message)
        verify(nav.viewer.readOnly)
        verify(nav.viewer.text.includes("abstract class Extension"),nav.title)
        compare(nav.viewer.selectedText,"Extension")
        closePanel()
        focusWord(1,"Subscribe")
        keyClick(Qt.Key_F12,Qt.AltModifier)
        done()
        verify(nav.dialog.visible,nav.message)
        compare(nav.viewer.selectedText,"Subscribe")
        closePanel()
    }
    function test_02_local() {
        const e=focusWord(1,"OnBarcode")
        const pos=e.cursorRectangle
        mouseClick(e,pos.x,pos.y+6,Qt.LeftButton,Qt.ControlModifier)
        done()
        compare(e.selectionStart,e.text.lastIndexOf("OnBarcode"),nav.message)
        compare(e.selectedText,"OnBarcode")
        keyClick(Qt.Key_Left,Qt.AltModifier)
        wait(60)
        verify(e.cursorPosition<e.text.lastIndexOf("OnBarcode"))
        keyClick(Qt.Key_F12,Qt.ShiftModifier)
        done()
        compare(nav.hits.length,2,nav.message)
        closePanel()
    }
    function test_03_files() {
        ui.openFile(0)
        const e=ui.codePane.editor
        e.text="using Workshop.Models;\nnamespace Workshop; class Test { string Show(Sample s)=>SampleFormatter.Format(s); string Format()=>\"Format\"; }"
        focusWord(0,"Format(s)")
        keyClick(Qt.Key_F12)
        done()
        compare(ui.book.file.name,"SampleFormatter.cs",nav.message)
        compare(ui.codePane.editor.selectedText,"Format")
        keyClick(Qt.Key_F2)
        tryCompare(nav.dialog,"opened",true)
        nav.renameField.text="Render"
        keyClick(Qt.Key_Return)
        done()
        verify(ui.codePane.editor.text.includes("Render(Sample point)"),nav.message)
        verify(e.text.includes("SampleFormatter.Render(s)"))
        verify(e.text.includes("string Format()=>\"Format\";"))
        nav.back()
        tryCompare(ui.book,"active","entry0")
    }
    function test_04_topics() {
        ui.openFile(0)
        ui.codePane.editor.text='using Workbench.SDK; class Publisher { const string Topic="扫码完成"; void Foo(string variable){ Events.Publish(Topic,"A"); Events.Publish("扫码完成2","B"); Events.Publish(variable,"C"); } }'
        focusWord(1,"扫码完成")
        keyClick(Qt.Key_F12,Qt.ShiftModifier)
        done()
        compare(nav.action,"list",nav.message)
        compare(nav.hits.map(h=>h.role).sort().join(","),"发布,订阅")
        nav.openHit(nav.hits.find(h=>h.role==="发布"))
        tryCompare(ui.book,"active","entry0")
        tryCompare(ui.codePane.editor,"selectedText","Topic")
    }
    function test_05_binding() {
        ui.openFile(0)
        const e=ui.codePane.editor
        e.text="class A { void Read() { var plc=Devices.二号线; var n=plc.速度.Value; } }"
        findChild(field.contentItem,"devSearch").text="no-match"
        focusWord(0,"二号线")
        keyClick(Qt.Key_F12)
        done()
        compare(field.section,"devices",nav.message)
        tryVerify(()=>findChild(field.contentItem,"devCard1")?.located===true)
        focusWord(0,"速度")
        keyClick(Qt.Key_F12)
        done()
        compare(field.section,"variables",nav.message)
        compare(field.selectedDevice,1)
        compare(findChild(field.contentItem,"variablesView").currentKey,"v3")
        compare(field.returnContextLabel,"")
        compare(ui.book.active,"entry0")
    }
    function test_06_conflicts() {
        const e=focusWord(0,"速度")
        const unchanged=e.text
        nav.run("rename")
        nav.renameField.text="新速度"
        nav.applyRename()
        done()
        compare(e.text,unchanged)
        verify(nav.message.includes("绑定"),nav.message)
        e.text="class Collision { int first; int second; }"
        focusWord(0,"first")
        nav.run("rename")
        nav.renameField.text="second"
        nav.applyRename()
        done()
        verify(e.text.includes("int first;"),nav.message)
        nav.run("rename")
        nav.renameField.text="third"
        nav.applyRename()
        e.text+=" // changed"
        done()
        compare(e.text,"class Collision { int first; int second; } // changed")
    }
}
