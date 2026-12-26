import QtQuick
import QtQuick.Layouts

ColumnLayout {
    id: state
    required property var theme
    required property string glyph
    required property string title
    required property string hint
    property bool compact: false
    spacing: compact ? 4 : 10
    Rectangle {
        visible: !state.compact
        Layout.alignment: Qt.AlignHCenter
        implicitWidth: 58; implicitHeight: 58
        radius: 16
        color: state.theme.accentSoft
        Glyph { anchors.centerIn: parent; name: state.glyph; color: state.theme.accentInk; size: 30 }
    }
    BenchText {
        Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
        theme: state.theme; text: state.title
        font.pixelSize: state.compact ? 14 : 17; font.weight: Font.DemiBold
    }
    BenchText {
        Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
        theme: state.theme; text: state.hint; secondary: true; wrapMode: Text.Wrap
    }
}
