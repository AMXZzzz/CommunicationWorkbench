pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import QtQuick.Controls
import QtQuick.Layouts
import "ManualContent.js" as Manual

// Context-aware interactive F1 User Manual dialog with instant full-text search.
WorkbenchPopup {
    id: dialog
    objectName: "userManualDialog"
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(1040, parent ? parent.width - 36 : 980)
    height: Math.min(720, parent ? parent.height - 44 : 680)
    modal: true
    focus: true
    padding: 0
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    scrimColor: "#7806090F"

    property int currentIndex: 0
    property string query: ""
    signal notify(string message)

    readonly property var allChapters: Manual.chapters
    readonly property var filteredChapters: {
        const q = query.trim()
        if (!q) return allChapters
        return allChapters.filter(c => Manual.matchesChapter(c, q))
    }
    readonly property var activeChapter: {
        if (!filteredChapters.length) return null
        if (currentIndex >= 0 && currentIndex < filteredChapters.length) return filteredChapters[currentIndex]
        return filteredChapters[0]
    }
    readonly property bool narrow: width < 720

    function openForSection(pageKey) {
        query = ""
        searchBox.text = ""
        currentIndex = Manual.chapterIndexForPage(pageKey)
        open()
        Qt.callLater(() => {
            bodyScroll.contentY = 0
            searchBox.forceActiveFocus()
        })
    }
    function selectChapter(idx) {
        currentIndex = idx
        bodyScroll.contentY = 0
    }

    onQueryChanged: {
        currentIndex = 0
        bodyScroll.contentY = 0
    }

    TextEdit { id: clipboard; visible: false }

    background: Rectangle {
        radius: Math.min(12, dialog.theme.panelRadius + 3)
        color: dialog.theme.surface
        border.color: dialog.theme.borderStrong
        border.width: dialog.theme.frameWidth
    }

    contentItem: ColumnLayout {
        spacing: 0

        // Header bar
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 54
            topLeftRadius: Math.min(12, dialog.theme.panelRadius + 3)
            topRightRadius: topLeftRadius
            color: dialog.theme.elevated
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: dialog.theme.line }
            RowLayout {
                anchors { fill: parent; leftMargin: 18; rightMargin: 14 }
                spacing: 10
                Rectangle {
                    implicitWidth: 30; implicitHeight: 30; radius: 7
                    color: dialog.theme.accentSoft
                    border.color: Qt.alpha(dialog.theme.accentInk, 0.45)
                    Glyph { anchors.centerIn: parent; name: "book"; size: 17; color: dialog.theme.accentInk }
                }
                ColumnLayout {
                    spacing: 1
                    BenchText { theme: dialog.theme; text: "通讯调试工具 · 使用手册"; font.pixelSize: 15; font.bold: true }
                    BenchText { theme: dialog.theme; secondary: true; font.pixelSize: 11; text: "随时按 F1 唤出 · 按当前页面自动定位对应章节" }
                }
                Item { Layout.fillWidth: true }
                VarInput {
                    id: searchBox
                    objectName: "manualSearch"
                    theme: dialog.theme
                    Layout.preferredWidth: dialog.narrow ? 150 : 230
                    placeholderText: "搜索章节 / 地址 / 排障…"
                    Accessible.name: "搜索使用手册"
                    onTextChanged: dialog.query = text
                    Keys.onEscapePressed: event => {
                        if (text.length > 0) { clear(); event.accepted = true }
                        else { dialog.close(); event.accepted = true }
                    }
                }
                ShellButton {
                    objectName: "manualClose"
                    theme: dialog.theme
                    glyph: "close"
                    text: "关闭"
                    onClicked: dialog.close()
                }
            }
        }

        // Main split: left TOC + right article
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            // Left TOC sidebar
            Rectangle {
                Layout.preferredWidth: dialog.narrow ? 185 : 244
                Layout.fillHeight: true
                color: dialog.theme.recessed
                Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: dialog.theme.line }

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0
                    Rectangle {
                        Layout.fillWidth: true; implicitHeight: 32; color: "transparent"
                        RowLayout {
                            anchors { fill: parent; leftMargin: 14; rightMargin: 12 }
                            BenchText { theme: dialog.theme; secondary: true; font.pixelSize: 11; text: dialog.query.trim() ? "匹配章节" : "手册目录" }
                            Item { Layout.fillWidth: true }
                            BenchText { theme: dialog.theme; code: true; secondary: true; font.pixelSize: 11; text: dialog.filteredChapters.length + " / " + dialog.allChapters.length }
                        }
                    }
                    ListView {
                        id: tocList
                        objectName: "manualToc"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        model: dialog.filteredChapters
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                        delegate: AbstractButton {
                            id: tocItem
                            required property var modelData
                            required property int index
                            readonly property bool chosen: dialog.activeChapter && dialog.activeChapter.id === modelData.id
                            objectName: "manualChapter_" + modelData.id
                            width: tocList.width
                            height: 52
                            hoverEnabled: true
                            onClicked: dialog.selectChapter(index)
                            background: Rectangle {
                                color: tocItem.chosen ? dialog.theme.accentSoft
                                     : tocItem.hovered ? dialog.theme.elevated : "transparent"
                                Rectangle { visible: tocItem.chosen; width: 3; height: parent.height; color: dialog.theme.accent }
                                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: dialog.theme.line; opacity: 0.45 }
                            }
                            contentItem: RowLayout {
                                anchors { fill: parent; leftMargin: 12; rightMargin: 10 }
                                spacing: 9
                                Rectangle {
                                    implicitWidth: 26; implicitHeight: 20; radius: 4
                                    color: tocItem.chosen ? dialog.theme.accent : dialog.theme.surface
                                    border.color: tocItem.chosen ? dialog.theme.accentInk : dialog.theme.line
                                    BenchText {
                                        anchors.centerIn: parent; theme: dialog.theme; code: true
                                        font.pixelSize: 10; font.bold: true
                                        color: tocItem.chosen ? dialog.theme.accentText : dialog.theme.muted
                                        text: tocItem.modelData.badge
                                    }
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true; spacing: 1
                                    BenchText {
                                        Layout.fillWidth: true; theme: dialog.theme
                                        font.pixelSize: 13; font.weight: tocItem.chosen ? Font.Bold : Font.Medium
                                        color: tocItem.chosen ? dialog.theme.accentInk : dialog.theme.ink
                                        text: tocItem.modelData.title
                                    }
                                    BenchText {
                                        Layout.fillWidth: true; theme: dialog.theme; secondary: true
                                        font.pixelSize: 11
                                        text: tocItem.modelData.subtitle
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Right article reader
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                BenchText {
                    anchors.centerIn: parent
                    visible: !dialog.activeChapter
                    theme: dialog.theme
                    secondary: true
                    text: "没有找到包含「" + dialog.query + "」的手册内容"
                }

                Flickable {
                    id: bodyScroll
                    objectName: "manualBody"
                    visible: !!dialog.activeChapter
                    anchors.fill: parent
                    clip: true
                    contentWidth: width
                    contentHeight: article.implicitHeight + 36
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    ColumnLayout {
                        id: article
                        x: 24; y: 20
                        width: Math.max(200, bodyScroll.width - 48)
                        spacing: 16

                        // Chapter Hero
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 5
                            RowLayout {
                                spacing: 8
                                Rectangle {
                                    implicitWidth: chBadge.implicitWidth + 12; implicitHeight: 20; radius: 4
                                    color: dialog.theme.accentSoft; border.color: Qt.alpha(dialog.theme.accentInk, 0.45)
                                    BenchText {
                                        id: chBadge; anchors.centerIn: parent; theme: dialog.theme; code: true
                                        font.pixelSize: 11; font.bold: true; color: dialog.theme.accentInk
                                        text: "第 " + (dialog.activeChapter?.badge || "") + " 章"
                                    }
                                }
                                BenchText {
                                    theme: dialog.theme; secondary: true; font.pixelSize: 12
                                    text: dialog.activeChapter?.subtitle || ""
                                }
                            }
                            BenchText {
                                Layout.fillWidth: true; theme: dialog.theme
                                font.pixelSize: 20; font.bold: true
                                text: dialog.activeChapter?.title || ""
                            }
                            BenchText {
                                Layout.fillWidth: true; theme: dialog.theme; secondary: true
                                font.pixelSize: 13; wrapMode: Text.WordWrap; elide: Text.ElideNone
                                text: dialog.activeChapter?.summary || ""
                            }
                        }

                        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: dialog.theme.line }

                        // Sections
                        Repeater {
                            model: dialog.activeChapter?.sections || []
                            delegate: Rectangle {
                                id: secCard
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: secCol.implicitHeight + 24
                                radius: dialog.theme.panelRadius
                                color: dialog.theme.recessed
                                border.color: dialog.theme.line
                                border.width: dialog.theme.frameWidth

                                ColumnLayout {
                                    id: secCol
                                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
                                    spacing: 10

                                    BenchText {
                                        Layout.fillWidth: true; theme: dialog.theme
                                        font.pixelSize: 14; font.bold: true
                                        color: dialog.theme.accentInk
                                        text: secCard.modelData.heading || ""
                                    }

                                    // Numbered steps
                                    Repeater {
                                        model: secCard.modelData.steps || []
                                        delegate: RowLayout {
                                            required property int index
                                            required property string modelData
                                            Layout.fillWidth: true; spacing: 9
                                            Rectangle {
                                                Layout.alignment: Qt.AlignTop; Layout.topMargin: 2
                                                implicitWidth: 20; implicitHeight: 20; radius: 10
                                                color: dialog.theme.accent
                                                BenchText {
                                                    anchors.centerIn: parent; theme: dialog.theme; code: true
                                                    font.pixelSize: 11; font.bold: true; color: dialog.theme.accentText
                                                    text: String(index + 1)
                                                }
                                            }
                                            BenchText {
                                                Layout.fillWidth: true; theme: dialog.theme
                                                font.pixelSize: 13; wrapMode: Text.WordWrap; elide: Text.ElideNone
                                                text: modelData
                                            }
                                        }
                                    }

                                    // Copyable command block
                                    Rectangle {
                                        visible: !!secCard.modelData.code
                                        Layout.fillWidth: true
                                        implicitHeight: codeRow.implicitHeight + 16
                                        radius: 6
                                        color: dialog.theme.surface
                                        border.color: dialog.theme.borderStrong
                                        RowLayout {
                                            id: codeRow
                                            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 12; rightMargin: 8 }
                                            spacing: 8
                                            BenchText {
                                                Layout.fillWidth: true; theme: dialog.theme; code: true
                                                font.pixelSize: 12; wrapMode: Text.WrapAnywhere; elide: Text.ElideNone
                                                color: dialog.theme.okInk
                                                text: secCard.modelData.code || ""
                                            }
                                            ShellButton {
                                                theme: dialog.theme; implicitHeight: 26; text: "复制命令"
                                                onClicked: {
                                                    clipboard.text = secCard.modelData.code || ""
                                                    clipboard.selectAll(); clipboard.copy()
                                                    dialog.notify("命令已复制到剪贴板")
                                                }
                                            }
                                        }
                                    }

                                    // Bullet points
                                    Repeater {
                                        model: secCard.modelData.bullets || []
                                        delegate: RowLayout {
                                            required property string modelData
                                            Layout.fillWidth: true; spacing: 8
                                            Rectangle {
                                                Layout.alignment: Qt.AlignTop; Layout.topMargin: 7
                                                implicitWidth: 5; implicitHeight: 5; radius: 3
                                                color: dialog.theme.accentInk
                                            }
                                            BenchText {
                                                Layout.fillWidth: true; theme: dialog.theme
                                                font.pixelSize: 13; wrapMode: Text.WordWrap; elide: Text.ElideNone
                                                text: modelData
                                            }
                                        }
                                    }

                                    // Structured table
                                    ColumnLayout {
                                        visible: !!secCard.modelData.table
                                        Layout.fillWidth: true
                                        spacing: 0
                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: headerRow.implicitHeight + 12
                                            radius: 5
                                            color: dialog.theme.elevated
                                            border.color: dialog.theme.line
                                            RowLayout {
                                                id: headerRow
                                                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 10; rightMargin: 10 }
                                                spacing: 10
                                                Repeater {
                                                    model: secCard.modelData.table?.headers || []
                                                    delegate: BenchText {
                                                        required property int index
                                                        required property string modelData
                                                        Layout.fillWidth: true
                                                        Layout.preferredWidth: index === 0 ? 130 : index === (secCard.modelData.table.headers.length - 1) ? 240 : 120
                                                        theme: dialog.theme; font.pixelSize: 12; font.bold: true
                                                        color: dialog.theme.muted; text: modelData
                                                    }
                                                }
                                            }
                                        }
                                        Repeater {
                                            model: secCard.modelData.table?.rows || []
                                            delegate: Rectangle {
                                                id: tRow
                                                required property int index
                                                required property var modelData
                                                Layout.fillWidth: true
                                                implicitHeight: cellsRow.implicitHeight + 12
                                                color: index % 2 === 0 ? dialog.theme.surface : "transparent"
                                                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: dialog.theme.line; opacity: 0.55 }
                                                RowLayout {
                                                    id: cellsRow
                                                    anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 10; rightMargin: 10 }
                                                    spacing: 10
                                                    Repeater {
                                                        model: tRow.modelData
                                                        delegate: BenchText {
                                                            required property int index
                                                            required property string modelData
                                                            Layout.fillWidth: true
                                                            Layout.preferredWidth: index === 0 ? 130 : index === (tRow.modelData.length - 1) ? 240 : 120
                                                            theme: dialog.theme
                                                            code: index === 0 || index === 1
                                                            font.pixelSize: 12
                                                            color: index === 0 ? dialog.theme.accentInk : dialog.theme.ink
                                                            wrapMode: Text.WordWrap; elide: Text.ElideNone
                                                            text: modelData
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Chapter navigation footer
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: 4
                            ShellButton {
                                theme: dialog.theme
                                enabled: dialog.currentIndex > 0
                                text: "← 上一章"
                                onClicked: dialog.selectChapter(dialog.currentIndex - 1)
                            }
                            Item { Layout.fillWidth: true }
                            BenchText {
                                theme: dialog.theme; secondary: true; font.pixelSize: 11
                                text: "提示：按 Esc 关闭手册"
                            }
                            Item { Layout.fillWidth: true }
                            ShellButton {
                                theme: dialog.theme
                                primary: true
                                enabled: dialog.currentIndex + 1 < dialog.filteredChapters.length
                                text: "下一章 →"
                                onClicked: dialog.selectChapter(dialog.currentIndex + 1)
                            }
                        }
                    }
                }
            }
        }
    }
}
