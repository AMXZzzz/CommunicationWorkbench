import QtQuick
import Workbench.Primitives

Rectangle {
    id: avatar
    required property string account
    property string photo: ""
    property bool defaultViewer: false
    readonly property bool hasPhoto: portrait.status === Image.Ready
    required property var theme
    implicitWidth: 32
    implicitHeight: implicitWidth
    radius: width / 2
    antialiasing: true
    // Use the same monogram in the navigation rail and account panel.
    readonly property string initial: Array.from(account.trim())[0]?.toUpperCase() || ""
    readonly property color tint: theme.navAccent
    gradient: Gradient {
        GradientStop { position: 0; color: Qt.tint(avatar.tint, "#24ffffff") }
        GradientStop { position: 1; color: Qt.tint(avatar.tint, "#22000000") }
    }
    Glyph {
        visible:avatar.defaultViewer
        name:"person"
        size:Math.round(avatar.width * 0.67)
        anchors.centerIn:parent
        color:monogram.color
    }
    Text {
        id:monogram
        visible: !avatar.hasPhoto && !avatar.defaultViewer
        anchors.centerIn: parent
        text: avatar.initial
        font.family: avatar.theme.font
        font.pixelSize: Math.round(avatar.width * 0.47)
        font.weight: Font.DemiBold
        color: 0.299*avatar.tint.r + 0.587*avatar.tint.g + 0.114*avatar.tint.b > 0.56 ? "#081c36" : "#ffffff"
    }
    Image {
        id: portrait
        anchors.fill: parent
        source: avatar.photo
        cache: false
        mipmap: true
        smooth: true
    }
}
