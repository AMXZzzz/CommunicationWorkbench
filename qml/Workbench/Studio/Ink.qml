import QtQuick

Text {
    property bool mono: false
    textFormat: Text.PlainText
    font.family: mono ? "Consolas" : "Microsoft YaHei UI"
    font.pixelSize: 13
    color: "#d7dce5"
    elide: Text.ElideRight
    verticalAlignment: Text.AlignVCenter
}
