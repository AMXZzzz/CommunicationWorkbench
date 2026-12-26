pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Dialogs

// Backed by C++ LogBufferModel (O(1) 2000-entry ring buffer) + LogFilterProxy.
Item {
    id: root
    property bool canConfigure:true
    required property var theme
    property var fileStore: null
    property string category: ""
    property string level: "ALL"
    property bool millis: false
    property bool followEnd: true
    property alias searchText: query.text
    readonly property bool filtered: level !== "ALL" || !!category || !!searchText.trim()
    readonly property int capacity: logModel.capacity
    readonly property int sequence: logModel.sequence
    readonly property int issueCount: logModel.issueCount
    readonly property bool frozen: logModel.frozen
    readonly property var entries: { void logModel.sequence; return logModel.copyEntries() }
    readonly property var counts: {
        void logModel.sequence; void logModel.frozen
        return logModel.severityCounts(root.category, root.searchText)
    }
    readonly property var categories: {
        void logModel.sequence; void logModel.frozen
        const set = new Set()
        const all = logModel.copyEntries()
        for (const r of all) if (r[2]) set.add(r[2])
        if (root.category) set.add(root.category)
        return ["全部分类"].concat(Array.from(set).sort())
    }
    signal notify(string message)

    function focusSearch() { query.forceActiveFocus(); query.selectAll() }

    property LogBufferModel logModel:LogBufferModel {}
    Connections {
        target:root.logModel
        function onRowAppended(){if (root.followEnd && !root.logModel.frozen) Qt.callLater(stream.followArrival)}
    }
    LogFilterProxy {
        id: logProxy
        sourceModel: logModel
        levelFilter: root.level
        categoryFilter: root.category
        searchText: root.searchText
    }

    function record(message, severity, source) {
        logModel.record(message, severity || "INF", source || "现场工程")
    }
    function clearLogs() { if(canConfigure)logModel.clear() }
    function resetFilters(){level = "ALL"; category = ""; query.text = ""}
    function reset(initial) {
        resetFilters()
        logModel.reset(initial || [])
    }
    function toggleFreeze() {
        logModel.frozen = !logModel.frozen
        if (!logModel.frozen && followEnd) Qt.callLater(stream.followImmediately)
    }
    function exportText(all) {
        saveLog.title = all ? "导出全部缓冲" : "导出筛选结果"
        saveLog.snapshot = logModel.exportText(all, root.level, root.category, root.searchText)
        saveLog.open()
    }
    function richMessage(value) {
        const escape = s => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/\n/g, "<br>")
        const needle = query.text.trim()
        if (!needle) return escape(value)
        const parts = [], hay = value.toLowerCase(), search = needle.toLowerCase()
        let start = 0, at
        while ((at = hay.indexOf(search, start)) !== -1) {
            parts.push(escape(value.slice(start, at)), "<b style='color:" + theme.amber + "'>", escape(value.slice(at, at + needle.length)), "</b>")
            start = at + needle.length
        }
        return parts.join("") + escape(value.slice(start))
    }
    function tone(code) {
        if (code === "ERR") return theme.red
        if (code === "WRN") return theme.amber
        if (code === "INF") return theme.accentInk
        if (code === "DBG") return theme.dark ? "#b79cf8" : "#6d48b3"
        return theme.ink
    }

    onLevelChanged: if (stream && stream.animateChanges) filterIn.restart()
    onCategoryChanged: if (stream && stream.animateChanges) filterIn.restart()
    onFollowEndChanged: if (stream) {
        if (followEnd) Qt.callLater(stream.followImmediately)
        else scrollIn.stop()
    }

    Dialogs.FileDialog {
        id: saveLog; fileMode: Dialogs.FileDialog.SaveFile; defaultSuffix: "log"
        nameFilters: ["日志文件 (*.log)", "文本文件 (*.txt)"]
        property string snapshot: ""
        onAccepted: root.notify(root.fileStore.writeText(selectedFile, snapshot) || "日志已导出")
    }
    TextEdit { id: clipboard; visible: false }

    ColumnLayout {
        anchors.fill: parent; spacing: 0
        BenchToolbar {
            theme: root.theme; title: "通讯日志"; Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            ShellButton {
                theme: root.theme; text: "复制"; enabled: logProxy.count > 0
                onClicked: {
                    clipboard.text = logModel.exportText(false, root.level, root.category, root.searchText)
                    clipboard.selectAll(); clipboard.copy(); root.notify("已复制筛选日志")
                }
            }
            ShellButton { theme: root.theme; visible:root.canConfigure;text: "导出筛选"; enabled: logProxy.count > 0 && !!root.fileStore; onClicked: root.exportText(false) }
            ShellButton { theme: root.theme; visible:root.canConfigure;text: "导出全部"; enabled: logModel.totalCount > 0 && !!root.fileStore; onClicked: root.exportText(true) }
            ShellButton { theme: root.theme; visible:root.canConfigure;text: "清空日志"; danger: true; enabled: logModel.totalCount > 0; onClicked: confirmClear.open() }
        }
        BenchPanel {
            theme: root.theme
            Layout.fillWidth: true; Layout.fillHeight: true; Layout.margins: 14
            ColumnLayout {
                anchors.fill: parent; anchors.margins: 1; spacing: 0
                Rectangle {
                    color: root.theme.elevated; Layout.fillWidth: true; implicitHeight: root.width < 1070 ? 80 : 48
                    GridLayout {
                        anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; columnSpacing: 8; rowSpacing: 1
                        columns: root.width < 1070 ? 1 : 2
                        ActionStrip {
                            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 4
                            Item {
                                implicitWidth: levelStrip.implicitWidth; implicitHeight: 30
                                Row {
                                    id: levelStrip; spacing: 4
                                    Repeater {
                                        id: levels; model: ["ALL", "INF", "WRN", "ERR", "DBG"]
                                        delegate: AbstractButton {
                                            id: lvlBtn
                                            required property string modelData
                                            readonly property bool chosen: root.level === modelData
                                            readonly property int count: root.counts[modelData] || 0
                                            readonly property bool isAll: modelData === "ALL"
                                            readonly property color pillTone: isAll ? (chosen ? root.theme.accentInk : root.theme.ink) : root.tone(modelData)
                                            objectName: "logLevel_" + modelData
                                            implicitHeight: 27
                                            implicitWidth: lvlRow.implicitWidth + 18
                                            hoverEnabled: true
                                            Accessible.name: modelData + " " + count
                                            onClicked: root.level = modelData
                                            background: Rectangle {
                                                radius: root.theme.buttonRadius
                                                border.width: root.theme.frameWidth
                                                color: lvlBtn.isAll
                                                    ? (lvlBtn.chosen ? root.theme.accentSoft : root.theme.recessed)
                                                    : Qt.tint(root.theme.recessed, Qt.alpha(lvlBtn.pillTone, lvlBtn.chosen ? 0.22 : lvlBtn.count > 0 ? 0.11 : 0.055))
                                                border.color: lvlBtn.visualFocus ? root.theme.ink
                                                    : lvlBtn.isAll
                                                        ? (lvlBtn.chosen ? Qt.alpha(root.theme.accentInk, 0.72) : root.theme.line)
                                                        : Qt.alpha(lvlBtn.pillTone, lvlBtn.chosen ? 0.85 : lvlBtn.hovered ? 0.65 : lvlBtn.count > 0 ? 0.50 : 0.34)
                                                Behavior on color { enabled: root.theme.motionEnabled; ColorAnimation { duration: root.theme.feedbackDuration } }
                                                Behavior on border.color { enabled: root.theme.motionEnabled; ColorAnimation { duration: root.theme.feedbackDuration } }
                                                InteractionTint { theme: root.theme; hovered: lvlBtn.hovered; pressed: lvlBtn.down }
                                            }
                                            contentItem: Item {
                                                Row {
                                                    id: lvlRow
                                                    anchors.centerIn: parent
                                                    spacing: 5
                                                    Rectangle {
                                                        visible: !lvlBtn.isAll
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 6; height: 6; radius: 3
                                                        color: lvlBtn.pillTone
                                                    }
                                                    BenchText {
                                                        theme: root.theme
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        font.pixelSize: 12
                                                        font.weight: lvlBtn.chosen ? Font.Bold : Font.DemiBold
                                                        color: lvlBtn.isAll && !lvlBtn.chosen ? root.theme.muted : lvlBtn.pillTone
                                                        text: lvlBtn.modelData
                                                    }
                                                    BenchText {
                                                        theme: root.theme; code: true
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        font.pixelSize: 11
                                                        font.bold: lvlBtn.chosen || lvlBtn.count > 0
                                                        color: lvlBtn.chosen || lvlBtn.count > 0 ? lvlBtn.pillTone : root.theme.muted
                                                        text: String(lvlBtn.count)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                                Rectangle {
                                    objectName: "logLevelMarker"
                                    readonly property Item target: levels.count ? levels.itemAt(levels.model.indexOf(root.level)) : null
                                    x: target ? target.x + 5 : 0; y: 28; width: target ? target.width - 10 : 0; height: 2
                                    radius: 1; color: root.level === "ALL" ? root.theme.accentInk : root.tone(root.level)
                                    Behavior on x { enabled: root.theme.motionEnabled; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                    Behavior on width { enabled: root.theme.motionEnabled; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                                    Behavior on color { enabled: root.theme.motionEnabled; ColorAnimation { duration: 140 } }
                                }
                            }
                            WorkbenchComboBox {
                                theme: root.theme; id: categoryFilter
                                model: root.categories
                                Layout.preferredWidth: 110; Accessible.name: "日志分类"
                                onActivated: i => root.category = i > 0 ? model[i] : ""
                                currentIndex: Math.max(0, model.indexOf(root.category))
                            }
                            VarInput { id: query; objectName: "logSearch"; theme: root.theme; clearable: true; Layout.preferredWidth: 135; Layout.minimumWidth: 65; Layout.fillWidth: true; placeholderText: width < 165 ? "搜索日志" : "搜索正文 / 分类 (Ctrl+F)"; Accessible.name: "搜索日志" }
                        }
                        RowLayout {
                            Layout.alignment: Qt.AlignRight; spacing: 4
                            ShellButton { objectName:"logFollow";theme: root.theme; selected: root.followEnd; text: root.followEnd ? "自动滚动" : "回到最新"; enabled:!root.frozen; onClicked: root.followEnd = !root.followEnd }
                            ShellButton { theme: root.theme; selected: root.millis; text: "毫秒"; onClicked: root.millis = !root.millis }
                            ShellButton { objectName:"logPause"; theme: root.theme; selected: root.frozen; text: root.frozen ? "恢复显示" : "暂停显示"; onClicked: root.toggleFreeze() }
                        }
                    }
                }
                Rectangle {
                    color: root.theme.recessed; Layout.fillWidth: true; implicitHeight: 32
                    Row {
                        anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; spacing: 12
                        BenchText {
                            objectName: "logFilterSummary"
                            anchors.verticalCenter: parent.verticalCenter; theme: root.theme
                            color: root.frozen ? root.theme.amber : root.theme.muted
                            text: (root.frozen ? "已暂停显示" : "通讯日志") + (root.filtered ? " · 匹配 " : " · ") + stream.count + " 条"
                        }
                        ShellButton { objectName:"logResetFilters"; visible:root.filtered; theme:root.theme; text:"清除筛选"; onClicked:root.resetFilters() }
                    }
                }
                ListView {
                    id: stream; objectName: "logStream"; Layout.fillHeight: true; Layout.fillWidth: true; clip: true
                    model: logProxy; reuseItems: true
                    readonly property bool animateChanges: root.visible && root.theme.motionEnabled
                    onAnimateChangesChanged: if (!animateChanges && scrollIn?.running) followImmediately()
                    property real filterProgress: 1
                    opacity: animateChanges ? 0.65 + 0.35 * filterProgress : 1
                    transform: Translate { y: stream.animateChanges ? 5 * (1 - stream.filterProgress) : 0 }
                    NumberAnimation { id: filterIn; target: stream; property: "filterProgress"; from: 0; to: 1; duration: 160; easing.type: Easing.OutCubic }
                    NumberAnimation { id: scrollIn; target: stream; property: "contentY"; duration: 130; easing.type: Easing.OutCubic }
                    function followImmediately() {
                        scrollIn.stop()
                        if (root.followEnd && !root.frozen) positionViewAtEnd()
                    }
                    function followArrival() {
                        if (!root.followEnd || root.frozen || dragging) return
                        forceLayout()
                        const end = originY + Math.max(0, contentHeight - height)
                        if (!animateChanges || Math.abs(contentY - end) > height) { followImmediately(); return }
                        scrollIn.to = end; scrollIn.restart()
                    }
                    onDraggingChanged: if (dragging) scrollIn.stop()
                    onContentYChanged: if (!root.frozen && (moving || logBar.pressed) && !atYEnd) root.followEnd = false
                    section.property: "day"
                    section.delegate: Rectangle {
                        required property string section
                        width: stream.width; height: 26; color: root.theme.elevated
                        BenchText { theme: root.theme; anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter; secondary: true; text: parent.section }
                    }
                    ScrollBar.vertical: ScrollBar { id: logBar }
                    delegate: Rectangle {
                        id: entry
                        required property string stamp
                        required property string severity
                        required property string sourceName
                        required property string messageText
                        required property bool fresh
                        property real arrivalProgress: 1
                        width: ListView.view.width; height: Math.max(39, message.implicitHeight + 16)
                        color: severity === "ERR" ? root.theme.redSoft : severity === "WRN" ? root.theme.amberSoft : root.theme.surface
                        opacity: stream.animateChanges ? arrivalProgress : 1
                        transform: Translate { x: 7 * (1 - entry.opacity) }
                        ListView.onAdd: if (fresh && stream.animateChanges) arrival.start()
                        NumberAnimation { id: arrival; target: entry; property: "arrivalProgress"; from: 0; to: 1; duration: 180; easing.type: Easing.OutCubic }
                        Rectangle { anchors.bottom: parent.bottom; height: 1; width: parent.width; color: root.theme.line }
                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 10; spacing: 10
                            BenchText { theme: root.theme; code: true; secondary: true; Layout.preferredWidth: root.millis ? 100 : 77; text: entry.stamp.split(" ").pop().slice(0, root.millis ? 12 : 8) }
                            BenchText { theme: root.theme; code: true; font.bold: true; Layout.preferredWidth: 35; text: entry.severity; color: root.tone(entry.severity) }
                            BenchText { theme: root.theme; code: true; secondary: true; Layout.preferredWidth: 108; text: entry.sourceName }
                            BenchText {
                                id: message; theme: root.theme; Layout.fillWidth: true; wrapMode: Text.Wrap; elide: Text.ElideNone
                                textFormat: root.searchText.trim() ? Text.RichText : Text.PlainText
                                text: root.searchText.trim() ? root.richMessage(entry.messageText) : entry.messageText
                            }
                        }
                    }
                    BenchEmptyState {
                        objectName: "logEmptyState"
                        visible: stream.count === 0
                        anchors.centerIn: parent
                        width: Math.max(0, Math.min(420, stream.width - 32))
                        theme: root.theme; compact: stream.height < 164
                        glyph: root.filtered ? "search" : root.frozen ? "clock" : "log"
                        title: root.filtered ? "没有匹配的日志" : root.frozen ? "日志显示已暂停" : "暂无通讯日志"
                        hint: root.filtered ? "试试其他关键词，或清除筛选查看全部日志。"
                            : root.frozen ? "点击「恢复显示」查看最新记录。" : "设备连接、读写和异常记录会显示在这里。"
                    }
                }
                Rectangle {
                    color: root.theme.elevated; Layout.fillWidth: true; implicitHeight: 40
                    RowLayout {
                        anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 14
                        BenchText { theme: root.theme; secondary: true; Layout.fillWidth: true; text: "显示 " + logProxy.count + " 条 · 缓冲 " + logModel.totalCount + " / " + root.capacity }
                        ProgressBar { from: 0; to: root.capacity; value: logModel.totalCount; Layout.preferredWidth: 80; Accessible.name: "日志缓冲占用" }
                        BenchText { theme: root.theme; secondary: true; text: root.frozen ? "已暂停 · 期间新增 " + logModel.pausedArrivalCount + " 条" : root.followEnd ? "实时跟随中" : "手动滚动" }
                    }
                }
            }
        }
    }
    WorkbenchPopup {
        theme: root.theme
        id: confirmClear; parent: Overlay.overlay; anchors.centerIn: parent; modal: true; focus: true; padding: 18
        background: Rectangle { color: root.theme.surface; border.color: root.theme.borderStrong; radius: 7 }
        contentItem: ColumnLayout {
            spacing: 16
            BenchText { theme: root.theme; Layout.fillWidth: true; wrapMode: Text.Wrap; text: "将清空全部 " + logModel.totalCount + " 条缓冲记录，当前显示 " + logProxy.count + " 条。已保存的磁盘日志可在工程日志目录查看。" }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                ShellButton { theme: root.theme; text: "取消"; onClicked: confirmClear.close() }
                ShellButton { theme: root.theme; text: "确认清空"; danger: true; onClicked: { root.clearLogs(); confirmClear.close() } }
            }
        }
    }
}
