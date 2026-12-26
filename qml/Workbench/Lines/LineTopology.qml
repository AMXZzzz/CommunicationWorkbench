pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Mes
import QtQuick.Controls
import "../Domain/MesObservations.js" as Observations

Item {
    id: topology
    required property var page
    readonly property var theme:page.theme
    readonly property var points:page.active.stations
    readonly property int gap: width < 620 ? 22 : 30
    readonly property int addWidth: width < 620 ? 104 : 136
    readonly property int cardHeight: width < 620 ? 146 : 158
    readonly property int cardWidth: width < 620 ? Math.min(246,Math.max(220,width-18)) : 274
    readonly property int pitch: cardWidth + gap
    implicitHeight: cardHeight + 22
    readonly property var alarmsByStation:Observations.stationAlarms(page.activeAlarms,page.active.id)
    property real flowOffset: 0
    NumberAnimation on flowOffset {
        running:topology.visible && topology.theme.motionEnabled && topology.points.length>1 && !topology.sorting
        from:0; to:7; duration:550; loops:Animation.Infinite
    }
    property int from: -1
    property int destination: -1
    readonly property int insertAt: destination < 0 || destination === from ? -1
                                    : destination > from ? destination + 1 : destination
    property point pointer: Qt.point(0, 0)
    property real grabX: 0
    property bool sorting: false
    property int menuStationIndex: -1
    readonly property var menuStation: menuStationIndex >= 0 && menuStationIndex < points.length ? points[menuStationIndex] : null
    Menu {
        id: stationContextMenu
        objectName: "lineStationContextMenu"
        width: 172
        background: Rectangle {
            radius: Math.min(9, topology.theme.panelRadius + 2)
            color: topology.theme.surface
            border.color: topology.theme.borderStrong
            border.width: topology.theme.frameWidth
        }
        delegate: MenuItem {
            id: menuEntry
            implicitHeight: 32
            background: Rectangle {
                radius: 4; anchors { fill: parent; margins: 2 }
                color: menuEntry.highlighted ? topology.theme.accentSoft : "transparent"
            }
            contentItem: BenchText {
                theme: topology.theme; leftPadding: 8; rightPadding: 8
                text: menuEntry.text; font.pixelSize: 12
                color: !menuEntry.enabled ? topology.theme.dim
                     : menuEntry.text.includes("删除") ? topology.theme.red
                     : menuEntry.highlighted ? topology.theme.accentInk : topology.theme.ink
            }
        }
        MenuItem {
            text: "选中并编辑工站"
            onTriggered: if (topology.menuStation) topology.page.selectedStationId = topology.menuStation.id
        }
        MenuItem {
            text: "向前移动"
            enabled: topology.menuStationIndex > 0
            onTriggered: {
                const i = topology.menuStationIndex
                if (i > 0) { topology.reorder(i, i - 1); topology.reveal(i - 1) }
            }
        }
        MenuItem {
            text: "向后移动"
            enabled: topology.menuStationIndex >= 0 && topology.menuStationIndex + 1 < topology.points.length
            onTriggered: {
                const i = topology.menuStationIndex
                if (i >= 0 && i + 1 < topology.points.length) { topology.reorder(i, i + 1); topology.reveal(i + 1) }
            }
        }
        MenuItem {
            text: "查看该设备变量 →"
            enabled: !!topology.menuStation?.deviceId
            onTriggered: if (topology.menuStation?.deviceId) topology.page.openDeviceVariables(topology.menuStation.deviceId)
        }
        MenuSeparator {
            contentItem: Rectangle { implicitHeight: 1; color: topology.theme.line }
        }
        MenuItem {
            text: "删除此工站"
            enabled: !!topology.menuStation
            onTriggered: if (topology.menuStation) topology.page.requestRemoveStation(topology.menuStation.id)
        }
    }
    onPointsChanged: {
        cancel()
        if (stations)
            for (let i=0; i<stations.count; ++i) stations.itemAt(i)?.snapToSlot()
    }

    function track(position) {
        pointer = position
        if (position.x < 0 || position.x > view.width || position.y < 0 || position.y > view.height) {
            destination = -1
            return
        }
        const cardLeft = position.x + view.contentX - grabX
        destination = Math.max(0, Math.min(points.length - 1, Math.round(cardLeft / pitch)))
    }
    function cancel() { sorting = false; from = -1; destination = -1 }
    function reset() { cancel();view.contentX=0 }
    function finish(position) {
        track(position)
        const source = from, target = destination
        if (target < 0 || target === source) { cancel(); return }
        reorder(source, target)
        stations.itemAt(target)?.forceActiveFocus(Qt.MouseFocusReason)
    }
    function reorder(source, target) {
        const positions = new Map()
        const first = Math.min(source,target), last = Math.max(source,target)
        if (theme.motionEnabled) {
            for (let i=first; i<=last; ++i) {
                const slot = stations.itemAt(i)
                if (slot.inViewport || slot.dragging) positions.set(slot.st.id, slot.visualLeft())
            }
        }
        cancel()
        page.moveStation(source,target)
        for (let i=first; i<=last; ++i) {
            const slot = stations.itemAt(i)
            if (slot.inViewport && positions.has(slot.st.id)) slot.settleFrom(positions.get(slot.st.id))
        }
    }
    function reveal(index) {
        if(index<0 || index>points.length || view.contentWidth<=view.width)return
        const left=index===points.length ? addStation.x : index*pitch
        const right=left+(index===points.length ? addWidth : cardWidth)
        if(left<view.contentX)view.contentX=left
        else if(right>view.contentX+view.width)view.contentX=Math.min(view.contentWidth-view.width,right-view.width)
    }
    Timer{
        interval:22;repeat:true
        running: topology.sorting && topology.destination >= 0
                 && ((topology.pointer.x < 34 && !view.atXBeginning)
                     || (topology.pointer.x > view.width - 34 && !view.atXEnd))
        onTriggered: {
            const edge = topology.pointer.x < 34 ? topology.pointer.x : view.width - topology.pointer.x
            const step = 8 + (34 - edge) * .55
            view.contentX = Math.max(0, Math.min(view.contentWidth - view.width,
                                                view.contentX + (topology.pointer.x < 34 ? -step : step)))
            topology.track(topology.pointer)
        }
    }
    TopologyDots {
        anchors.fill:parent; ink:Qt.alpha(topology.theme.borderStrong,.42)
    }
    Flickable{
        id:view;objectName:"lineTopoViewport";anchors.fill:parent;clip:true
        contentWidth:strip.width;contentHeight:height;boundsBehavior:Flickable.StopAtBounds;flickableDirection:Flickable.HorizontalFlick
        ScrollBar.horizontal: ScrollBar {
            id: scroll;z:2
            policy:view.contentWidth>view.width?ScrollBar.AlwaysOn:ScrollBar.AlwaysOff
            hoverEnabled:true;padding:1
            background:Rectangle {implicitHeight:6;radius:3;color:Qt.alpha(topology.theme.line,.65)}
            contentItem:Rectangle {
                implicitHeight:4;implicitWidth:28;radius:2
                color:scroll.pressed || scroll.hovered ? topology.theme.accentInk : topology.theme.borderStrong
            }
        }
        ScrollEdgeHints {viewport:view;horizontal:true;shade:topology.theme.recessed}
        Item {
            id:strip; y:7; height:topology.cardHeight; width:addStation.x+addStation.width
            Repeater {
                id: stations
                model:topology.points.length
                delegate:FocusScope {
                    id:card
                    required property int index
                    readonly property var st:topology.points[index]||{}
                    readonly property bool chosen:topology.page.selectedStation===index
                    readonly property bool dragging: topology.sorting && topology.from === index
                    readonly property bool inViewport: x + width + topology.gap > view.contentX && x < view.contentX + view.width
                    property real settleOffset:0
                    function visualLeft() { return face.mapToItem(strip,0,0).x }
                    function snapToSlot() { settle.stop(); settleOffset=0 }
                    function resumeSettle() { if (settleOffset && !settle.running) settle.start() }
                    function settleFrom(previousX) {
                        settle.stop()
                        settleOffset=previousX-x
                        if (Math.abs(settleOffset)>.5) settle.start()
                        else settleOffset=0
                    }
                    NumberAnimation { id:settle; target:card; property:"settleOffset"; to:0
                        duration:topology.theme.transitionDuration; easing.type:Easing.OutCubic }
                    objectName:"lineStation"+index
                    x:index*topology.pitch
                    width:topology.cardWidth;height:topology.cardHeight
                    z: dragging ? 2 : settle.running ? 1 : 0
                    transform: Translate { x:card.settleOffset }
                    activeFocusOnTab: true
                    onActiveFocusChanged: if(activeFocus && !cardInput.pressed && !topology.sorting)topology.reveal(index)
                    Accessible.role: Accessible.Button
                    Accessible.name: topology.page.schema.stationName(st)
                    Accessible.description: "第 " + (index + 1) + " 站，已绑定 " + face.boundCount + " 个点位。"
                        + (face.hasAlarm ? "活动报警 " + face.alarms.map(a=>a.name).join("、") + "。" : "")
                        + "点击选择，拖动卡片或按左右方向键排序"
                    Accessible.onPressAction: topology.page.selectedStationId = card.st.id
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Escape && topology.from >= 0) {
                            topology.cancel()
                        } else if (event.key === Qt.Key_Space || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            topology.page.selectedStationId = card.st.id
                        } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
                            const target = card.index + (event.key === Qt.Key_Left ? -1 : 1)
                            if (target >= 0 && target < topology.points.length) {
                                topology.reorder(card.index, target)
                                topology.reveal(target)
                                stations.itemAt(target)?.forceActiveFocus(Qt.TabFocusReason)
                            }
                        } else {
                            return
                        }
                        event.accepted = true
                    }
                    StationConnector {
                        objectName:"lineLink"+card.index
                        anchors.left:parent.right; anchors.verticalCenter:parent.verticalCenter; width:topology.gap
                        visible:card.index+1<topology.points.length && !topology.sorting
                        ink:topology.theme.muted; dashed:true
                        phase:topology.theme.motionEnabled && card.inViewport ? topology.flowOffset : 0
                    }
                    // Keep the pointer grab in the fixed slot while the card follows the mouse.
                    MouseArea {
                        id: cardInput
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        hoverEnabled: true
                        preventStealing: true
                        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                        onPressed: mouse => {
                            if (mouse.button === Qt.RightButton) {
                                topology.page.selectedStationId = card.st.id
                                topology.menuStationIndex = card.index
                                const p = mapToItem(topology, mouse.x, mouse.y)
                                stationContextMenu.popup(topology, p.x, p.y)
                                return
                            }
                            view.cancelFlick()
                            settle.stop()
                            card.forceActiveFocus(Qt.MouseFocusReason)
                            topology.from = card.index
                            topology.grabX = mouse.x
                            topology.pointer = mapToItem(view, mouse.x, mouse.y)
                        }
                        onPositionChanged: mouse => {
                            if (!pressed || topology.from !== card.index) return
                            const p = mapToItem(view, mouse.x, mouse.y)
                            if (!topology.sorting && Math.abs(p.x - topology.pointer.x)
                                + Math.abs(p.y - topology.pointer.y) < Qt.styleHints.startDragDistance) return
                            topology.sorting = true
                            topology.track(p)
                        }
                        onReleased: mouse => {
                            if (topology.from !== card.index) { card.resumeSettle(); return }
                            if (topology.sorting) {
                                topology.finish(mapToItem(view, mouse.x, mouse.y))
                            } else {
                                if (contains(Qt.point(mouse.x, mouse.y))) {
                                    const role = face.roleAt(cardInput,mouse.x,mouse.y)
                                    if (role) face.editPoint(role)
                                    else topology.page.selectedStationId = card.st.id
                                }
                                topology.cancel()
                            }
                            card.resumeSettle()
                        }
                        onCanceled: { topology.cancel(); card.resumeSettle() }
                    }
                    DashedOutline {
                        anchors.fill: parent; visible: card.dragging
                        ink: topology.theme.borderStrong; corner: topology.theme.panelRadius
                    }
                    TopologyStationFace {
                        id: face
                        objectName: "lineStationFace" + card.index
                        theme: topology.theme
                        stationIndex: card.index
                        stationName: topology.page.schema.stationName(card.st) || ""
                        protocol: topology.page.deviceLabel(card.st.deviceId)
                        bindingStates: topology.page.schema.bindingStates(card.st)
                        alarms: (topology.alarmsByStation.get(card.st.id) || []).filter(a => a.deviceId === card.st.deviceId)
                        selected: card.chosen; focused: card.activeFocus; hovered: cardInput.containsMouse
                        dragging: card.dragging; inViewport: card.inViewport
                        onEditPoint: role => topology.page.editStationPoint(card.st.id, role)
                        width: card.width; height: card.height
                        x: card.dragging ? topology.pointer.x + view.contentX - topology.grabX - card.x - card.settleOffset : 0
                        y: card.dragging || hovered ? -2 : selected ? -1 : 0
                        Behavior on y { enabled:topology.theme.motionEnabled; NumberAnimation { duration:120; easing.type:Easing.OutCubic } }
                        transform: Translate {
                            x: topology.insertAt < 0 || card.dragging ? 0
                               : card.index === topology.insertAt ? 5 : card.index === topology.insertAt - 1 ? -5 : 0
                            Behavior on x {enabled:topology.theme.motionEnabled;NumberAnimation {duration:topology.theme.feedbackDuration;easing.type:Easing.OutCubic}}
                        }
                    }
                }
            }
            AbstractButton {
                id:addStation;objectName:"lineAddStationCard"
                x:topology.points.length ? topology.points.length*topology.pitch-topology.gap+16 : 0
                width:topology.addWidth;height:topology.cardHeight;hoverEnabled:true
                onVisualFocusChanged: if(visualFocus)topology.reveal(topology.points.length)
                text:"添加工站";Accessible.name:text;onClicked:topology.page.showPopup("station")
                readonly property bool highlighted: hovered || visualFocus || down
                background:Rectangle {
                    radius:Math.min(11,topology.theme.panelRadius+3);color:addStation.highlighted?topology.theme.accentSoft:"transparent"
                    DashedOutline {anchors.fill:parent;corner:parent.radius;ink:addStation.highlighted?topology.theme.accentInk:topology.theme.borderStrong}
                    Behavior on color {enabled:topology.theme.motionEnabled;ColorAnimation {duration:topology.theme.feedbackDuration}}
                }
                contentItem:Item {Column {anchors.centerIn:parent;spacing:7
                    Rectangle {
                        width:34;height:34;radius:17;anchors.horizontalCenter:parent.horizontalCenter
                        color:addStation.highlighted?topology.theme.accent:topology.theme.elevated
                        Glyph {anchors.centerIn:parent;name:"plus";size:18;color:addStation.highlighted?topology.theme.accentText:topology.theme.muted}
                    }
                    BenchText {theme:topology.theme;text:addStation.text;secondary:true;color:addStation.highlighted?topology.theme.accentInk:topology.theme.muted}
                }}
            }
        }
        Rectangle{
            x:Math.max(0,topology.insertAt*topology.pitch-topology.gap/2-1);y:strip.y+2;width:3;height:topology.cardHeight-4;radius:1
            visible:topology.sorting && topology.insertAt>=0;color:topology.theme.accent;z:5
        }
    }
}
