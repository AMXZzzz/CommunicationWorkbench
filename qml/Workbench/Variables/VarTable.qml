pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Templates
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: table
    property bool canConfigure:true
    required property var theme
    property var rows: []
    required property var pointStore
    required property var routeLabel
    property int deviceFilter: -1
    property string orphanDeviceId: ""
    property string selectedKey: ""
    property string scopeName: ""
    property string scopeHint: ""
    property bool allDevices: true
    property string filter: "all"
    property alias query: search.text
    readonly property int visibleCount: proxyModel.count
    readonly property bool filtered: filter !== "all" || !!query.trim()
    readonly property int matchingErrors: pointStore && pointStore.errorKeys.size
        ? pointStore.filterRows(deviceFilter,orphanDeviceId,"error",query.trim().toLowerCase()).length : 0
    signal selectRow(string key)
    signal togglePoll(string key)
    signal openRaw(string key)
    signal addRequested()
    signal changeFilter(string filter)

    function focusSearch() { search.forceActiveFocus(); search.selectAll() }
    function locatePoint(key) {
        const row=proxyModel.proxyRowForKey(key)
        if(row<0)return
        list.forceLayout()
        list.positionViewAtIndex(row,ListView.Center)
    }

    VariableFilterProxy {
        id: proxyModel
        sourceModel: table.pointStore ? table.pointStore.tableModel : null
        deviceFilter: table.deviceFilter
        orphanDeviceId: table.orphanDeviceId
        modeFilter: table.filter
        searchText: table.query
    }

    color: theme.workspacePanel; border.color: theme.line; border.width: theme.frameWidth
    radius: theme.colors.corner ?? 9; clip: true

    component SmallText: Text { textFormat: Text.PlainText; font.family: table.theme.font; font.pixelSize: 12; color: table.theme.muted; elide: Text.ElideRight }
    component FilterButton: AbstractButton {
        id: filterButton
        required property string mode
        property int badgeCount: -1
        readonly property bool chosen: table.filter === mode
        readonly property bool isAll: mode === "all"
        readonly property color tone: mode === "polling" ? table.theme.okInk
                                    : mode === "error" ? table.theme.red
                                    : (chosen ? table.theme.accentInk : table.theme.ink)
        implicitHeight: 28
        implicitWidth: fbRow.implicitWidth + 16
        hoverEnabled: true
        Accessible.name: text + (badgeCount >= 0 ? " " + badgeCount : "")
        onClicked: table.changeFilter(mode)
        background: Rectangle {
            radius: table.theme.buttonRadius
            border.width: table.theme.frameWidth
            color: filterButton.isAll
                ? (filterButton.chosen ? table.theme.accentSoft : table.theme.recessed)
                : Qt.tint(table.theme.recessed, Qt.alpha(filterButton.tone, filterButton.chosen ? 0.22 : filterButton.badgeCount > 0 ? 0.12 : 0.05))
            border.color: filterButton.visualFocus ? table.theme.ink
                : filterButton.isAll
                    ? (filterButton.chosen ? Qt.alpha(table.theme.accentInk, 0.72) : table.theme.line)
                    : Qt.alpha(filterButton.tone, filterButton.chosen ? 0.85 : filterButton.hovered ? 0.65 : filterButton.badgeCount > 0 ? 0.55 : 0.34)
            Behavior on color { enabled: table.theme.motionEnabled; ColorAnimation { duration: table.theme.feedbackDuration } }
            Behavior on border.color { enabled: table.theme.motionEnabled; ColorAnimation { duration: table.theme.feedbackDuration } }
            InteractionTint { theme: table.theme; hovered: filterButton.hovered; pressed: filterButton.down }
        }
        contentItem: Item {
            Row {
                id: fbRow
                anchors.centerIn: parent
                spacing: 5
                Rectangle { visible: !filterButton.isAll; anchors.verticalCenter: parent.verticalCenter; width: 6; height: 6; radius: 3; color: filterButton.tone }
                SmallText { anchors.verticalCenter: parent.verticalCenter; font.pixelSize: 11; font.weight: filterButton.chosen ? Font.Bold : Font.DemiBold; color: filterButton.isAll && !filterButton.chosen ? table.theme.muted : filterButton.tone; text: filterButton.text }
                SmallText { visible: filterButton.badgeCount >= 0; anchors.verticalCenter: parent.verticalCenter; font.family: table.theme.mono; font.pixelSize: 11; font.bold: filterButton.chosen || filterButton.badgeCount > 0; color: filterButton.chosen || filterButton.badgeCount > 0 ? filterButton.tone : table.theme.muted; text: String(filterButton.badgeCount) }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent; anchors.margins: 1; spacing: 0
        RowLayout {
            Layout.fillWidth: true; Layout.preferredHeight: 50; Layout.leftMargin: 12; Layout.rightMargin: 11; spacing: 8
            SmallText { visible: table.width > 435; text: table.scopeName; color: table.theme.ink; font.weight: Font.DemiBold; Layout.maximumWidth: Math.min(150,table.width*.23) }
            SmallText { visible: table.width > 670; text: table.scopeHint; Layout.maximumWidth: table.width * .28; font.pixelSize: 11 }
            Item { Layout.fillWidth: true }
            VarInput {
                id: search; objectName: "variableSearch"; theme: table.theme
                Layout.preferredWidth: Math.min(205, Math.max(90, table.width * .33))
                clearable: true; Accessible.name: "搜索变量名或地址"
                placeholderText: width < 170 ? "变量名 / 地址" : "变量名 / 地址 (Ctrl+F)"
            }
            Row {
                id: filterBar; spacing: 4
                FilterButton { text: "全部"; mode: "all" }
                FilterButton { text: "已启用轮询"; mode: "polling" }
                FilterButton { text: "错误"; mode: "error"; badgeCount: table.matchingErrors }
            }
        }
        Item {
            id: sheet; Layout.fillWidth: true; Layout.fillHeight: true; clip: true
            readonly property real innerWidth: Math.max(408, width)
            readonly property bool compact: innerWidth < 560
            readonly property int usable: innerWidth - 24
            readonly property var widths: {
                const addr = Math.max(76, Math.floor(usable * .14))
                const type = compact ? 0 : Math.floor(usable * .13)
                const age = Math.max(56, Math.floor(usable * .10))
                const period = Math.max(84, Math.floor(usable * .14))
                const rest = usable - addr - type - age - period
                const value = Math.floor(rest * .44)
                return [rest-value, addr, type, value, age, period]
            }
            Flickable {
                id: horizontal; objectName:"variableColumns"; anchors.fill: parent; contentWidth: sheet.innerWidth; contentHeight: height; clip: true; boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.HorizontalFlick
                ScrollBar.horizontal: ScrollBar { policy: horizontal.contentWidth > horizontal.width ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff }
                Column {
                    width: sheet.innerWidth; height: horizontal.height
                    Rectangle {
                        width: parent.width; height: 36; color: table.theme.elevated
                        Rectangle { width: parent.width; height: 1; anchors.top: parent.top; color: table.theme.line }
                        Rectangle { width: parent.width; height: 1; anchors.bottom: parent.bottom; color: table.theme.line }
                        Row {
                            x: 12; height: parent.height
                            Repeater {
                                model: ["变量名称", sheet.compact ? "地址 / 类型" : "地址", "数据类型", "当前值", "读数更新", "轮询周期"]
                                delegate: SmallText {
                                    required property int index; required property string modelData
                                    visible: sheet.widths[index] > 0
                                    width: sheet.widths[index]; height: parent.height; text: modelData; font.pixelSize: 11
                                    verticalAlignment: Text.AlignVCenter
                                    horizontalAlignment: index === 3 || index === 4 ? Text.AlignRight : Text.AlignLeft
                                    rightPadding: index === 3 || index === 4 ? 7 : 0; leftPadding: index === 5 ? 10 : 0
                                }
                            }
                        }
                    }
                    ListView {
                        id: list; objectName: "variableList"
                        width: parent.width; height: parent.height - 36
                        model: proxyModel; clip: true; reuseItems: true; boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: ScrollBar { z: 2; policy: size < 1 ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff }
                        ScrollEdgeHints { viewport: list; shade: table.theme.surface }
                        delegate: Item {
                            id: row
                            required property string key
                            required property int device
                            required property string deviceId
                            required property string name
                            required property string address
                            required property string note
                            required property string kind
                            required property string unit
                            required property int period
                            required property bool poll
                            required property string access
                            required property int decimals
                            required property string value
                            required property string age
                            required property bool error
                            required property bool stale
                            required property bool awaitingRead
                            required property double lastReadAt
                            required property double changedAt

                            readonly property bool chosen: table.selectedKey === key
                            readonly property bool raw: kind === "自由协议"
                            readonly property bool online: !!table.pointStore.devices[device]?.online
                            readonly property bool waiting: awaitingRead || (!lastReadAt && poll && !raw)
                            readonly property string freshness: access === "WO" ? "—" : !online ? "离线"
                                    : error ? "失败" : waiting ? (raw ? "等报文" : "待读取") : age
                            readonly property color freshnessColor: !online || access === "WO" ? table.theme.muted
                                    : error ? table.theme.red : waiting || stale ? table.theme.amber : table.theme.muted
                            readonly property color pollTone: !poll || !online ? table.theme.muted
                                    : error ? table.theme.red : waiting || stale ? table.theme.amber : table.theme.okInk
                            readonly property color typeTone: raw || kind === "String" || kind === "StringFp" ? (table.theme.dark ? "#BB9CF8" : "#7954AD")
                                                            : kind === "Bool" ? table.theme.okInk
                                                            : (kind === "Float" || kind === "Double") ? table.theme.amber
                                                            : table.theme.accentInk

                            // Subtle live-value change flash (260 ms decay, zero layout impact)
                            property real flashOpacity: 0
                            onChangedAtChanged: {
                                if (changedAt > 0 && table.theme.motionEnabled && table.visible) {
                                    flashAnim.restart()
                                }
                            }
                            NumberAnimation {
                                id: flashAnim; target: row; property: "flashOpacity"
                                from: 0.22; to: 0; duration: 260; easing.type: Easing.OutCubic
                            }

                            width: list.width; height: table.allDevices ? Math.min(60, Math.max(43, Math.floor(list.height / 9))) : 46
                            Rectangle { anchors.fill: parent; color: row.chosen ? table.theme.accentSoft : tap.containsMouse ? table.theme.elevated : table.theme.surface }
                            Rectangle { width: parent.width; height: 1; anchors.bottom: parent.bottom; color: table.theme.line; opacity: .64 }
                            Rectangle { visible: row.chosen; width: 3; height: parent.height; color: table.theme.accent }
                            MouseArea { id: tap; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: table.selectRow(row.key) }
                            VariableTooltip {
                                objectName: "variableRowTip_" + row.key
                                parent: row; theme: table.theme; point: row
                                visible: row.visible && tap.containsMouse && !tap.pressed && !list.moving
                                         && tap.mouseX < row.width - sheet.widths[5] - 12
                                readingText: row.value || "—"
                                unitText: row.error ? "" : row.unit
                                diagnostic: row.access === "WO" ? "只写变量" : !row.online ? "设备离线"
                                    : row.error ? "读取异常" : row.waiting ? row.freshness
                                    : row.stale ? "读数陈旧" : !row.poll && !row.raw ? "未开启轮询" : ""
                            }
                            Row {
                                x: 12; height: parent.height
                                Column {
                                    width: sheet.widths[0]; anchors.verticalCenter: parent.verticalCenter; spacing: 2
                                    SmallText { width: parent.width - 6; text: row.name; font.pixelSize: 13; color: row.chosen ? table.theme.accentInk : table.theme.ink; font.weight: Font.DemiBold }
                                    SmallText { visible: table.allDevices; width: parent.width - 6; text: table.routeLabel(row.device, row.deviceId || ""); font.pixelSize: 10 }
                                }
                                Column {
                                    width: sheet.widths[1]; anchors.verticalCenter: parent.verticalCenter; spacing: 2
                                    SmallText { width: parent.width; text: row.address || "—"; font.family: table.theme.mono; color: row.raw ? table.theme.muted : table.theme.accentInk; font.pixelSize: 13; rightPadding: 4 }
                                    SmallText { visible: sheet.compact; width: parent.width; text: row.kind + (row.decimals ? " · " + row.decimals + "位" : ""); color: row.typeTone; font.pixelSize: 10 }
                                }
                                Item {
                                    visible: !sheet.compact
                                    width: sheet.widths[2]; height: parent.height
                                    Column {
                                        anchors.verticalCenter: parent.verticalCenter; spacing: 2
                                        Rectangle {
                                            width: Math.min(Math.max(0,sheet.widths[2] - 3), typeTitle.implicitWidth + 12); height: 20; radius: 3; color: "transparent"; border.color: Qt.alpha(row.typeTone, .40)
                                            SmallText { id: typeTitle; anchors.centerIn: parent; text: row.kind; color: row.typeTone; font.pixelSize: 11; font.family: row.raw ? table.theme.font : table.theme.mono; font.weight: Font.DemiBold }
                                        }
                                        SmallText { visible: !!row.decimals; text: row.decimals + " 位小数"; font.pixelSize: 10 }
                                    }
                                }
                                Item {
                                    width: sheet.widths[3]; height: parent.height
                                    Rectangle {
                                        anchors { fill: parent; topMargin: 6; bottomMargin: 6; rightMargin: 3; leftMargin: 4 }
                                        radius: 4; color: table.theme.accentInk; opacity: row.flashOpacity; visible: opacity > 0.01
                                    }
                                    Row {
                                        anchors.right: parent.right; anchors.rightMargin: 7; anchors.verticalCenter: parent.verticalCenter; spacing: 3
                                        Rectangle { visible: row.online && !row.stale && !row.waiting && row.kind === "Bool" && row.value === "ON"; width: 6; height: 6; radius: 3; color: table.theme.okInk; anchors.verticalCenter: parent.verticalCenter }
                                        SmallText {
                                            text: row.value || "—"; width: Math.min(implicitWidth, Math.max(16, sheet.widths[3] - unitText.width - 18))
                                            font.family: table.theme.mono; font.pixelSize: row.raw || row.error ? 11 : 13; font.weight: Font.Bold; anchors.verticalCenter: parent.verticalCenter
                                            color: row.error ? table.theme.red : !row.online || row.stale || row.waiting ? table.theme.muted : row.kind === "Bool" && row.value === "ON" ? table.theme.okInk : table.theme.ink
                                        }
                                        SmallText { id: unitText; text: row.error ? "" : row.unit; width: Math.min(implicitWidth,sheet.widths[3]*.28); visible: text !== ""; font.pixelSize: 10; anchors.verticalCenter: parent.verticalCenter }
                                    }
                                }
                                SmallText { width: sheet.widths[4]; height: parent.height; text: row.freshness; font.family: table.theme.mono; font.pixelSize: 11; color: row.freshnessColor; horizontalAlignment: Text.AlignRight; verticalAlignment: Text.AlignVCenter; rightPadding: 7 }
                                Item {
                                    width: sheet.widths[5]; height: parent.height
                                    Button {
                                        objectName: "variablePollButton"
                                        id: pollBtn; x: 5; anchors.verticalCenter: parent.verticalCenter; width: Math.min(parent.width - 5, contentItem.implicitWidth + 10); height: 27; leftPadding: 5; rightPadding: 5; topPadding: 0; bottomPadding: 0; flat: true; hoverEnabled: true
                                        enabled: table.canConfigure && row.access !== "WO"
                                        Accessible.name: row.raw ? "收发" : row.name + (row.poll ? "，关闭轮询" : "，启用轮询")
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 400
                                        ToolTip.text: row.raw ? "打开收发窗口" : (row.poll ? "关闭" : "开启") + "轮询 · " + row.name + " · " + row.period + " ms"
                                        background: Rectangle { radius: 4; color: pollBtn.hovered ? table.theme.elevated : "transparent"; border.color: pollBtn.visualFocus ? table.theme.accent : "transparent" }
                                        contentItem: Row {
                                            spacing: 4
                                            Rectangle { visible: !row.raw && row.access !== "WO"; width: 6; height: 6; radius: 3; color: row.pollTone; anchors.verticalCenter: parent.verticalCenter }
                                            SmallText { text: row.raw ? "收发 →" : row.access === "WO" ? "只写" : row.poll ? row.period + " ms" : "关闭"; color: row.raw ? table.theme.accentInk : row.pollTone; font.pixelSize: 11; font.family: row.raw || !row.poll ? table.theme.font : table.theme.mono; anchors.verticalCenter: parent.verticalCenter }
                                        }
                                        onClicked: if (row.raw) table.openRaw(row.key); else table.togglePoll(row.key)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            SmallText { anchors.centerIn: parent; visible: proxyModel.count === 0; text: table.filtered ? "没有匹配的变量" : "尚未配置变量" }
        }
        Rectangle {
            Layout.fillWidth: true; Layout.preferredHeight: 51; color: table.theme.elevated
            Rectangle { width: parent.width; height: 1; color: table.theme.line }
            RowLayout {
                anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 14; spacing: 8
                SmallText {
                    Layout.fillWidth: true; font.pixelSize: 11
                    text: table.filtered ? "匹配 " + table.visibleCount + " 个变量"
                        : table.canConfigure ? "点选变量查看详情，点击周期可切换轮询" : "点选变量查看详情"
                }
                VarAction {
                    objectName: "variableResetFilters"; visible: table.filtered; theme: table.theme; text: "清除筛选"
                    onClicked: { table.changeFilter("all"); search.clearSearch() }
                }
                VarAction { theme: table.theme; visible:table.canConfigure;primary: true; text: "＋ 添加变量"; onClicked: table.addRequested() }
            }
        }
    }
}
