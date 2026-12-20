'use strict'
const vscode=require('vscode')
const path=require('node:path')
const {workspace,window,commands}=vscode
const {Analyzer,buildGraph}=require('./eventIndex')
const roles={publish:'发布',subscribe:'订阅'}
const excluded='**/{bin,obj,.git,.vs,.vscode}/**'
const ignored=file=>/(^|[\\/])(bin|obj|\.git|\.vs|\.vscode)[\\/]/i.test(file)
const range=pos=>new vscode.Range(pos.line,pos.column,pos.line,pos.column+pos.length)
const caption=site=>roles[site.role]+'  '+(site.method||site.project)
const details=(site,pos)=>path.join(site.project,pos.file)+':'+(pos.line+1)
const shared='Shared/Topics.cs'
const sharedPath=()=>path.join(path.dirname(workspace.workspaceFile.fsPath),shared)
const isShared=uri=>uri?.scheme==='file' && path.relative(sharedPath(),uri.fsPath)===''

// Explorer normally opens <id>/<id>. Showing solution files opens <id> instead.
function solutionDir(folder){
    if(folder.uri.scheme!=='file')return
    const root=path.dirname(workspace.workspaceFile.fsPath)
    const base=folder.uri.fsPath
    const parent=path.dirname(base)
    if(parent===root && path.basename(base).toLowerCase()!=='shared')return base
    if(path.dirname(parent)===root && path.basename(base)===path.basename(parent))return parent
}

async function diskSources(folder){
    const base=folder.uri.fsPath
    const files=await workspace.findFiles(new vscode.RelativePattern(folder,'**/*.cs'),excluded)
    const paths=new Map(files.map(uri=>[path.relative(base,uri.fsPath),uri]))
    // Roslyn identifies the generated catalog by this logical filename.
    paths.set('Workbench.g.cs',vscode.Uri.file(path.join(solutionDir(folder),'Workbench.g.cs')))
    paths.set(shared,vscode.Uri.file(sharedPath()))
    const text=Object.create(null)
    for(const rel of [...paths.keys()].sort()){
        if(ignored(rel) || rel.startsWith('..'+path.sep) || path.isAbsolute(rel))continue
        try{
            text[rel]=Buffer.from(await workspace.fs.readFile(paths.get(rel))).toString('utf8').replace(/^\uFEFF/,'')
        }catch(e){
            if(e.code!=='FileNotFound' && e.code!=='ENOENT')throw e
        }
    }
    return text
}

