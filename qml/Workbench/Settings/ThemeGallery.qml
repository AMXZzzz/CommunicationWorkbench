pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import QtQuick.Controls
import QtQuick.Layouts

ColumnLayout {
    id: gallery
    required property var theme
    signal chooseTheme(string key)
    property int groupIndex: theme.hasWallpaper ? 1 : 0
    spacing: 12

    Connections {
        target: gallery.theme
        function onThemeIdChanged() { gallery.groupIndex = gallery.theme.hasWallpaper ? 1 : 0 }
        function onHasWallpaperChanged() { gallery.groupIndex = gallery.theme.hasWallpaper ? 1 : 0 }
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: 5
        Repeater {
            model: gallery.theme.groups
            delegate: ShellButton {
                required property var modelData
                required property int index
                objectName: "themeGroup_" + modelData.id
                theme: gallery.theme
                text: modelData.name + "  " + modelData.choices.length
                selected: gallery.groupIndex === index
                Accessible.checkable: true
                Accessible.checked: selected
                onClicked: gallery.groupIndex = index
            }
        }
        Item { Layout.fillWidth: true }
    }
    WallpaperControls {
        visible: gallery.groupIndex === 1
        Layout.fillWidth: true
        theme: gallery.theme
    }
    Flickable {
        id: scroll
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        contentWidth: width
        contentHeight: grid.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar {}
        Connections {
            target: gallery
            function onGroupIndexChanged() { scroll.contentY = 0 }
        }
        GridLayout {
            id: grid
            width: scroll.width - (scroll.contentHeight > scroll.height ? 12 : 0)
            columns: width < 440 ? 1 : gallery.groupIndex === 0 && width >= 690 ? 3 : 2
            rowSpacing: 10
            columnSpacing: 10
            Repeater {
                model: gallery.theme.groups[gallery.groupIndex].choices
                delegate: ThemeCard {
                    required property var modelData
                    theme: gallery.theme
                    choice: modelData
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    onClicked: gallery.chooseTheme(choice.id)
                }
            }
        }
    }
}
