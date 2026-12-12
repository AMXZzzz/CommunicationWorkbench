// Shared by Qt Quick and the browser workbench. Keys are also used in saved preferences.
var workbenchPalettes = [
    {
        id: "dark", name: "深色工位", description: "炭黑底 · 电光蓝", dark: true,
        base: "#0d1014", surface: "#13171d", elevated: "#191f27", recessed: "#0a0c10", sidebar: "#10141a", titlebar: "#0c0f13",
        line: "#252d38", borderStrong: "#49586c", ink: "#eef2f6", muted: "#a1aebd", dim: "#8796a8",
        accent: "#286acf", onAccent: "#ffffff", accentInk: "#79c0ff", accentSoft: "#19273c",
        green: "#1ea653", okInk: "#46cf7c", greenSoft: "#152b20", amber: "#f2ae49", amberSoft: "#2c2417", red: "#ff7b7b", redSoft: "#341f25"
    }, {
        id: "light", name: "强光车间", description: "亮白底 · 深蓝导航", dark: false,
        base: "#edf0f4", surface: "#ffffff", elevated: "#f5f7fa", recessed: "#f2f5f8", sidebar: "#122136", titlebar: "#ffffff",
        line: "#d3dce6", borderStrong: "#abb9cb", ink: "#19283b", muted: "#56667a", dim: "#56667b",
        accent: "#245bd6", onAccent: "#ffffff", accentInk: "#2054c2", accentSoft: "#eaf1ff",
        green: "#21865e", okInk: "#116e54", greenSoft: "#e4f3eb", amber: "#815719", amberSoft: "#fff4dd", red: "#ad3546", redSoft: "#ffeaed",
        navInk: "#d5e0ed", navMuted: "#a2b4ca", navActive: "#253d61", navAccent: "#abceff",
        navLine: "#32435a", navAlert: "#ff9ba4", navAlertSoft: "#392029", navWarn: "#efbd77"
    }, {
        id: "frost", name: "极夜冰蓝", description: "蓝灰底 · 冰青选中", dark: true,
        base: "#252d3c", surface: "#303b4c", elevated: "#3b485b", recessed: "#263040", sidebar: "#273344", titlebar: "#242e3d",
        line: "#48556a", borderStrong: "#64778b", ink: "#f1f6fc", muted: "#d1dce8", dim: "#b3c5d5",
        accent: "#97d3e0", onAccent: "#162e3b", accentInk: "#a8e0ef", accentSoft: "#394f63",
        green: "#83b98c", okInk: "#b2deb0", greenSoft: "#2e443c", amber: "#f1d291", amberSoft: "#4c4433", red: "#ffa9a8", redSoft: "#503840"
    }, {
        id: "graphite", name: "石墨银灰", description: "中性灰底 · 银白选中", dark: true,
        base: "#171717", surface: "#242424", elevated: "#303030", recessed: "#1b1b1b", sidebar: "#111111", titlebar: "#1b1b1b",
        line: "#454545", borderStrong: "#696969", ink: "#fafafa", muted: "#d0d0d0", dim: "#ababab",
        accent: "#e4e4e4", onAccent: "#1c1c1c", accentInk: "#f0f0f0", accentSoft: "#414141",
        green: "#39b975", okInk: "#72df9c", greenSoft: "#203b2d", amber: "#ffcc6f", amberSoft: "#43371e", red: "#ff979c", redSoft: "#452b30"
    }, {
        id: "paper", name: "暖纸青墨", description: "米纸底 · 青墨选中", dark: false,
        base: "#eee6d1", surface: "#fff9e9", elevated: "#f4edd9", recessed: "#f9f2df", sidebar: "#e5dcc5", titlebar: "#f6efdc",
        line: "#d6ccb3", borderStrong: "#ab9f83", ink: "#293c3a", muted: "#4e615a", dim: "#536459",
        accent: "#146864", onAccent: "#ffffff", accentInk: "#145d5a", accentSoft: "#d6e5d9",
        green: "#39754e", okInk: "#2a6340", greenSoft: "#e3edd4", amber: "#80500c", amberSoft: "#f7e5b6", red: "#983b32", redSoft: "#f7e2d6"
    }, {
        id: "iris", name: "鸢尾浅紫", description: "雾紫底 · 鸢尾紫选中", dark: false,
        base: "#eeeaf4", surface: "#fcfaff", elevated: "#f2edf9", recessed: "#f7f3fc", sidebar: "#e4ddf0", titlebar: "#f6f2fb",
        line: "#dcd4e7", borderStrong: "#b7a9c9", ink: "#322a40", muted: "#62576f", dim: "#675970",
        accent: "#7047a3", onAccent: "#ffffff", accentInk: "#5b348c", accentSoft: "#e9dff5",
        green: "#39835b", okInk: "#246546", greenSoft: "#e0f0e6", amber: "#82530e", amberSoft: "#fbebcc", red: "#a4324b", redSoft: "#f9e2e9"
    }, {
        id: "vs2026", name: "VS 2026 夜紫", description: "炭灰编辑区 · 淡紫焦点", dark: true,
        base: "#1e1f24", surface: "#25262c", elevated: "#2e2f37", recessed: "#191a1f", sidebar: "#25252d", titlebar: "#2c2b33",
        line: "#3c3d47", borderStrong: "#585965", ink: "#f3f2f8", muted: "#c6c4cf", dim: "#abaaba",
        accent: "#a899f0", onAccent: "#211d35", accentInk: "#c6bcff", accentSoft: "#383348",
        green: "#52b788", okInk: "#87dcb0", greenSoft: "#21392e", amber: "#f1c577", amberSoft: "#3e3321", red: "#ffa2a6", redSoft: "#44292e"
    }, {
        id: "blueprint", name: "工程蓝图", description: "制图蓝 · 细坐标网格", dark: true,
        corner: 0, draftingGrid: true, typeface: "Consolas",
        base: "#1e3a5f", surface: "#233f62", elevated: "#294a70", recessed: "#19324f", sidebar: "#162e4b", titlebar: "#1a3452",
        line: "#55728e", borderStrong: "#7999b9", ink: "#f5f9ff", muted: "#d2e2f2", dim: "#bfd4e9",
        accent: "#ffae72", onAccent: "#242331", accentInk: "#ffbf8d", accentSoft: "#394354",
        green: "#51c295", okInk: "#a2ebcd", greenSoft: "#21463e", amber: "#ffd780", amberSoft: "#4b3c26", red: "#ffb1b5", redSoft: "#50313d"
    }, {
        id: "terminal", name: "磷光终端", description: "近黑底 · 磷绿等宽字", dark: true,
        corner: 0, typeface: "Consolas",
        base: "#0a0e12", surface: "#10181b", elevated: "#192328", recessed: "#0b1316", sidebar: "#0d1418", titlebar: "#0e191b",
        line: "#324549", borderStrong: "#577276", ink: "#c2f4c0", muted: "#b3c8c9", dim: "#9eb5b7",
        accent: "#76e364", onAccent: "#102210", accentInk: "#93eff2", accentSoft: "#1c3435",
        green: "#65bc80", okInk: "#a0e5b1", greenSoft: "#1d3326", amber: "#f9cd75", amberSoft: "#3a3020", red: "#ffa2b2", redSoft: "#402630"
    }, {
        id: "e-ink", name: "电子纸", description: "暖纸白 · 石墨细线", dark: false,
        corner: 2,
        base: "#f5f3ea", surface: "#fcfbf5", elevated: "#e9e8df", recessed: "#f7f6ee", sidebar: "#eeede4", titlebar: "#f1f0e7",
        line: "#b2b2a8", borderStrong: "#797b71", ink: "#20211e", muted: "#494b45", dim: "#555750",
        accent: "#30332d", onAccent: "#fafaf4", accentInk: "#31342e", accentSoft: "#dddcd1",
        green: "#39835e", okInk: "#265d44", greenSoft: "#e7eee4", amber: "#754d12", amberSoft: "#f3ebd9", red: "#963646", redSoft: "#f5e7e6"
    }, {
        id: "bauhaus", name: "包豪斯", description: "钴蓝操作 · 明黄导航", dark: false,
        corner: 0, stroke: 2,
        base: "#f3f0e6", surface: "#fffdf4", elevated: "#ede9da", recessed: "#fffdf7", sidebar: "#202329", titlebar: "#f7f3e8",
        line: "#555752", borderStrong: "#26282b", ink: "#171a20", muted: "#40444a", dim: "#4f5053",
        accent: "#234cb3", onAccent: "#ffffff", accentInk: "#173b94", accentSoft: "#dae3fc",
        navInk: "#fffdf6", navMuted: "#d0cec2", navActive: "#ffcd39", navAccent: "#191c22", navLine: "#53534a",
        navAlert: "#ffb5b3", navAlertSoft: "#49262b", navWarn: "#ffcd69",
        green: "#348457", okInk: "#1c6342", greenSoft: "#e4efdc", amber: "#74500a", amberSoft: "#fff0bc", red: "#a52732", redSoft: "#ffe2df"
    }, {
        id: "art-deco", name: "鎏金装饰", description: "墨黑象牙 · 香槟金双线", dark: true,
        corner: 1, doubleRule: true, headingFace: "SimSun",
        base: "#171817", surface: "#222420", elevated: "#2d3029", recessed: "#1a1c19", sidebar: "#191d19", titlebar: "#20241f",
        line: "#62573b", borderStrong: "#938157", ink: "#f7f1dc", muted: "#d4cbb4", dim: "#bfb59d",
        accent: "#d4b465", onAccent: "#272219", accentInk: "#eed28c", accentSoft: "#373326",
        green: "#68ba91", okInk: "#a3ddbd", greenSoft: "#253c31", amber: "#ffd179", amberSoft: "#44351d", red: "#ffa5a5", redSoft: "#452c2c"
    }, {
        id: "tokyo-night", name: "东京夜霓", description: "靛蓝深夜 · 霓虹电蓝", dark: true,
        base: "#131622", surface: "#1a1e2e", elevated: "#23293f", recessed: "#10131e", sidebar: "#141826", titlebar: "#151928",
        line: "#2d3552", borderStrong: "#4b5882", ink: "#e4ebff", muted: "#a5b2d6", dim: "#8492ba",
        accent: "#7aa2f7", onAccent: "#101524", accentInk: "#9cc0ff", accentSoft: "#233052",
        green: "#41a68c", okInk: "#73daca", greenSoft: "#173432", amber: "#e0af68", amberSoft: "#352c1d", red: "#f7768e", redSoft: "#3c212c"
    }, {
        id: "catppuccin", name: "摩卡可可", description: "柔雾紫灰 · 薰衣草焦点", dark: true,
        base: "#181825", surface: "#1e1e2e", elevated: "#292a3d", recessed: "#14141f", sidebar: "#151521", titlebar: "#1b1b29",
        line: "#35374e", borderStrong: "#565a78", ink: "#cdd6f4", muted: "#a6adc8", dim: "#8c93b0",
        accent: "#b4befe", onAccent: "#171826", accentInk: "#c9d1ff", accentSoft: "#2d304b",
        green: "#7bc691", okInk: "#a6e3a1", greenSoft: "#1f3529", amber: "#f9e2af", amberSoft: "#3b3526", red: "#f38ba8", redSoft: "#3d2430"
    }, {
        id: "emerald-ops", name: "翡翠中控", description: "深森墨绿 · 翡翠夜班台", dark: true,
        base: "#0b1411", surface: "#101d19", elevated: "#172923", recessed: "#09100e", sidebar: "#0d1815", titlebar: "#0e1a16",
        line: "#213a32", borderStrong: "#3d6658", ink: "#e7f7f1", muted: "#9cc0b4", dim: "#7da295",
        accent: "#10b981", onAccent: "#052117", accentInk: "#5eead4", accentSoft: "#13352c",
        green: "#22c55e", okInk: "#6ee7b7", greenSoft: "#133326", amber: "#fbbf24", amberSoft: "#342a15", red: "#fb7185", redSoft: "#3a1e26"
    }, {
        id: "amber-crt", name: "琥珀示波", description: "暗褐仪表 · 经典琥珀光", dark: true,
        corner: 1, typeface: "Consolas",
        base: "#120e09", surface: "#1a140d", elevated: "#251d13", recessed: "#0e0b07", sidebar: "#14100a", titlebar: "#17120c",
        line: "#3d2f1e", borderStrong: "#6b5234", ink: "#fce8c5", muted: "#cbb28b", dim: "#a68d68",
        accent: "#f5a623", onAccent: "#1f1404", accentInk: "#ffc966", accentSoft: "#3b2a12",
        green: "#52b788", okInk: "#95e0b8", greenSoft: "#1b3324", amber: "#ffd166", amberSoft: "#423314", red: "#ff7b72", redSoft: "#42221f"
    }, {
        id: "crimson-forge", name: "熔岩锻造", description: "黑曜火山 · 炽橙红铜", dark: true,
        base: "#141113", surface: "#1d181b", elevated: "#282125", recessed: "#100d0f", sidebar: "#171316", titlebar: "#191518",
        line: "#3a2f35", borderStrong: "#63515a", ink: "#f7eef2", muted: "#c4b2ba", dim: "#9e8c94",
        accent: "#f97316", onAccent: "#240d02", accentInk: "#fdba74", accentSoft: "#3c2416",
        green: "#34b378", okInk: "#6ee7b7", greenSoft: "#173328", amber: "#fbbf24", amberSoft: "#3c2f16", red: "#ff6b7a", redSoft: "#421e26"
    }, {
        id: "nord-day", name: "北欧雪松", description: "雪雾冷灰 · 冰川蓝灰", dark: false,
        base: "#eceff4", surface: "#f8fafc", elevated: "#e5e9f0", recessed: "#eff3f8", sidebar: "#d8dee9", titlebar: "#f1f4f9",
        line: "#cbd3df", borderStrong: "#9eabbe", ink: "#2e3440", muted: "#4c566a", dim: "#5e6a80",
        accent: "#5e81ac", onAccent: "#ffffff", accentInk: "#3f628c", accentSoft: "#dce6f2",
        green: "#2f855a", okInk: "#226b47", greenSoft: "#e1f0e8", amber: "#9c6313", amberSoft: "#faeccd", red: "#b83242", redSoft: "#fae3e6"
    }, {
        id: "sage-lab", name: "浅青实验室", description: "无尘薄荷 · 洁净室青绿", dark: false,
        base: "#ebf2ef", surface: "#f9fcfb", elevated: "#e3eeea", recessed: "#f0f7f4", sidebar: "#12322d", titlebar: "#f6fbf9",
        line: "#c7dcd5", borderStrong: "#95bbb0", ink: "#122b26", muted: "#3f6058", dim: "#4d6d65",
        accent: "#0f766e", onAccent: "#ffffff", accentInk: "#0d645d", accentSoft: "#d5efe9",
        navInk: "#dcf2ec", navMuted: "#97bdb3", navActive: "#1d4b44", navAccent: "#6ee7d4",
        navLine: "#234a43", navAlert: "#ffa3ad", navAlertSoft: "#422029", navWarn: "#f5c57a",
        green: "#16804d", okInk: "#0f6b3e", greenSoft: "#dff2e7", amber: "#8d5b10", amberSoft: "#fcf0d2", red: "#b43245", redSoft: "#fce5e8"
    }, {
        id: "sand-studio", name: "暖沙陶土", description: "暖灰砂岩 · 陶土橙棕", dark: false,
        base: "#f2ede6", surface: "#fcfaf7", elevated: "#eae3d9", recessed: "#f6f1ea", sidebar: "#2a231e", titlebar: "#f7f3ed",
        line: "#d7cdc0", borderStrong: "#b3a390", ink: "#28211b", muted: "#5c5045", dim: "#6c5f53",
        accent: "#c25e2a", onAccent: "#ffffff", accentInk: "#a54a1c", accentSoft: "#f7e2d5",
        navInk: "#f3ece4", navMuted: "#bfb2a4", navActive: "#44372e", navAccent: "#f6b28b",
        navLine: "#433830", navAlert: "#ffa6a6", navAlertSoft: "#4a2525", navWarn: "#f4c472",
        green: "#2f7d52", okInk: "#21633f", greenSoft: "#e2f0e6", amber: "#8c560d", amberSoft: "#faecd0", red: "#b0323e", redSoft: "#fbe4e6"
    }, {
        id: "blue-collage", name: "蓝调剪影", description: "银发少女 · 都市拼贴", dark: true,
        wallpaper: "wallpapers/blue-collage.png",
        base: "#101725", surface: "#1a2333", elevated: "#222e43", recessed: "#121a29", sidebar: "#131c2d", titlebar: "#172134",
        line: "#394760", borderStrong: "#586e90", ink: "#f2f6ff", muted: "#c5d3eb", dim: "#b0c1db",
        accent: "#94b6ff", onAccent: "#111e34", accentInk: "#b3cdff", accentSoft: "#293855",
        green: "#51b693", okInk: "#93e8c5", greenSoft: "#203b34", amber: "#ffd28b", amberSoft: "#413425", red: "#ffa7b1", redSoft: "#462c37"
    }, {
        id: "sakura-station", name: "樱夜站台", description: "雨后电车 · 暮色樱花", dark: true,
        wallpaper: "wallpapers/sakura-station.png",
        base: "#1c1726", surface: "#2a2231", elevated: "#352b3c", recessed: "#211c29", sidebar: "#211a2a", titlebar: "#292130",
        line: "#4c3e53", borderStrong: "#736079", ink: "#fbf2f8", muted: "#e2cdda", dim: "#c7afc4",
        accent: "#ebaabe", onAccent: "#321d2b", accentInk: "#ffc3d5", accentSoft: "#48313e",
        green: "#63ba9b", okInk: "#9cddc6", greenSoft: "#263c35", amber: "#f8ca8d", amberSoft: "#443528", red: "#ffaaa3", redSoft: "#472c31"
    }, {
        id: "comet-sky", name: "星夜彗光", description: "深蓝星空 · 青紫彗尾", dark: true,
        wallpaper: "wallpapers/comet-sky.jpg",
        base: "#101b2b", surface: "#172838", elevated: "#203346", recessed: "#101e2d", sidebar: "#142233", titlebar: "#17283b",
        line: "#344d65", borderStrong: "#55738f", ink: "#eff8ff", muted: "#c0d8e9", dim: "#a6bfce",
        accent: "#7ee2f2", onAccent: "#102631", accentInk: "#9aeaff", accentSoft: "#223f50",
        green: "#5fba9b", okInk: "#96e2bf", greenSoft: "#213a34", amber: "#f9ce85", amberSoft: "#403427", red: "#ffa9b7", redSoft: "#432c39"
    }, {
        id: "street-graffiti", name: "街头涂鸦", description: "银发贝雷帽 · 涂鸦潮酷", dark: true,
        wallpaper: "wallpapers/street-graffiti.jpg",
        base: "#10161f", surface: "#17202d", elevated: "#202c3d", recessed: "#0d121a", sidebar: "#111822", titlebar: "#141c28",
        line: "#2f4156", borderStrong: "#4f6885", ink: "#eef5fc", muted: "#bacce0", dim: "#97aec7",
        accent: "#56d4f0", onAccent: "#0b222e", accentInk: "#8be6fa", accentSoft: "#1a384a",
        green: "#45c493", okInk: "#82ecc0", greenSoft: "#17382e", amber: "#ffd07b", amberSoft: "#3f321e", red: "#ff8ea6", redSoft: "#45232e"
    }, {
        id: "azure-gaze", name: "蔚蓝瞳光", description: "深蓝墨流 · 橙焰星瞳", dark: true,
        wallpaper: "wallpapers/azure-gaze.jpg",
        base: "#0c1322", surface: "#121c30", elevated: "#1a2842", recessed: "#0a101d", sidebar: "#0e1628", titlebar: "#101a2d",
        line: "#283c5e", borderStrong: "#466391", ink: "#edf4ff", muted: "#b7cbe6", dim: "#94add0",
        accent: "#60b4ff", onAccent: "#091b30", accentInk: "#91ceff", accentSoft: "#1a3254",
        green: "#45c49b", okInk: "#82ecc8", greenSoft: "#173832", amber: "#ffb463", amberSoft: "#422d1a", red: "#ff8c9e", redSoft: "#44222c"
    }, {
        id: "asuka-shadow", name: "暮影明日香", description: "侧身光影 · 暖橘绯红", dark: true,
        wallpaper: "wallpapers/asuka-shadow.jpg",
        base: "#191311", surface: "#241b18", elevated: "#302420", recessed: "#140f0d", sidebar: "#1d1613", titlebar: "#211815",
        line: "#4a3832", borderStrong: "#73584f", ink: "#fbf2ed", muted: "#dbc7bd", dim: "#b8a196",
        accent: "#ff9a6c", onAccent: "#2b1308", accentInk: "#ffbe9e", accentSoft: "#472c22",
        green: "#5bc28c", okInk: "#93e6b8", greenSoft: "#1e3a2b", amber: "#ffd47d", amberSoft: "#45361d", red: "#ff8686", redSoft: "#4a2323"
    }, {
        id: "ink-newspaper", name: "墨发报墙", description: "黑长直校服 · 报纸剪影", dark: true,
        wallpaper: "wallpapers/ink-newspaper.jpg",
        base: "#11161f", surface: "#19202d", elevated: "#222c3d", recessed: "#0e121a", sidebar: "#131924", titlebar: "#161d29",
        line: "#334054", borderStrong: "#546782", ink: "#f0f5fc", muted: "#c0cde0", dim: "#9daec4",
        accent: "#82c8ff", onAccent: "#0e2033", accentInk: "#aeddff", accentSoft: "#213650",
        green: "#4ec295", okInk: "#8ae8c2", greenSoft: "#193930", amber: "#ffd180", amberSoft: "#403420", red: "#ff94a8", redSoft: "#452630"
    }, {
        id: "crimson-katana", name: "绯月寒刃", description: "白发太刀 · 樱舞绯月", dark: true,
        wallpaper: "wallpapers/crimson-katana.jpg",
        base: "#171116", surface: "#221920", elevated: "#2e222b", recessed: "#130e12", sidebar: "#1a1319", titlebar: "#1e161d",
        line: "#4a3644", borderStrong: "#735469", ink: "#fcf2f7", muted: "#dec6d4", dim: "#baa0b0",
        accent: "#ffa3b8", onAccent: "#2e1019", accentInk: "#ffc4d2", accentSoft: "#472633",
        green: "#5ac297", okInk: "#94e8c4", greenSoft: "#1d3a31", amber: "#ffd385", amberSoft: "#453521", red: "#ff8599", redSoft: "#4c222d"
    }, {
        id: "violet-slash", name: "雷影紫刃", description: "紫电拔刀 · 幻紫绯云", dark: true,
        wallpaper: "wallpapers/violet-slash.jpg",
        base: "#151122", surface: "#1f1932", elevated: "#2a2244", recessed: "#110e1c", sidebar: "#181327", titlebar: "#1c162e",
        line: "#443766", borderStrong: "#6b579c", ink: "#f5f0ff", muted: "#ccc2e6", dim: "#a89cc7",
        accent: "#d499ff", onAccent: "#210e36", accentInk: "#e5bfff", accentSoft: "#3c285e",
        green: "#56c79c", okInk: "#90ecc8", greenSoft: "#1b3b34", amber: "#ffd085", amberSoft: "#423322", red: "#ff8cb3", redSoft: "#4b2338"
    }, {
        id: "sky-mirror-train", name: "天空海镜", description: "海上列车 · 晴空白云", dark: true,
        wallpaper: "wallpapers/sky-mirror-train.jpg",
        base: "#0d1a2b", surface: "#13243b", elevated: "#1b314f", recessed: "#0a1524", sidebar: "#0f1e32", titlebar: "#122238",
        line: "#2a496e", borderStrong: "#4874a6", ink: "#eff7ff", muted: "#bdd7f2", dim: "#97b9db",
        accent: "#66c7ff", onAccent: "#092133", accentInk: "#99dcff", accentSoft: "#183a59",
        green: "#47c79a", okInk: "#85edc7", greenSoft: "#163b33", amber: "#ffd27d", amberSoft: "#40341e", red: "#ff94a3", redSoft: "#452530"
    }, {
        id: "seaside-bookstore", name: "临海书屋", description: "碧海晴天 · 花藤书店", dark: true,
        wallpaper: "wallpapers/seaside-bookstore.jpg",
        base: "#0c1b21", surface: "#12262e", elevated: "#1a343f", recessed: "#09161b", sidebar: "#0e1f26", titlebar: "#11232b",
        line: "#274c59", borderStrong: "#42778a", ink: "#eef9fc", muted: "#b7d8e0", dim: "#93bac4",
        accent: "#58d8e8", onAccent: "#072229", accentInk: "#8eeaf5", accentSoft: "#153d47",
        green: "#48c793", okInk: "#86ecc0", greenSoft: "#153b2f", amber: "#ffd07d", amberSoft: "#3f331d", red: "#ff908f", redSoft: "#452429"
    }, {
        id: "summer-coastal", name: "夏日海景车", description: "车窗花海 · 仲夏晴波", dark: true,
        wallpaper: "wallpapers/summer-coastal.jpg",
        base: "#0f1c26", surface: "#162734", elevated: "#1f3545", recessed: "#0c1720", sidebar: "#12202b", titlebar: "#152531",
        line: "#2e4c61", borderStrong: "#4d7694", ink: "#f0f8ff", muted: "#bed6e6", dim: "#9ab7cc",
        accent: "#74cdf5", onAccent: "#0a2230", accentInk: "#a3e0fc", accentSoft: "#1b3b50",
        green: "#4ec496", okInk: "#8ae8c2", greenSoft: "#173a30", amber: "#ffd382", amberSoft: "#403420", red: "#ff94a0", redSoft: "#45252e"
    }, {
        id: "starry-town", name: "彗星夜镇", description: "群山灯火 · 你的名字", dark: true,
        wallpaper: "wallpapers/starry-town.jpg",
        base: "#0b1221", surface: "#111b30", elevated: "#182642", recessed: "#080e1a", sidebar: "#0d1526", titlebar: "#10192c",
        line: "#263a5c", borderStrong: "#426091", ink: "#edf4ff", muted: "#b6cbe6", dim: "#91abc9",
        accent: "#8cc8ff", onAccent: "#0b1d33", accentInk: "#b5ddff", accentSoft: "#1c3354",
        green: "#4bc29a", okInk: "#88e8c6", greenSoft: "#163832", amber: "#ffd282", amberSoft: "#3f321e", red: "#ff94aa", redSoft: "#442330"
    }
];

var workbenchThemeGroups = [
    { id: "solid", name: "纯色主题", choices: workbenchPalettes.filter(p => !p.wallpaper) },
    { id: "background", name: "背景主题", choices: workbenchPalettes.filter(p => p.wallpaper) }
];

function workbenchPalette(id) {
    return workbenchPalettes.find(p => p.id === id) || workbenchPalettes[0];
}
