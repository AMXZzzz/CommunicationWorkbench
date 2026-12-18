pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import Workbench.Primitives

AccountInput {
    id: field
    required property var history
    signal chosen()
    readonly property bool hasHistory: history.length > 0
    rightPadding: hasHistory ? 42 : 12
    function showNames() {
        if (!hasHistory) return
        names.open()
        names.currentIndex = Math.max(0,history.indexOf(text))
    }
    Keys.onDownPressed: event => {
        event.accepted = hasHistory
        if (hasHistory) showNames()
    }
    AbstractButton {
        id: toggle
        objectName: "loginHistoryButton"
        visible: field.hasHistory
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.rightMargin: 3
        width: 34; height: parent.height - 6
        hoverEnabled: true
        Accessible.name: "选择最近登录的账号"
        onClicked: names.visible ? names.close() : field.showNames()
        background: Rectangle {
            radius: 4
            color: toggle.hovered || toggle.visualFocus || names.visible ? field.theme.accentSoft : "transparent"
        }
        contentItem: Item {
            Glyph {
                anchors.centerIn: parent
                name: "chevronDown"; size: 16
                color: names.visible ? field.theme.accentInk : field.theme.muted
                rotation: names.visible ? 180 : 0
                Behavior on rotation { enabled: field.theme.motionEnabled; NumberAnimation { duration: 120 } }
            }
        }
    }
    Menu {
        id: names
        objectName: "loginHistoryMenu"
        y: field.height + 4
        width: field.width
        height: Math.min(implicitHeight, 224)
        padding: 4; margins: 6
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
        background: Rectangle {
            radius: 6; color: field.theme.surface; border.color: field.theme.borderStrong
        }
        Instantiator {
            model: field.history
            delegate: MenuItem {
                id: row
                required property string modelData
                width: names.availableWidth
                height: 36
                text: modelData
                hoverEnabled: true
                background: Rectangle {
                    radius: 4
                    color: row.highlighted || row.hovered ? field.theme.accentSoft : "transparent"
                }
                contentItem: Text {
                    text: row.text; textFormat: Text.PlainText
                    font: field.font; color: field.theme.ink
                    leftPadding: 8; rightPadding: 28; elide: Text.ElideRight
                    verticalAlignment: Text.AlignVCenter
                    Glyph {
                        anchors.right: parent.right; anchors.rightMargin: 6; anchors.verticalCenter: parent.verticalCenter
                        name: "check"; size: 16; color: field.theme.accentInk
                        visible: field.text === row.text
                    }
                }
                onTriggered: {
                    field.text = row.text
                    field.chosen()
                }
            }
            onObjectAdded: (index, object) => names.insertItem(index, object)
            onObjectRemoved: (index, object) => names.removeItem(object)
        }
    }
    PopupMotion { surface:names; animate:field.theme.motionEnabled; compact:true }
}
