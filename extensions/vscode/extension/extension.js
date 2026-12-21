'use strict'
const vscode = require('vscode')
const net = require('node:net')
const fs = require('node:fs/promises')
const path = require('node:path')
const crypto = require('node:crypto')
const {registerEvents,solutionDir} = require('./eventLinks')
const {projectFile,registerProjectMenu} = require('./projectMenu')
const {window, workspace, commands} = vscode
const prefix = 'workbenchQt.'
const exclude = '**/{bin,obj,.git}/**'

function request(root, data) {
    const key = crypto.createHash('sha256').update(root.replaceAll('\\','/').replace(/^[a-z]:/,d=>d.toUpperCase())).digest('hex').slice(0,24)
    return new Promise((resolve,reject)=>{
        const socket = net.connect('\\\\.\\pipe\\CommunicationWorkbench-'+key)
        const fail = () => reject(Error('Qt 未响应，请以工程师账号打开对应现场工程的「扩展开发」。'))
        let response = ''
        socket.setEncoding('utf8')
        socket.setTimeout(data.op==='list'?2500:120000,()=>socket.destroy())
        socket.once('connect',()=>socket.write(JSON.stringify(data)+'\n'))
        socket.on('data',text=>{
            response += text
            if(!response.includes('\n'))return
            socket.end()
            try {
                const result = JSON.parse(response)
                if(result.error)reject(Error(result.error))
                else resolve(result)
            } catch(e){ reject(e) }
        })
        socket.once('error',fail)
        socket.once('close',fail)
    })
}

function tree(label,contextValue,icon,description,children,data={}) {
    const item = new vscode.TreeItem(label, children?.length ? vscode.TreeItemCollapsibleState.Collapsed : vscode.TreeItemCollapsibleState.None)
    Object.assign(item,{iconPath:new vscode.ThemeIcon(icon),contextValue,description,children},data)
    return item
}

function expand(devices) {
    return devices.map(d=>tree(d.name,'device','server',d.protocol,d.points.map(p=>{
        const expr='Devices.'+d.alias+'.'+p.alias
        const type=p.decimals>0 && /^U?Int/.test(p.kind)?'decimal':p.kind
        const item=tree(p.name,'point','symbol-variable',type+' · '+p.address+' · '+p.access,null,{device:d.id,key:p.key,expr,access:p.access})
        item.tooltip=expr
        return item
    }),{device:d.id,alias:d.alias}))
}