function registerEvents(context,folders,tree,changed,report){
    const client=new Analyzer()
    const lenses=new vscode.EventEmitter()
    const results=new Map()
    const snapshots=new Map()
    const pending=new Set()
    let graph=buildGraph(results),timer,active=false,disposed=false

    function render(){
        graph=buildGraph(results)
        const items=[...graph.topics.values()].map(topic=>{
            const children=[...topic.publish,...topic.subscribe].map(site=>{
                const pub=site.role==='publish'
                const item=tree(caption(site),pub?'topicPublisher':'topicSubscriber',pub?'arrow-up':'arrow-down',
                    details(site,site.target),null,{site})
                item.command={command:'workbenchQt.openEvent',title:'跳转到关联代码',arguments:[site]}
                item.tooltip=topic.name+' · '+caption(site)+'\n'+details(site,site.target)+
                    (pub?'':'\n订阅位置  '+details(site,site.call))
                return item
            })
            const counts=topic.publish.length+' 个发布方 · '+topic.subscribe.length+' 个订阅方'
            const types=[...topic.types].join(' / ')
            const item=tree(topic.name,'topic',topic.types.size>1?'warning':'radio-tower',
                '['+types+']  '+(children.length?counts:'未使用'),children)
            item.id='workbench.topic.'+topic.name
            if(topic.declaration && !children.length)
                item.command={command:'workbenchQt.openTopics',title:'打开事件定义',arguments:[item.label]}
            item.tooltip=(topic.note||topic.name)+'\n'+counts+(topic.types.size>1?'\n收发类型不一致，请检查 '+types:'')
            return item
        })
        changed(items.sort((a,b)=>Number(!!b.children.length)-Number(!!a.children.length) || a.label.localeCompare(b.label,'zh-CN')))
        lenses.fire()
    }

    // Shared edits invalidate every solution. Keep the last good index visible
    // until analysis completes and discard results superseded by a newer edit.
    async function flush(){
        if(active || disposed)return
        active=true
        try{
            while(pending.size && !disposed){
                const base=pending.values().next().value
                pending.delete(base)
                const folder=folders().find(f=>f.uri.fsPath===base)
                if(!folder)continue
                // Reuse disk text during typing. Unsaved buffers never replace the saved snapshot.
                if(!snapshots.has(base))snapshots.set(base,diskSources(folder))
                const files={...await snapshots.get(base)}
                for(const doc of workspace.textDocuments){
                    if(!doc.isDirty || doc.languageId!=='csharp' || doc.uri.scheme!=='file')continue
                    if(isShared(doc.uri)){files[shared]=doc.getText();continue}
                    if(workspace.getWorkspaceFolder(doc.uri)?.uri.fsPath!==base)continue
                    const rel=path.relative(base,doc.uri.fsPath)
                    if(!ignored(rel) && /\.cs$/i.test(rel))files[rel]=doc.getText()
                }
                if(disposed || pending.has(base))continue
                const result=await client.analyze(files)
                if(!disposed && !pending.has(base) && folders().some(f=>f.uri.fsPath===base))
                    results.set(base,result)
            }
        }catch(e){
            snapshots.clear()
            pending.clear()
            if(!disposed)report(e)
        }finally{
            active=false
            if(!disposed)render()
        }
    }
    function schedule(uri,fromEditor=false){
        if(isShared(uri)){
            if(!fromEditor)snapshots.clear()
            for(const folder of folders())pending.add(folder.uri.fsPath)
            clearTimeout(timer)
            timer=setTimeout(flush,350)
            return
        }
        const containing=workspace.getWorkspaceFolder(uri)
        const folder=folders().find(f=>f.uri.fsPath===containing?.uri.fsPath ||
            path.join(solutionDir(f),'Workbench.g.cs')===uri.fsPath)
        if(!folder || ignored(path.relative(folder.uri.fsPath,uri.fsPath)))return
        if(!fromEditor)snapshots.delete(folder.uri.fsPath)
        pending.add(folder.uri.fsPath)
        clearTimeout(timer)
        timer=setTimeout(flush,350)
    }
    function refresh(){
        const roots=new Set(folders().map(f=>f.uri.fsPath))
        snapshots.clear()
        for(const key of results.keys())if(!roots.has(key))results.delete(key)
        for(const key of roots)pending.add(key)
        clearTimeout(timer)
        return flush()
    }
    function provideCodeLenses(doc){
        const list=[]
        const seen=new Set()
        const sites=isShared(doc.uri)
            ? [...graph.topics.values()].filter(t=>t.declaration).map(t=>({name:t.name,call:t.declaration}))
            : graph.files.get(doc.uri.fsPath)||[]
        for(const site of sites){
            const key=site.call.line+'|'+site.name
            if(seen.has(key) || site.call.line>=doc.lineCount)continue
            seen.add(key)
            const topic=graph.topics.get(site.name)
            for(const role of ['publish','subscribe']){
                const n=topic[role].length
                list.push(new vscode.CodeLens(range(site.call),{
                    title:n+' 个'+roles[role]+'方',
                    tooltip:'「'+topic.name+'」'+(n?'查看'+roles[role]+'方':'未找到'+roles[role]+'方'),
                    command:n?'workbenchQt.eventOwners':'',arguments:[topic.name,role]
                }))
            }
        }
        return list
    }
    async function open(site,registration=false){
        if(!site || !folders().some(f=>f.uri.fsPath===site.root))return
        const pos=registration?site.call:site.target
        const filename=path.join(site.root,pos.file)
        const relative=path.relative(site.root,filename)
        if(!path.isAbsolute(relative) && !relative.startsWith('..'+path.sep) && /\.cs$/i.test(relative))
            await window.showTextDocument(vscode.Uri.file(filename),{selection:range(pos),preview:true})
    }
    async function owners(name,role){
        const topic=graph.topics.get(name)
        if(!topic)return
        const sites=role?topic[role]:[...topic.publish,...topic.subscribe]
        if(!sites.length)return window.showInformationMessage('未找到「'+name+'」的关联代码')
        if(sites.length===1)return open(sites[0])
        const selected=await window.showQuickPick(sites.map(site=>({
            label:caption(site),description:details(site,site.target),site,
            detail:site.role==='subscribe'?'订阅位置  '+details(site,site.call):undefined
        })),{placeHolder:'「'+name+'」选择要跳转的位置',matchOnDescription:true})
        if(selected)await open(selected.site)
    }
    function nameAt(editor){
        if(!editor)return
        const {document,selection}=editor
        if(isShared(document.uri))
            return [...graph.topics.values()].find(t=>t.declaration?.line===selection.active.line)?.name
        const sites=graph.files.get(document.uri.fsPath)||[]
        const hits=sites.filter(s=>selection.active.line>=s.call.line && selection.active.line<=s.endLine)
        return hits.sort((a,b)=>Math.abs(a.call.column-selection.active.character)-Math.abs(b.call.column-selection.active.character))[0]?.name
    }
    const watcher=workspace.createFileSystemWatcher('**/*.cs')
    const root=vscode.Uri.file(path.dirname(workspace.workspaceFile.fsPath))
    const catalogs=workspace.createFileSystemWatcher(new vscode.RelativePattern(root,'*/Workbench.g.cs'))
    const onDoc=doc=>{if(doc.languageId==='csharp')schedule(doc.uri)}
    context.subscriptions.push(client,lenses,watcher,catalogs,
        catalogs.onDidCreate(schedule),catalogs.onDidChange(schedule),catalogs.onDidDelete(schedule),
        watcher.onDidCreate(schedule),watcher.onDidChange(schedule),watcher.onDidDelete(schedule),
        workspace.onDidChangeTextDocument(e=>{
            if(e.contentChanges.length && e.document.languageId==='csharp')schedule(e.document.uri,true)
        }),
        workspace.onDidSaveTextDocument(onDoc),workspace.onDidCloseTextDocument(onDoc),
        workspace.onDidChangeWorkspaceFolders(refresh),
        vscode.languages.registerCodeLensProvider({scheme:'file',language:'csharp'},{
            onDidChangeCodeLenses:lenses.event,provideCodeLenses
        }),
        commands.registerCommand('workbenchQt.openEvent',site=>open(site).catch(report)),
        commands.registerCommand('workbenchQt.eventOwners',(name,role)=>owners(name,role).catch(report)),
        {dispose:()=>{disposed=true;clearTimeout(timer)}})
    async function openTopics(name){
        const pos=graph.topics.get(name)?.declaration
        return window.showTextDocument(vscode.Uri.file(sharedPath()),{preview:false,selection:pos?range(pos):undefined})
    }
    return {refresh,owners,nameAt,openTopics,has:name=>graph.topics.has(name),registration:site=>open(site,true)}
}
module.exports={registerEvents,solutionDir,isShared}
