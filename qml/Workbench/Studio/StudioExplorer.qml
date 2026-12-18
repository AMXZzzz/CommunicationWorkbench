pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Workbench.Primitives

Rectangle {
    id: root
    required property var studio
    readonly property string parentKey: projects.parentKey
    function reveal(key) {
        projects.visible=true
        projects.reveal(key)
    }
    property bool searching: false
    readonly property string term: search.text.trim().toLowerCase()
    color: "#191b1f"
    function navigate(index) {
        searching = index===1
        if(searching) search.forceActiveFocus()
        else search.clear()
        projects.visible = index!==2
        deviceList.visible = true
    }
    component Title: Rectangle {
        property string label
        property int count
        property Item panel
        Layout.fillWidth:true;implicitHeight:30;color:"#22252b"
        RowLayout {
            anchors.fill:parent;anchors.leftMargin:9;anchors.rightMargin:13
            Glyph {name:parent.parent.panel.visible?"down":"chevron";color:"#c1c7d2";size:14}
            Ink {text:parent.parent.label;font.bold:true;Layout.fillWidth:true;font.pixelSize:12}
            Ink {text:parent.parent.count;mono:true;color:"#93b9df"}
        }
        TapHandler {acceptedButtons:Qt.LeftButton;onTapped:parent.panel.visible=!parent.panel.visible}
    }
    ColumnLayout {
        anchors.fill:parent;spacing:0
        RowLayout {
            Layout.leftMargin:15;Layout.rightMargin:6;Layout.fillWidth:true;Layout.preferredHeight:39
            Ink {text:root.width<224?"资源":"资源管理器";Layout.fillWidth:true}
            Tool {glyph:"add";hint:"新建代码文件 · Ctrl+N";onClicked:root.studio.newFile(root.parentKey)}
            Tool {glyph:"folder";hint:"新建文件夹";onClicked:root.studio.newFile(root.parentKey,true)}
            Tool {glyph:root.searching?"close":"search";hint:"搜索设备和变量";onClicked:root.navigate(root.searching?0:1)}
        }
        TextField {
            id:search
            Layout.fillWidth:true;Layout.margins:6;visible:root.searching
            placeholderText:"设备 / 名称 / 地址";color:"white";selectByMouse:true
            placeholderTextColor:"#9cabc1"
            background:Rectangle {color:"#242832";border.color:search.activeFocus?"#428de3":"#444952";radius:3}
            Keys.onEscapePressed:root.navigate(0)
        }
        Title {
            id:solutions
            objectName:"studioSolutionsTitle"
            label:"扩展工程  ·  SLN";count:root.studio.projects.length;panel:projects
            readonly property alias contextMenu:solutionMenu
            HoverHandler {id:headerHover}
            color:headerHover.hovered || solutionMenu.opened ? "#2c333e":"#22252b"
            ToolTip.visible:headerHover.hovered && !solutionMenu.visible
            ToolTip.delay:800
            ToolTip.text:"右键新建工程或导出解决方案"
            TapHandler {
                acceptedButtons:Qt.RightButton
                onTapped:point=>solutionMenu.popup(solutions,point.position.x,point.position.y)
            }
            Menu {
                id:solutionMenu
                width:228;padding:4
                background:Rectangle {color:"#22252b";border.color:"#494f5a";radius:5}
                delegate:StudioAction {glyph:"folder"}
                StudioAction {
                    text:"新建工程";glyph:"add";hint:"Ctrl+Shift+N"
                    onTriggered:root.studio.newProject()
                }
                Menu {
                    id:exportMenu
                    title:"导出解决方案 (.sln)"
                    width:Math.min(362,root.studio.width*0.46)
                    height:Math.min(implicitHeight,root.studio.height-48)
                    padding:4
                    background:Rectangle {color:"#22252b";border.color:"#494f5a";radius:5}
                    Instantiator {
                        model:root.studio.projects
                        delegate:StudioAction {
                            required property var modelData
                            required property int index
                            text:modelData.name
                            hint:modelData.id+".sln"
                            glyph:"workspace"
                            onTriggered:root.studio.chooseDestination(index)
                        }
                        onObjectAdded:(index,object)=>exportMenu.insertItem(index,object)
                        onObjectRemoved:(index,object)=>exportMenu.removeItem(object)
                    }
                }
            }
        }
        ProjectTree {
            id:projects
            studio:root.studio
            Layout.fillWidth:true
            Layout.preferredHeight:Math.min(root.height*0.48,contentHeight+6)
            Layout.fillHeight:!deviceList.visible && !pointList.visible
        }
        Title {label:"共享设备";count:root.studio.devices.length;panel:deviceList}
        ListView {
            id:deviceList
            Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:0
            clip:true
            model:root.studio.devices.filter(d=>!root.term || (d.row.name+" "+d.row.endpoint).toLowerCase().includes(root.term))
            ScrollBar.vertical: ScrollBar {}
            delegate: Rectangle {
                id:dev
                required property var modelData
                readonly property int deviceIndex:root.studio.devices.indexOf(modelData)
                width:deviceList.width;height:32
                color:root.studio.deviceIndex===deviceIndex?"#263544":dh.hovered?"#2a2c31":"transparent"
                HoverHandler {id:dh}
                TapHandler {onTapped:root.studio.selectDevice(dev.deviceIndex)}
                RowLayout {
                    anchors.fill:parent;anchors.leftMargin:17;anchors.rightMargin:16;spacing:9
                    Glyph {name:"devices";size:15;color:"#9ec8eb"}
                    Ink {text:dev.modelData.row.name;Layout.fillWidth:true}
                    Rectangle {width:7;height:7;radius:4;color:dev.modelData.row.online?"#5dd3a0":"#858e9e"}
                }
            }
            Ink {visible:deviceList.count===0;x:16;y:10;text:root.term?"未匹配设备":"尚未配置设备";color:"#939cad"}
        }
        Title {label:"变量";count:root.studio.points.length;panel:pointList}
        ListView {
            id:pointList
            Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:0
            clip:true;model:root.studio.points.filter(p=>!root.term||(p.row.name+" "+p.row.address).toLowerCase().includes(root.term))
            ScrollBar.vertical: ScrollBar {}
            delegate: Rectangle {
                id:point
                required property var modelData
                readonly property int idx:root.studio.points.indexOf(modelData)
                width:pointList.width;height:30
                color:root.studio.pointIndex===idx?"#204568":ph.hovered?"#2a2c31":"transparent"
                HoverHandler {id:ph}
                TapHandler {
                    onTapped:root.studio.pointKey=point.modelData.row.key
                    onDoubleTapped:root.studio.insertPoint(point.idx)
                }
                RowLayout {
                    anchors.fill:parent;anchors.leftMargin:19;anchors.rightMargin:16;spacing:10
                    Ink {text:"#";color:"#83bdff";mono:true;font.pixelSize:16}
                    Ink {text:point.modelData.row.name;Layout.fillWidth:true}
                    Ink {text:point.modelData.row.address;mono:true;color:"#98b1cc";Layout.maximumWidth:pointList.width*0.38}
                }
            }
            Ink {visible:pointList.count===0;x:16;y:10;text:root.term?"未匹配变量":"尚未配置变量";color:"#939cad"}
        }
    }
}
