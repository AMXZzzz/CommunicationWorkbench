import QtQuick
import Workbench.Primitives
import "../../../remote/palettes.js" as Palettes

QtObject {
    id: theme
    property string themeId: "dark"
    property var wallpaperCatalog: null
    property bool wallpaperDarkLocked: false
    // -1 uses the original gradient for the active background theme.
    property int wallpaperTransparency: -1
    property bool motionEnabled: true
    readonly property int feedbackDuration: 100
    readonly property int transitionDuration: 180
    property bool blendSurfaces: false
    component SurfaceTransition: Behavior {
        enabled: theme.motionEnabled && theme.blendSurfaces && !theme.colors.localWallpaper
        ColorAnimation { duration: theme.transitionDuration; easing.type: Easing.OutCubic }
    }
    function picturePalette(picture) {
        const night = wallpaperDarkLocked || picture.imageDark
        const hue = picture.hue
        const tint = (saturation, lightness) => Qt.hsla(hue, saturation, lightness, 1).toString()
        const neutral = lightness => tint(0.18, lightness)
        const basePalette = Palettes.workbenchPalette(night ? "dark" : "iris")
        return Object.assign({}, basePalette, picture, {
            dark: night, description: wallpaperDarkLocked ? "本地图片 · 已锁定深色"
                                                       : (night ? "跟随图片 · 深色" : "跟随图片 · 浅色"),
            base: neutral(night ? 0.09 : 0.93), surface: neutral(night ? 0.135 : 0.985),
            elevated: neutral(night ? 0.18 : 0.95), recessed: neutral(night ? 0.095 : 0.97),
            sidebar: neutral(night ? 0.115 : 0.915), titlebar: neutral(night ? 0.12 : 0.96),
            line: neutral(night ? 0.25 : 0.82), borderStrong: neutral(night ? 0.44 : 0.55),
            ink: neutral(night ? 0.95 : 0.135), muted: neutral(night ? 0.80 : 0.30),
            dim: neutral(night ? 0.71 : 0.36), accent: tint(0.58, night ? 0.76 : 0.28),
            onAccent: night ? neutral(0.12) : "#ffffff", accentInk: tint(0.62, night ? 0.83 : 0.245),
            accentSoft: tint(0.26, night ? 0.205 : 0.90)
        })
    }
    readonly property var localChoices: wallpaperCatalog ? wallpaperCatalog.pictures.map(picturePalette) : []
    readonly property var choices: Palettes.workbenchPalettes.concat(localChoices)
    readonly property var groups: [Palettes.workbenchThemeGroups[0],
        {id: "background", name: "背景主题", choices: Palettes.workbenchThemeGroups[1].choices.concat(localChoices)}]
    readonly property var colors: choices.find(choice => choice.id === themeId) || Palettes.workbenchPalettes[0]
    readonly property bool hasWallpaper: !!colors.wallpaper
    readonly property color workspacePanel: hasWallpaper ? Qt.alpha(surface, 0.76) : surface
    function wallpaperUrl(choice) {
        if (choice.localWallpaper) return choice.wallpaper
        return choice.wallpaper ? Qt.resolvedUrl("../../../remote/" + choice.wallpaper) : ""
    }
    readonly property real defaultShadeLeft: colors.localWallpaper ? 0.78 : 0.73
    readonly property real defaultShadeRight: colors.localWallpaper ? 0.64 : 0.45
    readonly property int defaultTransparency: Math.round((defaultShadeLeft + defaultShadeRight) * 50)
    readonly property int effectiveTransparency: wallpaperTransparency < 0 ? defaultTransparency : wallpaperTransparency
    function wallpaperShade(original, night) {
        const value = effectiveTransparency / 100
        const midpoint = defaultTransparency / 100
        // Fade both ends of the readability gradient to the same endpoints.
        const shade = value <= midpoint ? original * value / midpoint
            : 1 - (1 - original) * (1 - value) / (1 - midpoint)
        // Night mode keeps its extra dimming even when the operator brings the picture forward.
        return wallpaperDarkLocked ? 1 - (1 - shade) * (1 - night) / (1 - original) : shade
    }
    readonly property real shadeLeft: wallpaperShade(defaultShadeLeft, 0.88)
    readonly property real shadeRight: wallpaperShade(defaultShadeRight, 0.80)
    readonly property bool dark: colors.dark
    readonly property string font: colors.typeface || "Microsoft YaHei UI"
    readonly property string headingFont: colors.headingFace || font
    readonly property int buttonRadius: colors.corner ?? 5
    readonly property int panelRadius: colors.corner ?? 7
    readonly property int frameWidth: colors.stroke || 1
    function protocolColor(protocol) {
        if (protocol === "modbus-tcp") return dark ? "#38bdf8" : "#0275a4"
        if (protocol === "modbus-rtu" || protocol === "modbus-ascii") return amber
        if (protocol.startsWith("siemens-")) return dark ? "#69a2ff" : "#3164bc"
        if (protocol.startsWith("panasonic-")) return dark ? "#be91fa" : "#8540b4"
        if (protocol.startsWith("raw-")) return dark ? "#32c799" : "#087b61"
        return muted
    }
    readonly property string mono: "Consolas"
    property color base: colors.base
    property color surface: colors.surface
    property color elevated: colors.elevated
    property color recessed: colors.recessed
    readonly property color sidebar: colors.sidebar
    property color titlebar: colors.titlebar
    SurfaceTransition on base {}
    SurfaceTransition on surface {}
    SurfaceTransition on elevated {}
    SurfaceTransition on recessed {}
    SurfaceTransition on titlebar {}
    readonly property color line: colors.line
    readonly property color borderStrong: colors.borderStrong
    readonly property color ink: colors.ink
    readonly property color muted: colors.muted
    readonly property color dim: colors.dim
    readonly property color offlineInk: dark ? muted : Qt.tint(muted, Qt.alpha(ink, .36))
    readonly property color disabledInk: Qt.tint(muted, Qt.alpha(ink, .24))
    readonly property color disabledFill: Qt.tint(recessed, Qt.alpha(muted, .07))
    readonly property color accent: colors.accent
    readonly property color accentText: colors.onAccent
    readonly property color accentInk: colors.accentInk
    readonly property color accentSoft: colors.accentSoft
    readonly property color green: colors.green
    readonly property color okInk: colors.okInk
    readonly property color greenSoft: colors.greenSoft
    readonly property color amber: colors.amber
    readonly property color amberSoft: colors.amberSoft
    readonly property color red: colors.red
    readonly property color redSoft: colors.redSoft
    readonly property color onSignal: dark ? recessed : "#ffffff"
    readonly property color panel: elevated
    readonly property color navInk: colors.navInk || ink
    readonly property color navMuted: colors.navMuted || muted
    readonly property color navActive: colors.navActive || accentSoft
    readonly property color navAccent: colors.navAccent || accentInk
    readonly property color navLine: colors.navLine || line
    readonly property color navAlert: colors.navAlert || red
    readonly property color navAlertSoft: colors.navAlertSoft || redSoft
    readonly property color navWarn: colors.navWarn || amber
}
