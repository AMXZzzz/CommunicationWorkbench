pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Workbench.Editor
import Workbench.Primitives

ColumnLayout {
    id: editor
    required property var theme
    required property var access
    signal reselect()
    signal done()
    spacing: 16
    property string saveError: ""
    function load(file) { saveError=""; crop.load(file) }
    function clear() { crop.clear(); saveError="" }
    component Label: BenchText { theme:editor.theme;Layout.fillWidth:true }
    component Btn: ShellButton { theme:editor.theme }
    RowLayout {
        spacing: 20
        Rectangle {
            Layout.preferredWidth:168;Layout.preferredHeight:168
            radius:width/2;color:editor.theme.recessed
            border.color:editor.theme.borderStrong
            AvatarCrop {
                id:crop
                objectName:"avatarCrop"
                anchors.fill:parent;anchors.margins:2
                MouseArea {
                    anchors.fill:parent
                    enabled:crop.ready
                    preventStealing:true
                    cursorShape:pressed?Qt.ClosedHandCursor:Qt.OpenHandCursor
                    property point start
                    onPressed:mouse=>start=Qt.point(mouse.x,mouse.y)
                    onPositionChanged:mouse=>{
                        if(!pressed)return
                        crop.moveBy(mouse.x-start.x,mouse.y-start.y)
                        start=Qt.point(mouse.x,mouse.y)
                    }
                    onWheel:wheel=>crop.zoom+=wheel.angleDelta.y/1200
                }
            }
            BusyIndicator { anchors.centerIn:parent;running:crop.loading }
        }
        ColumnLayout {
            Layout.fillWidth:true;spacing:10
            Label {text:"拖动图片调整位置";font.weight:Font.DemiBold}
            Label {text:"缩放  "+Math.round(crop.zoom*100)+"%";secondary:true}
            Slider {
                objectName:"avatarZoom"
                Layout.fillWidth:true;enabled:crop.ready;Accessible.name:"头像缩放"
                from:1;to:4;stepSize:0.05;value:crop.zoom
                onMoved:crop.zoom=value
            }
            Label {text:"只保存圆形区域，原图保持不变。";secondary:true;wrapMode:Text.Wrap;elide:Text.ElideNone}
        }
    }
    Label {text:editor.saveError||crop.error;visible:!!text;color:editor.theme.red}
    RowLayout {
        Btn {text:"重新选图";onClicked:editor.reselect()}
        Item {Layout.fillWidth:true}
        Btn {text:"取消";objectName:"cancelAvatar";onClicked:editor.done()}
        Btn {
            objectName:"saveAvatar";text:"保存头像";primary:true
            enabled:crop.ready && !editor.access.busy
            onClicked:{
                editor.saveError=crop.save(editor.access)
                if(!editor.saveError)editor.done()
            }
        }
    }
}
