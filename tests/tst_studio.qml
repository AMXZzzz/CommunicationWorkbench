import QtQuick
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"

TestCase {
    name: "ExtensionStudio"
    when: windowShown
    WorkbenchSession {
        id: session
        transientPreview: true
        projectStore: null
        runtime: null
    }
    StudioWindow { id: ui; workspace: session; persistent:false; visible: true; width: 1200; height: 740 }
    function init() {
        session.applyDocument({
            devices:[{id:"one",name:"一号线",protocol:"modbus-tcp",endpoint:"192.0.2.10:502"},
                     {id:"two",name:"回流焊",protocol:"modbus-tcp",endpoint:"192.0.2.11:502"}],
            variables:[{deviceId:"one",name:"速度",key:"v1",address:"40001",kind:"Int16",access:"RO"},
                       {deviceId:"two",name:"温度",key:"v2",address:"40002",kind:"Float",access:"RW"}],
            lines:[],templates:[]})
        ui.selectDevice(0)
        ui.openFile(0)
        ui.requestActivate()
        wait(30)
    }
    function test_01_catalog() {
        compare(ui.dirty.length,0)
        const pane = ui.codePane
        const edit = pane.editor
        edit.text="Devices."
        edit.cursorPosition=edit.length
        pane.suggest()
        compare(pane.matches[0].name,"一号线")
        pane.accept(0)
        compare(edit.text,"Devices.一号线")
        edit.insert(edit.length,".")
        tryVerify(()=>pane.matches.length>0)
        compare(pane.matches[0].name,"速度")
        verify(!pane.matches.some(m=>m.name==="温度"))
        pane.accept(0)
        edit.insert(edit.length,".")
        tryVerify(()=>pane.matches.some(m=>m.name==="ReadAsync()"))
        verify(!pane.matches.some(m=>m.name==="WriteAsync()"))
        edit.text="Devices.回流焊.温度."
        edit.cursorPosition=edit.length
        pane.suggest()
        verify(pane.matches.some(m=>m.name==="WriteAsync()"))
        edit.text="var plc = Devices.回流焊;\nplc."
        edit.cursorPosition=edit.length
        pane.suggest()
        compare(pane.matches[0].name,"温度")
        pane.accept(0)
        verify(edit.text.endsWith("plc.温度"))
        compare(ui.dirty.length,1)
    }
    function test_02_documents() {
        const pane=ui.codePane
        pane.editor.text="var t = "
        pane.editor.cursorPosition=pane.editor.length
        ui.selectDevice(1)
        ui.insertPoint(0)
        compare(pane.editor.text,"var t = Devices.回流焊.温度")
        ui.openFile(2)
        verify(ui.codePane.editor.text.includes("MesReporter"))
        verify(ui.codePane !== pane)
        ui.openFile(0)
        compare(pane.editor.text,"var t = Devices.回流焊.温度")
        ui.toggleProject(1)
        compare(ui.enabledIds,[]) // Screenshot mode must never run code.
    }
    function test_03_new_project() {
        verify(!ui.addDraft("Collector"))
        verify(!ui.addDraft("1 invalid"))
        verify(ui.addDraft("Inspection"))
        compare(ui.current,3)
        verify(ui.codePane.editor.text.includes("class Inspection"))
        verify(!ui.enabledIds.includes("Inspection"))
        verify(ui.codePane.editor.text.includes(": Extension"))
        ui.openFile(3)
        ui.codePane.editor.text="Extensions."
        ui.codePane.editor.cursorPosition=ui.codePane.editor.length
        ui.codePane.suggest()
        verify(ui.codePane.matches.some(m=>m.name==="Inspection"))
        wait(30)
    }
    function test_04_multi_file() {
        const book=ui.book
        const folder=book.create("p0","采集",true)
        const sub=book.create(folder,"Services",true)
        const first=book.create(sub,"Reader",false)
        const pane=ui.codePane
        pane.editor.text="class Reader {}"
        pane.editor.cursorPosition=8
        compare(book.create(sub,"READER.cs",false),"")
        compare(book.create(sub,"../bad",false),"")
        const second=book.create("p1","Reader.cs",false)
        ui.codePane.editor.text="class Other {}"
        compare(ui.current,1)
        verify(book.rename(folder,"Sampling"))
        book.open(first)
        compare(ui.codePane,pane)
        compare(pane.editor.cursorPosition,8)
        compare(pane.editor.text,"class Reader {}")
        verify(book.path(first).endsWith("Sampling / Services / Reader.cs"))
        book.close(first)
        book.open(first)
        compare(ui.codePane.editor.text,"class Reader {}")
        book.remove(folder)
        verify(!book.find(first))
        book.open(second)
        compare(ui.codePane.editor.text,"class Other {}")
        wait(40)
    }
    function test_05_context_menu() {
        session.transientPreview=false
        ui.codePane.editor.text=ui.projects[0].source
        const tree=findChild(ui.contentItem,"studioProjectTree")
        tree.positionViewAtBeginning()
        wait(40)
        const node=findChild(ui.contentItem,"studioNode_p0")
        verify(node)
        const initial=ui.enabledIds.slice()
        for (let i=0;i<2;++i) {
            mouseClick(node,54,15,Qt.RightButton)
            const menu=tree.projectMenu
            verify(menu)
            tryCompare(menu,"opened",true)
            const toggle=menu.itemAt(0)
            verify(toggle)
            tryCompare(toggle,"visible",true)
            compare(toggle.text,ui.enabledIds.includes("Collector")?"停用":"启用")
            wait(50)
            mouseMove(toggle,25,14)
            mouseClick(toggle,25,14,Qt.LeftButton)
            tryCompare(menu,"visible",false)
            tryVerify(()=>ui.enabledIds.includes("Collector")===(i===0?!initial.includes("Collector"):initial.includes("Collector")),6000)
            compare(ui.enabledIds.filter(id=>id!=="Collector"),initial.filter(id=>id!=="Collector"))
        }
        session.transientPreview=true
    }
    function test_06_public() {
        const pane=ui.codePane
        pane.editor.forceActiveFocus()
        pane.editor.text="namespace Workshop;\npubl"
        pane.editor.cursorPosition=pane.editor.length
        tryVerify(()=>pane.matches.some(m=>m.name==="public"))
        keyClick(Qt.Key_Tab)
        compare(pane.editor.text,"namespace Workshop;\npublic")
    }
    function test_07_solutions_menu() {
        const title=findChild(ui.contentItem,"studioSolutionsTitle")
        verify(title)
        const tree=findChild(ui.contentItem,"studioProjectTree")
        const menu=title.contextMenu
        // Leave the previous node so its hover tooltip clears before the click.
        mouseMove(title,50,15)
        waitForRendering(title)
        mouseClick(title,50,15,Qt.LeftButton)
        tryCompare(tree,"visible",false)
        mouseClick(title,50,15,Qt.RightButton)
        tryCompare(menu,"opened",true)
        compare(tree.visible,false)
        const create=menu.itemAt(0)
        wait(60)
        mouseMove(create,38,14)
        mouseClick(create,38,14,Qt.LeftButton)
        const name=findChild(ui.contentItem,"studioItemName")
        verify(name)
        tryCompare(name,"activeFocus",true)
        name.text="Diagnostics"
        keyClick(Qt.Key_Return)
        tryCompare(tree,"visible",true)
        compare(ui.projects[ui.current].id,"Diagnostics")
        ui.openFile(0)
        mouseClick(title,50,15,Qt.RightButton)
        tryCompare(menu,"opened",true)
        const submenu=menu.menuAt(1)
        verify(submenu)
        wait(60)
        mouseMove(menu.itemAt(1),50,14)
        mouseClick(menu.itemAt(1),50,14,Qt.LeftButton)
        tryCompare(submenu,"opened",true)
        compare(submenu.count,ui.projects.length)
        for(let i=0;i<submenu.count;i++) {
            compare(submenu.itemAt(i).index,i)
            compare(submenu.itemAt(i).hint,ui.projects[i].id+".sln")
        }
        menu.dismiss()
    }
}
