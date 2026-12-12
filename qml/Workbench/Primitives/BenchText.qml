import QtQuick

Text {
    required property var theme
    property bool secondary: false
    property bool code: false
    textFormat: Text.PlainText
    color: secondary ? theme.muted : theme.ink
    font.family: code ? theme.mono : theme.font
    font.pixelSize: secondary ? 12 : 13
    verticalAlignment: Text.AlignVCenter
    elide: Text.ElideRight
}
