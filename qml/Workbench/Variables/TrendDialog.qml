pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Dialogs
import Workbench.Primitives
import "../../../remote/trend-plot.js" as Plot

Popup {
    id: chart
    objectName:"trendDialog"
    required property var workspace
    required property var theme
    readonly property var live:workspace.live
    property var keys:[]
    property var choices:[]
    property int span:600
    property double until:0
    property var data:null
    property var cursors:[]
    property string status:""
    property string ticket:""
    property bool saving:false
    property string exportResult:""
    property int revision:0
    property int pendingRevision:0
    parent:Overlay.overlay
    width:Math.min(1000,(parent?.width||940)-32)
    height:Math.min(795,(parent?.height||690)-36)
    anchors.centerIn:parent
    modal:true;focus:true;padding:18
    background:Rectangle {color:chart.theme.surface;radius:10;border.color:chart.theme.borderStrong}
    component Caption:Text {
        textFormat:Text.PlainText;color:chart.theme.muted;font.family:chart.theme.font
        font.pixelSize:13;elide:Text.ElideRight;verticalAlignment:Text.AlignVCenter
    }
    component Action:VarAction {theme:chart.theme;pad:10}
    function showPoint(key){
        keys=[key];until=0;span=600;exportResult=""
        open()
        reset()
    }
    function reset(){
        ++revision
        choices=workspace.variableRows.filter(r=>live.chartable(r)&&!keys.includes(r.key)).map(r=>({
            key:r.key,text:(live.device(r)?.name||"")+" · "+r.name+" · "+r.address}))
        cursors=[];data=null
        canvas.requestPaint()
        refresh.stop()
        if(!ticket)query("")
    }
    function query(file){
        if(ticket || !visible)return
        saving=!!file
        if(saving)exportResult="正在导出…"
        if(!data)status="正在读取历史…"
        pendingRevision=revision
        ticket=live.trendQuery("desktop",keys,span,saving&&data?data.until:until,saving,file)
        if(!ticket){status="暂无可用历史，请检查工程和选中变量";exportResult="";return}
        resultTimer.start()
    }
    onClosed:{refresh.stop();data=null}
    Timer {
        id:resultTimer;interval:90;repeat:true
        onTriggered:{
            const result=chart.live.trends.take("desktop",chart.ticket)
            if(result.pending)return
            stop()
            chart.ticket=""
            if(!chart.visible)return
            if(chart.pendingRevision!==chart.revision){chart.query("");return}
            if(result.error){chart.status=result.error;chart.exportResult=""}
            else if(chart.saving)chart.exportResult="已导出 "+result.count+" 条记录"
            else {
                chart.data=result
                const time=t=>Qt.formatDateTime(new Date(t),"MM-dd HH:mm:ss")
                chart.status=time(result.from)+" — "+time(result.until)+"   ·   "+result.count+" 条"
                canvas.requestPaint()
            }
            if(!chart.until)refresh.restart()
        }
    }
    Timer {id:refresh;interval:chart.span===600?1000:chart.span===3600?4000:15000;onTriggered:chart.query("")}
    Dialogs.FileDialog {
        id:csv;title:"导出原始趋势数据";nameFilters:["CSV (*.csv)"];defaultSuffix:"csv";fileMode:Dialogs.FileDialog.SaveFile
        onAccepted:chart.query(selectedFile)
        onRejected:if(!chart.until)refresh.restart()
    }
    contentItem:ColumnLayout {
        spacing:10
        RowLayout {
            Caption {text:"变量趋势";font.pixelSize:19;font.bold:true;color:chart.theme.ink}
            Caption {Layout.fillWidth:true;text:(chart.until?"已暂停":"实时")+"   ·   "+chart.status}
            Action {text:"导出 CSV";primary:true;enabled:!chart.ticket && !!chart.data;onClicked:{refresh.stop();csv.open()}}
            Action {text:"关闭";onClicked:chart.close()}
        }
        RowLayout {
            spacing:6
            Repeater {
                model:[600,3600,86400]
                delegate:Action {
                    required property int modelData
                    required property int index
                    text:["10 分钟","1 小时","24 小时"][index]
                    primary:chart.span===modelData
                    onClicked:{chart.span=modelData;chart.until=0;chart.reset()}
                }
            }
            Action {
                text:"上一段"
                enabled:chart.span!==86400 && (!chart.until || chart.until-chart.span*1000>Date.now()-86400000)
                onClicked:{chart.until=(chart.until||Date.now())-chart.span*1000;chart.reset()}
            }
            Action {text:"实时";primary:!chart.until;onClicked:{chart.until=0;chart.reset()}}
            WorkbenchComboBox {
                id:choice;objectName:"trendCompare";theme:chart.theme
                Layout.fillWidth:true;Layout.minimumWidth:100
                enabled:chart.keys.length<4 && chart.choices.length>0
                model:chart.choices;textRole:"text";displayText:"＋ 对比变量 · "+chart.keys.length+"/4"
                onActivated:index=>{chart.keys=chart.keys.concat([chart.choices[index].key]);chart.reset()}
            }
        }
        RowLayout {
            visible:chart.keys.length>1
            Repeater {
                model:chart.keys.slice(1)
                delegate:Action {
                    required property string modelData
                    text:(chart.workspace.rowFor(modelData)?.name||"变量")+"  ×"
                    Layout.maximumWidth:Math.max(100,(chart.width-56)/3)
                    onClicked:{chart.keys=chart.keys.filter(k=>k!==modelData);chart.reset()}
                }
            }
        }
        Rectangle {
            Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:150
            radius:6;color:chart.theme.elevated
            Canvas {
                id:canvas;objectName:"trendPlot";anchors.fill:parent
                onWidthChanged:requestPaint()
                onHeightChanged:requestPaint()
                onPaint:Plot.plotTrend(getContext("2d"),width,height,chart.data,chart.cursors,{
                    ink:String(chart.theme.ink),muted:String(chart.theme.muted),grid:String(chart.theme.line),
                    colors:[String(chart.theme.accentInk),String(chart.theme.okInk),"#af77d4","#db8343"],
                    write:String(chart.theme.amber),alarm:String(chart.theme.red)})
                MouseArea {
                    anchors.fill:parent;cursorShape:Qt.CrossCursor
                    onClicked:mouse=>{
                        if(!chart.data)return
                        if(!chart.until){chart.until=chart.data.until;refresh.stop();++chart.revision}
                        const t=Plot.trendStamp(chart.data,mouse.x,width)
                        chart.cursors=chart.cursors.length===2?[t]:chart.cursors.concat([t])
                        canvas.requestPaint()
                    }
                }
            }
        }
        Caption {text:Plot.trendCursors(chart.data,chart.cursors);color:chart.theme.accentInk;Layout.fillWidth:true}
        Caption {text:Plot.trendEvents(chart.data);visible:!!text;Layout.fillWidth:true;maximumLineCount:3}
        Caption {text:chart.live.trends?.problem||chart.exportResult;visible:!!text;Layout.fillWidth:true}
    }
}
