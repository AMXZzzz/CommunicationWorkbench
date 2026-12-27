pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import Workbench.Primitives
import QtQuick.Layouts

Item {
    id:root
    objectName:"settingsPage"
    property var trends:null
    signal historySaved(string message)
    property var remoteAccess:null
    property var appUpdater:null
    required property var theme
    property var pluginProblems: []
    property string projectPath: ""
    property string logDirectory: ""
    property string backupDirectory: ""
    property string saveProblem: ""
    property bool readableProject: true
    property string closeAction: "ask"
    property int onlineCount: 0
    signal transferProject(bool importing)
    signal importWeb()
    signal quarantineProject()
    signal chooseCloseAction(string action)
    signal openTasks()
    signal chooseTheme(string key)
    signal navigate(string page)
    signal notify(string message, string level)
    property int selected:0
    readonly property var sections:[
        {name:"通讯引擎",sub:"工程文件与连接状态",tone:saveProblem?"err":onlineCount>0?"ok":""},
        {name:"界面外观",sub:theme.colors.name,tone:"info"},
        {name:"点表配置",sub:"变量定义 · JSON 交换",tone:""},
        {name:"关于与更新",sub:appUpdater?.updateAvailable ? ("发现新版 v"+appUpdater.latestVersion) : appUpdater?.currentVersion ? "v"+appUpdater.currentVersion : "版本信息不可用",tone:appUpdater?.updateAvailable?"info":appUpdater?.state==="upToDate"?"ok":""},
        {name:"浏览器访问",sub:remoteAccess?.status||"未启用",tone:remoteAccess?.status==="监听中"?"ok":(remoteAccess?.status&&remoteAccess?.status!=="未启用"?"err":"")},
        {name:"访问口令",sub:remoteAccess?.settings.hasPassword?"远程口令已设置":"远程口令未设置",tone:remoteAccess?.settings.hasPassword?"ok":"info"},
        {name:"反向代理",sub:remoteAccess?.settings.proxyEnabled?"已启用":"已关闭",tone:remoteAccess?.settings.proxyEnabled?"ok":""},
        {name:"内网穿透",sub:remoteAccess?.tunnelStatus||"未启用",tone:(remoteAccess?.tunnelStatus||"").includes("已连接")?"ok":(remoteAccess?.tunnelStatus&&remoteAccess?.tunnelStatus!=="未启用"&&remoteAccess?.tunnelStatus!=="正在启动"?"warn":"")},
        {name:"历史采样",sub:trends?.policy?trends.policy.capacityMiB+" MiB · 最长 24 小时":"历史记录不可用",tone:trends?.problem?"err":""}
    ]
    readonly property var information: selected===0 ? [["通讯引擎","Qt / C++"],["设备连接",onlineCount+" 台在线"],["工程文件",projectPath,""],["通讯日志",logDirectory,"按天保存 30 天"],["自动备份",backupDirectory,"每天首次保存，保留 10 份"]]
                 : selected===2 ? [["配置内容","设备变量、读写权限、轮询周期与自由协议分隔符"],["数据格式","JSON"]]
                 : [["应用名称","通讯调试工具"],["界面技术","Qt Quick"],["工程格式","JSON · 版本 1"],
                    ["协议插件",pluginProblems.length?pluginProblems.join("\n"):"程序目录 / plugins"]]
    TextEdit { id:pathClipboard; visible:false; textFormat:TextEdit.PlainText }
    ColumnLayout {
        anchors.fill:parent;spacing:0
        BenchToolbar {theme:root.theme;title:"系统设置";Layout.fillWidth:true
            BenchText {theme:root.theme;secondary:true;Layout.fillWidth:true;text:"工程、通讯与外观"}
            BenchText {theme:root.theme;secondary:true;code:true;text:"Qt / C++"}
        }
        GridLayout {
            Layout.fillWidth:true; Layout.fillHeight:true; Layout.margins:14;columns:root.width<850?1:2;rowSpacing:6;columnSpacing:14
            BenchList {theme:root.theme;heading:"设置项";entries:root.sections;selectedIndex:root.selected;onPicked:index=>root.selected=index;compact:root.width<850;Layout.fillWidth:compact;Layout.preferredWidth:root.width>1000?240:185;Layout.fillHeight:!compact}
            BenchPanel {
                theme:root.theme;Layout.fillWidth:true;Layout.fillHeight:true
                Layout.alignment:Qt.AlignTop
                Layout.maximumHeight:root.selected===0 || root.selected===2 ? content.implicitHeight+2 : Infinity
                color: root.selected === 1 && root.theme.hasWallpaper ? Qt.alpha(root.theme.surface, 0.38) : root.theme.workspacePanel
                ColumnLayout {
                    id:content
                    anchors.fill:parent;anchors.margins:1;spacing:0
                    Rectangle {
                        Layout.fillWidth:true;implicitHeight:42;color:root.theme.elevated
                        BenchText {anchors.left:parent.left;anchors.leftMargin:14;anchors.verticalCenter:parent.verticalCenter;theme:root.theme;text:root.sections[root.selected].name;font.bold:true}
                    }
                    ThemeGallery {
                        visible:root.selected===1;Layout.fillWidth:true;Layout.fillHeight:true;Layout.margins:14
                        theme:root.theme
                        onChooseTheme:key=>root.chooseTheme(key)
                    }
                    HistorySettings {
                        visible:root.selected===8
                        Layout.fillWidth:true;Layout.fillHeight:true
                        theme:root.theme;store:root.trends
                        onSaved:message=>root.historySaved(message)
                    }
                    RemoteSettings {
                        visible:root.selected>=4 && root.selected<8; section:Math.max(0,Math.min(3,root.selected-4))
                        Layout.fillWidth:true; Layout.fillHeight:true; theme:root.theme; access:root.remoteAccess
                        onPasswordRequested:root.selected=5
                    }
                    FormViewport {
                        id:informationView
                        objectName:"settingsInformation"
                        Connections {
                            target:root
                            function onSelectedChanged(){informationView.contentY=0}
                        }
                        visible:root.selected<4 && root.selected!==1
                        Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:0;spacing:0
                        Repeater {
                            model:root.selected===1||root.selected>=4?[]:root.information
                            delegate:Rectangle {
                                id:setting
                                required property var modelData
                                readonly property bool isPath:modelData.length>2
                                Layout.fillWidth:true;implicitHeight:49;color:root.theme.surface
                                Rectangle {anchors.bottom:parent.bottom;width:parent.width;height:1;color:root.theme.line}
                                RowLayout {anchors.fill:parent;anchors.leftMargin:16;anchors.rightMargin:16
                                    BenchText {theme:root.theme;secondary:true;Layout.preferredWidth:110;text:setting.modelData[0]}
                                    ColumnLayout {
                                        Layout.fillWidth:true;Layout.minimumWidth:0;spacing:1
                                        BenchText {
                                            theme:root.theme;Layout.fillWidth:true;Layout.minimumWidth:0
                                            text:setting.modelData[1] || "—"
                                            elide:setting.isPath ? Text.ElideMiddle : Text.ElideRight
                                            HoverHandler {id:pathHover}
                                            ToolTip.visible:pathHover.hovered && truncated
                                            ToolTip.delay:350;ToolTip.text:text
                                        }
                                        BenchText {visible:!!text;theme:root.theme;secondary:true;font.pixelSize:11;text:setting.modelData[2]||""}
                                    }
                                    ShellButton {
                                        objectName:"copyPath_"+setting.modelData[0]
                                        visible:setting.isPath && !!setting.modelData[1]
                                        theme:root.theme;text:"复制路径";Accessible.name:"复制"+setting.modelData[0]+"路径"
                                        onClicked:{
                                            pathClipboard.text=setting.modelData[1]
                                            pathClipboard.selectAll();pathClipboard.copy()
                                            root.notify("已复制"+setting.modelData[0]+"路径","INF")
                                        }
                                    }
                                }
                            }
                        }
                        Rectangle {
                            visible:root.selected===0
                            Layout.fillWidth:true;implicitHeight:52;color:root.theme.surface
                            Rectangle {anchors.bottom:parent.bottom;width:parent.width;height:1;color:root.theme.line}
                            RowLayout {anchors.fill:parent;anchors.leftMargin:16;anchors.rightMargin:16;spacing:10
                                BenchText {theme:root.theme;secondary:true;Layout.preferredWidth:110;text:"关闭按钮行为"}
                                WorkbenchComboBox {
                                    objectName:"settingsCloseAction"
                                    theme:root.theme
                                    Layout.preferredWidth:210
                                    Accessible.name:"关闭按钮行为"
                                    model:["每次关闭时询问","最小化到系统托盘","直接退出程序"]
                                    currentIndex:Math.max(0,["ask","tray","exit"].indexOf(root.closeAction))
                                    onActivated:i=>root.chooseCloseAction(["ask","tray","exit"][i] || "ask")
                                }
                                BenchText {Layout.fillWidth:true;theme:root.theme;secondary:true;font.pixelSize:11;text:"托盘驻留期间设备连接与手机浏览器访问保持运行"}
                            }
                        }
                        RowLayout {
                            objectName:"settingsTasks"
                            visible: root.selected === 0
                            Layout.fillWidth: true
                            Layout.margins: 16
                            spacing: 10
                            BenchText { theme: root.theme; secondary: true; Layout.preferredWidth: 110; text: "后台任务" }
                            ShellButton {theme:root.theme;text:"运行中心";onClicked:root.openTasks()}
                            BenchText { theme: root.theme; secondary: true; Layout.fillWidth: true; text: "查看任务状态与执行记录" }
                        }
                        UpdatePanel {
                            visible:root.selected===3
                            Layout.fillWidth:true
                            Layout.margins:14
                            theme:root.theme
                            updater:root.appUpdater
                            onNotify:(msg,lvl)=>root.notify(msg,lvl)
                        }
                    }
                    BenchText {visible:root.selected===0 && root.saveProblem.length>0;Layout.fillWidth:true;Layout.margins:10;theme:root.theme;color:root.theme.red;text:root.saveProblem;wrapMode:Text.Wrap}
                    ShellButton {
                        objectName:"quarantineCorruptButton"
                        visible:root.selected===0 && !root.readableProject && root.saveProblem.length>0
                        Layout.leftMargin:10; Layout.bottomMargin:4
                        theme:root.theme; danger:true; text:"隔离损坏工程并新建空工程"
                        onClicked:root.quarantineProject()
                    }
                    Rectangle {
                        objectName:"settingsActions"
                        visible:root.selected===0 || root.selected===2
                        Layout.fillWidth:true;implicitHeight:actions.implicitHeight+24;color:root.theme.elevated
                        Rectangle {width:parent.width;height:1;color:root.theme.line}
                        Flow {
                            id:actions
                            x:16;y:12;width:Math.max(0,parent.width-32);spacing:8
                            ShellButton {theme:root.theme;glyph:root.selected===0?"devices":"variables";text:root.selected===0?"打开设备管理":"打开变量点表";onClicked:root.navigate(root.selected===0?"devices":"variables")}
                            ShellButton {theme:root.theme;visible:root.selected===0;text:"导入工程";onClicked:root.transferProject(true)}
                            ShellButton {theme:root.theme;visible:root.selected===0;text:"迁移 Web 工程";onClicked:root.importWeb()}
                            ShellButton {theme:root.theme;visible:root.selected===0;text:"导出工程";onClicked:root.transferProject(false)}
                            ShellButton {theme:root.theme;visible:root.selected===0 && root.logDirectory!=="";glyph:"folder";text:"打开日志目录";onClicked:Qt.openUrlExternally("file:///"+root.logDirectory)}
                            ShellButton {theme:root.theme;visible:root.selected===0 && root.backupDirectory!=="";glyph:"folder";text:"打开备份目录";onClicked:Qt.openUrlExternally("file:///"+root.backupDirectory)}
                        }
                    }
                }
            }
        }
    }
}
