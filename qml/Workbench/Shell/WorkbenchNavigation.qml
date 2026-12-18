pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Theme
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import Workbench.Mes
import Workbench.Lines
import Workbench.Devices
import Workbench.Templates
import Workbench.Variables
import Workbench.Log
import Workbench.Settings
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: rail
    required property var theme
    required property var names
    required property var countFor
    required property string section
    required property bool compact
    required property real expandedWidth
    signal navigate(string page)
    signal toggleRequested()
    signal openAccount()
    property string account: ""
    property bool defaultViewer: false
    property string avatarSource: ""
    property string role: ""

    property bool canConfigure:true
    readonly property var groups: [
        {title:"运行监控", keys:["mes"]},
        {title:canConfigure?"工程组态":"现场设备", keys:canConfigure?["lines","devices","variables","templates"]:["devices","variables"]},
        {title:"诊断运维", keys:["log"]}
    ]
    property Item selectedEntry: null
    property bool ready: false
    readonly property bool shortRail: height < 440
    readonly property bool animate: ready && theme.motionEnabled
    readonly property real targetReveal: compact ? 0 : 1
    property real animatedReveal: targetReveal
    readonly property real reveal: animate ? animatedReveal : targetReveal
    Behavior on animatedReveal {
        enabled: rail.animate
        NumberAnimation { id: fold; duration: 220; easing.type: Easing.InOutCubic }
    }
    onAnimateChanged: if (!animate) {
        if (fold?.running) fold.complete()
        if (slide?.running) slide.complete()
    }
    Component.onCompleted: ready = true
    width: 56 + (expandedWidth - 56) * reveal
    color: theme.sidebar
    clip: true

    function selectEntry(entry) {
        if (selectedEntry === entry) return
        const moving = animate && selectedEntry !== null
        const from = marker.y
        slide.stop()
        selectedEntry = entry
        marker.offset = moving ? from - entry.markerTop : 0
        if (marker.offset !== 0) slide.start()
    }
    Rectangle {
        id: marker
        objectName: "navigationMarker"
        property real offset: 0
        visible: !!rail.selectedEntry && (rail.selectedEntry.navKey === "settings"
                 || (y >= navigationView.y && y + height <= navigationView.y + navigationView.height))
        x: 5; y: (rail.selectedEntry?.markerTop || 0) + (rail.animate ? offset : 0)
        width: 3; height: 22; radius: 1; color: rail.theme.accent
        NumberAnimation on offset { id: slide; running: false; to: 0; duration: 300; easing.type: Easing.OutCubic }
    }
    Rectangle { anchors { right:parent.right; top:parent.top; bottom:parent.bottom } width:1; color:rail.theme.navLine }

    component Label: BenchText { theme: rail.theme; color: rail.theme.navInk }
    component Entry: AbstractButton {
        id: entry
        required property string navKey
        required property real groupTop
        readonly property real markerTop: groupTop + y + (height - marker.height)/2
        readonly property bool chosen: rail.section === navKey
        readonly property string count: rail.countFor(navKey)
        onChosenChanged: if (chosen) rail.selectEntry(entry)
        Component.onCompleted: if (chosen) rail.selectEntry(entry)
        objectName: "navigation_" + navKey
        width: parent?.width ?? 0; height: 35
        leftPadding: 11; rightPadding: 10; topPadding: 0; bottomPadding: 0
        hoverEnabled: true
        Accessible.name: rail.names[navKey]
        ToolTip.delay: 450
        ToolTip.visible: rail.compact && rail.reveal === 0 && (hovered || visualFocus)
        ToolTip.text: rail.names[navKey] + (count ? " · " + count : "")
        onClicked: rail.navigate(navKey)
        background: Rectangle {
            radius: rail.theme.colors.corner ?? 4; color: "transparent"
            border.width: entry.visualFocus ? 1 : 0; border.color: rail.theme.accentInk
            Rectangle {
                anchors.fill: parent; anchors.margins: parent.border.width; radius: parent.radius
                color: rail.theme.navActive
                readonly property real targetOpacity: entry.chosen ? 1 : entry.down ? 0.8 : entry.hovered ? 0.5 : 0
                property real shade: targetOpacity
                Behavior on shade { enabled: rail.animate; NumberAnimation { duration: 160; easing.type: Easing.OutQuad } }
                opacity: rail.animate ? shade : targetOpacity
            }
        }
        contentItem: Item {
            clip: true
            Glyph { anchors.verticalCenter: parent.verticalCenter; name: entry.navKey; size: 16; color: entry.chosen ? rail.theme.navAccent : rail.theme.navMuted }
            RowLayout {
                x:25; anchors.verticalCenter:parent.verticalCenter
                // Keep labels at their expanded width while the sidebar clips and fades them.
                width: Math.max(0, parent.width - x + rail.expandedWidth - rail.width)
                spacing: 4; visible: rail.reveal > 0 && parent.width > 25; opacity: rail.reveal
                Label { Layout.fillWidth: true; text: rail.names[entry.navKey]; color: entry.chosen ? rail.theme.navAccent : rail.theme.navInk
                    font.weight: entry.chosen ? Font.DemiBold : Font.Normal }
                Rectangle {
                    visible: entry.count.length > 0
                    implicitWidth: Math.max(19, counter.implicitWidth+8); implicitHeight: 17; radius: 9
                    color: entry.navKey==="mes" ? rail.theme.navAlertSoft : "transparent"
                    border.color: entry.navKey==="mes" ? Qt.alpha(rail.theme.navAlert,0.5) : "transparent"
                    Label { id:counter; anchors.centerIn:parent; text:entry.count; code:true; font.pixelSize:12
                        color:entry.navKey==="mes" ? rail.theme.navAlert : entry.navKey==="log" ? rail.theme.navWarn : rail.theme.navMuted }
                }
            }
        }
    }

    Flickable {
        id: navigationView
        objectName: "navigationScroll"
        anchors { left:parent.left; right:parent.right; top:parent.top; bottom:footer.top; leftMargin:9; rightMargin:10; topMargin:rail.shortRail ? 4 : 12; bottomMargin:4 }
        contentWidth: width; contentHeight: topItems.implicitHeight
        interactive: contentHeight > height
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        ScrollIndicator.vertical: ScrollIndicator {}
        FocusReveal { viewport: navigationView }
        Column {
            id: topItems
            width: navigationView.width
            spacing: rail.shortRail ? 4 : 14
            ToolButton {
                id: toggle
                objectName: "toggleNavigation"; width:parent.width; height:28; hoverEnabled:true
                Accessible.name: rail.compact ? "展开导航" : "收起导航"
                ToolTip.text: Accessible.name; ToolTip.delay: 450; ToolTip.visible: hovered
                leftPadding: 11; rightPadding: 0; topPadding: 0; bottomPadding: 0
                contentItem: Item {
                    clip: true
                    Glyph { anchors.verticalCenter:parent.verticalCenter; name:"sidebar"; size:16; color:rail.theme.navMuted }
                    Label { x:25; anchors.verticalCenter:parent.verticalCenter; text:"导航"; opacity:rail.reveal }
                }
                background: Rectangle { radius:4; color:"transparent"; border.width:toggle.visualFocus?1:0; border.color:rail.theme.accentInk
                    InteractionTint { theme:rail.theme; hovered:toggle.hovered; pressed:toggle.down } }
                onClicked: rail.toggleRequested()
            }
            Repeater {
                model: rail.groups
                delegate: Column {
                    id: navGroup
                    required property var modelData
                    width: parent.width
                    Item {
                        width: parent.width; height: rail.shortRail ? 0 : 27 * rail.reveal; clip: true
                        Label { x:10; anchors.verticalCenter:parent.verticalCenter; text:navGroup.modelData.title; color:rail.theme.navMuted; font.pixelSize:12; opacity:rail.reveal }
                    }
                    Column {
                        id: rows
                        width: parent.width; spacing: 2
                        Repeater { model:navGroup.modelData.keys; delegate:Entry {
                            required property string modelData
                            navKey:modelData; groupTop:navigationView.y - navigationView.contentY + navGroup.y + rows.y
                        } }
                    }
                }
            }
        }
    }
    Column {
        id: footer
        anchors { bottom:parent.bottom; left:parent.left; right:parent.right; margins:rail.shortRail ? 5 : 10 }
        spacing: 5
        Rectangle { width:parent.width; height:1; color:rail.theme.navLine }
        Entry { visible:rail.canConfigure;navKey:"settings"; groupTop:footer.y }
        AbstractButton {
            id: profile
            objectName: "accountButton"
            visible: !!rail.account
            width: footer.width
            height: rail.shortRail ? 42 : 50
            padding: 0
            hoverEnabled: true
            Accessible.name: rail.account + " · " + rail.role + (rail.defaultViewer ? "，点击登录" : "，账号菜单")
            ToolTip.delay: 350
            ToolTip.text: rail.account + " · " + rail.role + (rail.defaultViewer ? "，点击登录" : "")
            ToolTip.visible: (hovered || visualFocus) && (rail.compact || accountName.truncated)
            onClicked: rail.openAccount()
            background: Rectangle {
                radius: 8
                color: Qt.alpha(rail.theme.navAccent, profile.down ? 0.18 : profile.hovered ? 0.12 : 0.055 * rail.reveal)
                border.color: profile.visualFocus ? rail.theme.navAccent : "transparent"
                Behavior on color { enabled: rail.animate; ColorAnimation { duration: 140 } }
            }
            contentItem: Item {
                clip: true
                AccountAvatar {
                    id: portrait
                    objectName: "accountAvatar"
                    defaultViewer: rail.defaultViewer
                    theme: rail.theme
                    account: rail.account
                    photo: rail.avatarSource
                    anchors.verticalCenter: parent.verticalCenter
                    x: Math.round((28 - footer.x - width / 2) * (1 - rail.reveal) + 8 * rail.reveal)
                    width: rail.shortRail ? 28 : 32
                    height: width
                    scale: profile.down ? 0.94 : 1
                    Behavior on scale { enabled: rail.animate; NumberAnimation { duration: 100 } }
                }
                RowLayout {
                    anchors.verticalCenter: parent.verticalCenter
                    x: portrait.x + portrait.width + 10
                    width: rail.expandedWidth - 2 * footer.x - x - 9
                    spacing: 4
                    opacity: rail.reveal
                    visible: opacity > 0
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Label { id:accountName; text:rail.account; Layout.fillWidth:true; Layout.minimumWidth:0; font.weight:Font.DemiBold }
                        Label { text:rail.role; color:rail.theme.navMuted; font.pixelSize:11 }
                    }
                    Label { visible:rail.defaultViewer; text:"登录"; color:rail.theme.navAccent; font.pixelSize:12 }
                    Glyph { visible:!rail.defaultViewer; name:"chevron"; size:14; color:profile.hovered ? rail.theme.navAccent : rail.theme.navMuted }
                }
            }
        }
    }
}