async function resolveItem(devices) {
    const editor = window.activeTextEditor
    if(!editor)return
    const {document,selection}=editor
    const results=await commands.executeCommand('vscode.executeDefinitionProvider',document.uri,selection.active)
    for(const def of results||[]){
        const uri=def.targetUri||def.uri
        if(path.basename(uri.fsPath)!=='Workbench.g.cs')continue
        const line=(def.targetSelectionRange||def.range).start.line
        const declaration=(await workspace.openTextDocument(uri)).lineAt(line).text
        const key=declaration.match(/GetById\(("(?:\\.|[^"\\])*")\)/)
        if(key)return devices.flatMap(d=>d.children).find(p=>p.key===JSON.parse(key[1]))
        const alias=declaration.match(/static Route\d+ @(\S+) =>/)
        if(alias)return devices.find(d=>d.alias===alias[1])
    }
    const word=document.getWordRangeAtPosition(selection.active,/[\w\u4e00-\u9fff.]+/)
    if(word){
        const parts=document.getText(word).split('.')
        if(parts[0]==='Devices'){
            const device=devices.find(d=>d.alias===parts[1])
            if(device && parts.length>=3)return device.children.find(p=>p.expr===parts.slice(0,3).join('.'))
            return device
        }
    }
}

async function insert(item,action) {
    const editor=window.activeTextEditor
    if(!editor || editor.document.languageId!=='csharp')throw Error('请先打开目标 C# 源文件')
    const name=item.expr
    let snippet
    if(action==='write'){
        if(item.access==='RO')throw Error('该变量只读')
        snippet='await '+name+(item.access==='RAW'?'.SendAsync(':'.WriteAsync(')+'${1:value});'
    }else{
        if(item.access==='WO')throw Error('该变量只写')
        if(action==='read')snippet='var ${1:value} = await '+name+'.ReadAsync();'
        else if(item.access==='RAW')snippet=name+'.FrameReceived += ${1:barcode} => Log.Info(${1});\nawait '+name+'.StartAsync();'
        else snippet=name+'.ValueChanged += ${1:value} => Log.Info(${1}.ToString());'
    }
    await editor.insertSnippet(new vscode.SnippetString(snippet))
}

async function activate(context){
    const uri=workspace.workspaceFile
    if(!workspace.isTrusted || uri?.scheme!=='file' || path.basename(uri.fsPath)!=='Workbench.code-workspace')return
    const root=path.dirname(uri.fsPath)
    const catalog=path.join(root,'devices.json')
    try { await fs.access(catalog) } catch { return }
    const notify=new vscode.EventEmitter()
    const output=window.createOutputChannel('通讯调试工具')
    const send=(op,id,extra)=>request(root,{op,id,...extra})
    const folders=()=> (workspace.workspaceFolders||[]).filter(solutionDir)
    const runProjectCommand=registerProjectMenu(context,folders)
    let devices=[],projectItems=[],groups=[],events=[],refreshId=0
    function render(){
        groups=[tree('扩展工程','solutions','layers',''+projectItems.length,projectItems),
            tree('现场设备','group','server',''+devices.length,devices),tree('事件','eventGroup','radio-tower',''+events.length,events)]
        notify.fire()
    }
    async function refresh() {
        const ticket=++refreshId
        const [raw,status]=await Promise.all([fs.readFile(catalog,'utf8'),send('list').catch(()=>null)])
        if(ticket!==refreshId)return
        devices=expand(JSON.parse(raw))
        projectItems=folders().map(folder=>{
            const name=path.basename(folder.uri.fsPath)
            const state=status?.projects.find(p=>p.id===name)?.state||'未连接'
            return tree(name,'project',state==='运行中'?'play-circle':'project',state,null,{folder,project:name})
        })
        render()
    }
    const report=e=>window.showErrorMessage('Workbench · '+e.message)
    const links=registerEvents(context,folders,tree,items=>{events=items;render()},report)
    const watch=workspace.createFileSystemWatcher(new vscode.RelativePattern(vscode.Uri.file(root),'devices.json'))
    let timer
    const later=()=>{clearTimeout(timer);timer=setTimeout(()=>refresh().catch(report),450)}
    context.subscriptions.push(output,notify,watch,watch.onDidChange(later),watch.onDidCreate(later),
        workspace.onDidChangeWorkspaceFolders(later),
        {dispose:()=>clearTimeout(timer)},
        window.registerTreeDataProvider('workbenchQt.projects',{onDidChangeTreeData:notify.event,getTreeItem:i=>i,getChildren:item=>item?item.children:groups}))
    async function run(action,item,selection){
        if(action.startsWith('csharp.')){
            // Ctrl+Shift+B supplies no resource. A context click always takes precedence.
            if(action==='csharp.buildSolution' && item===undefined){
                const active=window.activeTextEditor?.document.uri
                if(active?.scheme==='file')item=workspace.getWorkspaceFolder(active)?.uri
            }
            return runProjectCommand(action.slice('csharp.'.length),item,selection)
        }
        if(action==='refresh')return Promise.all([refresh(),links.refresh()])
        if(action==='registration')return links.registration(item?.site)
        if(action==='openTopics')return links.openTopics(typeof item==='string'?item:item?.contextValue==='topic'?item.label:undefined)
        if(action==='new')return send('new')
        if(action==='monitorEvents'){
            const topic=item?.contextValue==='eventGroup'?'':item?.contextValue==='topic'?item.label:
                item?.site?.name || links.nameAt(window.activeTextEditor) || ''
            return send('monitorEvents',undefined,{topic})
        }
        if(action==='findEvent'){
            const editor=window.activeTextEditor
            const label=item?.contextValue==='topic'?item.label:links.nameAt(editor)||editor?.document.getText(editor.selection)
            const topic=label || await window.showInputBox({prompt:'事件名'})
            if(links.has(topic))return links.owners(topic)
            if(topic){
                const name=topic.replace(/[.*+?^$()|[\]\\]/g,'\\$&')
                const query='@?'+name+'\\s*\\.\\s*(Publish|Subscribe)|"'+name+'"'
                await commands.executeCommand('workbench.action.findInFiles',{query,filesToInclude:'**/*.cs',filesToExclude:exclude,isRegex:true,isCaseSensitive:true})
            }
            return
        }
        if(['locate','copy','read','write','event'].includes(action)){
            const target=item?.device?item:await resolveItem(devices)
            if(!target)throw Error('请在设备或变量名称上使用，或从现场设备树选择。')
            if(action==='locate')return send('locate',undefined,{device:target.device,key:target.key})
            if(!target.expr)throw Error('请选择变量')
            if(action==='copy')return vscode.env.clipboard.writeText(target.expr)
            return insert(target,action)
        }
        const origin=item?.fsPath?item:window.activeTextEditor?.document.uri
        let project=item?.project?item:projectItems.find(p=>origin && workspace.getWorkspaceFolder(origin)?.uri.fsPath===p.folder.uri.fsPath)
        if(!project)project=await window.showQuickPick(projectItems.map(p=>({label:p.project,...p})),{placeHolder:'选择扩展工程'})
        if(!project)return
        const {project:id,folder}=project
        if(action==='openProject')return window.showTextDocument(projectFile(folder),{preview:false})
        if(action==='export')return send('export',id)
        if(['start','restart','debug'].includes(action)){
            for(const doc of workspace.textDocuments){
                if(doc.isDirty && workspace.getWorkspaceFolder(doc.uri)?.uri.fsPath===folder.uri.fsPath && !(await doc.save()))
                    throw Error('请先保存 '+doc.fileName)
            }
        }
        if(action==='logs'){
            output.clear()
            output.appendLine((await send('logs',id)).lines.join('\n')||'暂无输出')
            output.show()
            return
        }
        if(action==='debug' && !vscode.extensions.getExtension('ms-dotnettools.csharp'))throw Error('请先安装 Microsoft C# 扩展')
        const result=await window.withProgress({location:vscode.ProgressLocation.Notification,title:'请在 Qt 确认 · '+id},()=>send(action,id)).finally(later)
        if(action==='debug'){
            const ok=await vscode.debug.startDebugging(folder,{type:'coreclr',request:'attach',name:'Workbench · '+id,processId:String(result.pid),justMyCode:true})
            if(!ok)throw Error('调试器未附加，请检查 Microsoft C# 扩展')
        }else window.showInformationMessage('Workbench · '+id+' '+({start:'已启动',restart:'已重启',stop:'已停止'})[action])
    }
    for(const entry of context.extension.packageJSON.contributes.commands)
        context.subscriptions.push(commands.registerCommand(entry.command,(item,selection)=>run(entry.command.slice(prefix.length),item,selection).catch(report)))
    context.subscriptions.push(vscode.debug.onDidTerminateDebugSession(session=>{
        if(session.name.startsWith('Workbench · '))later()
    }))
    await commands.executeCommand('setContext','workbenchQt.active',true)
    void links.refresh()
    await refresh()
}
module.exports={activate,request,expand,resolveItem}
