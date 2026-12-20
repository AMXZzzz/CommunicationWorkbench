// Exercise the packaged extension with an in-memory VS Code workspace and its real Roslyn process.
'use strict'
const assert=require('node:assert/strict')
const path=require('node:path')
const fs=require('node:fs')
const {createRequire}=require('node:module')
const {setTimeout:wait}=require('node:timers/promises')
const folder=path.resolve(process.argv[2])
const {Analyzer,buildGraph}=require(path.join(folder,'eventIndex.js'))
const catalog=`
global using System;
global using System.Threading.Tasks;
global using Workshop;`
const shared=`using Workbench.SDK;
namespace Workshop;
public static class Topics {
    /// <summary>一帧 &amp; 一次通知</summary>
    public static readonly Topic<string> 扫码完成 = new(nameof(扫码完成));
    public static Topic<string> 扫码完成2 {get;} = new("扫码完成2");
}`
let savedShared=shared
const fixture=id=>fs.readFileSync(path.join(__dirname,'../examples/BarcodeToPlc',id+'.cs'),'utf8')
const sol=id=>path.join(__dirname,'test-workspace',id)
const file=fsPath=>({fsPath,scheme:'file'})
const solutions=new Map(['Collector','Traceability'].map(id=>[sol(id),{
    'Workbench.g.cs':catalog,[path.join(id,id+'.cs')]:fixture(id)
}]))
const sourceUris=()=>[...solutions].flatMap(([root,texts])=>Object.keys(texts).map(f=>file(path.join(root,f))))
const document=id=>{
    const uri=file(path.join(sol(id),id,id+'.cs'))
    return {uri,fileName:uri.fsPath,languageId:'csharp',lineCount:100,isDirty:false,getText:()=>fixture(id)}
}
async function analyzerChecks(){
    const client=new Analyzer(path.join(folder,'analyzer'))
    try{
        const data=await client.analyze({
            'Workbench.g.cs':catalog,
            'Shared/Topics.cs':shared,
            'Main.cs':`
using Workbench.SDK;
using T = Workshop.Topics;
partial class Producer {
    public void Send() {
        // Topics.扫码完成.Publish("ignore");
        /* Events.Subscribe<string>("ignore", OnCode); */
        var text = """Topics.扫码完成.Publish("ignore");""";
#if false
        T.扫码完成.Publish("ignore");
#endif
        var alias = T.扫码完成;
        alias.Publish("code");
        const string prefix = "扫码";
        Events.Publish(prefix + "完成", "code");
        T.@扫码完成
          .Subscribe(
             handler: this.OnCode, capacity: 2);
        T.扫码完成2.Subscribe(async s=> await Task.Yield());
        Events.Subscribe<string>("X.Y", s=>{});
        Events.Publish("X.Y", 3);
        Fake.Publish("X.Y", 3);
    }
}
class Fake { public static void Publish(string topic,int x) {} }`,
            'Callback.cs':'partial class Producer { private async Task OnCode(string code) { await Task.Yield(); } }'
        })
        assert.equal(data.definitions[0].note,'一帧 & 一次通知')
        assert.equal(data.sites.length,6,JSON.stringify(data.sites))
        const graph=buildGraph([[sol('Producer'),data]])
        const scan=graph.topics.get('扫码完成')
        assert.equal(scan.publish.length,2)
        assert.equal(scan.subscribe.length,1)
        assert.equal(scan.subscribe[0].method,'Producer.OnCode')
        assert.equal(scan.subscribe[0].target.file,'Callback.cs')
        assert.equal(scan.subscribe[0].call.file,'Main.cs')
        assert.equal(graph.topics.get('扫码完成2').subscribe[0].target.file,'Main.cs')
        assert.deepEqual([...graph.topics.get('X.Y').types].sort(),['int','string'])
        console.log('PASS semantic references, literal/constant names, cross-file handlers, aliases, comments and type mismatches')
    }finally{client.dispose()}
}

async function editorChecks(compact){
    const fakeFolders=[...solutions.keys()].map(root=>({uri:file(compact?path.join(root,path.basename(root)):root)}))
    const callbacks={},commands=new Map(),messages=[],jumps=[]
    let provider,tree,selected
    const on=name=>handler=>{callbacks[name]=handler;return {dispose(){}}}
    const workspace={
        workspaceFolders:fakeFolders,workspaceFile:file(sol('Workbench.code-workspace')),textDocuments:[],
        getWorkspaceFolder:uri=>fakeFolders.find(f=>uri.fsPath.startsWith(f.uri.fsPath+path.sep)),
        findFiles:async pattern=>sourceUris().filter(u=>u.fsPath.startsWith(pattern.base.uri.fsPath+path.sep)
            && !u.fsPath.endsWith('Workbench.g.cs')),
        fs:{readFile:async uri=>{
            if(uri.fsPath===sol('Shared/Topics.cs'))return Buffer.from(savedShared)
            const root=[...solutions.keys()].find(dir=>uri.fsPath.startsWith(dir+path.sep))
            return Buffer.from(solutions.get(root)[path.relative(root,uri.fsPath)])
        }},
        onDidChangeTextDocument:on('edit'),onDidSaveTextDocument:on('save'),
        onDidCloseTextDocument:on('close'),onDidChangeWorkspaceFolders:on('folders'),
        createFileSystemWatcher:pattern=>({onDidChange:on(typeof pattern==='string'?'disk':'catalog'),onDidCreate:on('create'),onDidDelete:on('delete')})
    }
    const api={workspace,Uri:{file,joinPath:(parent,name)=>file(path.join(parent.fsPath,name))},
        RelativePattern:class {constructor(base){this.base=base}},
        Range:class {constructor(line,column,end,last){Object.assign(this,{line,column,end,last})}},
        CodeLens:class {constructor(range,command){Object.assign(this,{range,command})}},
        EventEmitter:class {fire(){}},
        languages:{registerCodeLensProvider:(_,value)=>{provider=value}},
        commands:{registerCommand:(name,cb)=>commands.set(name,cb)},
        window:{showTextDocument:(uri,opts)=>jumps.push({uri,...opts}),showQuickPick:items=>{selected=items;return items.at(-1)}}
    }
    const fileName=path.join(folder,'eventLinks.js')
    const extensionRequire=createRequire(fileName)
    const mod={exports:{}}
    require('node:vm').compileFunction(fs.readFileSync(fileName,'utf8'),['module','require'],{filename:fileName})(
        mod,id=>id==='vscode'?api:extensionRequire(id))
    const context={subscriptions:[]}
    assert.equal(mod.exports.solutionDir({uri:file(sol('Shared'))}),undefined)
    assert.equal(mod.exports.solutionDir(fakeFolders[0]),sol('Collector'))
    assert.equal(mod.exports.solutionDir({uri:file(path.join(sol('Collector'),'Models'))}),undefined)
    assert.equal(mod.exports.solutionDir({uri:file(path.join(sol('Collector'),'Collector','Models'))}),undefined)
    const item=(label,kind,icon,description,children,other)=>({label,kind,description,children,...other})
    const links=mod.exports.registerEvents(context,()=>fakeFolders,item,items=>tree=items,e=>messages.push(e))
    const execute=({command,arguments:args})=>commands.get(command)(...args)
    const scan=()=>tree.find(t=>t.label==='扫码完成')
    async function until(fn){
        for(let i=0;i<100 && !fn() && !messages.length;i++)await wait(50)
        if(messages.length)throw messages[0]
        assert(fn(),'timed out waiting for editor update')
    }
    try{
        await links.refresh()
        if(messages.length)throw messages[0]
        assert.equal(tree.length,2)
        assert(scan().tooltip.includes('一帧 & 一次通知'))
        const declaration={uri:file(sol('Shared/Topics.cs')),isDirty:false,languageId:'csharp',lineCount:10}
        savedShared=shared.replace('一帧','刷新')
        callbacks.disk(declaration.uri)
        await until(()=>scan().tooltip.includes('刷新'))
        await links.openTopics('扫码完成')
        const jump=jumps.pop()
        assert.equal(jump.uri.fsPath,declaration.uri.fsPath)
        assert.equal(links.nameAt({document:declaration,selection:{active:jump.selection}}),'扫码完成')
        assert.deepEqual(provider.provideCodeLenses(declaration).slice(0,2).map(l=>l.command.title),['1 个发布方','1 个订阅方'])
        declaration.isDirty=true
        declaration.getText=()=>shared.replace('nameof(扫码完成)','"临时条码"')
        workspace.textDocuments.push(declaration)
        callbacks.edit({document:declaration,contentChanges:[{}]})
        await until(()=>!scan() && tree.some(t=>t.label==='临时条码' && t.children.length===2))
        savedShared=shared
        declaration.isDirty=false
        callbacks.close(declaration)
        await until(()=>scan()?.tooltip.includes('一帧'))
        callbacks.catalog(file(path.join(sol('Traceability'),'Workbench.g.cs')))
        assert.equal(scan().description,'[string]  1 个发布方 · 1 个订阅方')
        const [pub,sub]=scan().children
        assert.equal(pub.label,'发布  Collector.OnScan')
        assert.equal(sub.label,'订阅  Traceability.OnBarcode')
        assert.equal(tree[1].children.length,0)
        await execute(sub.command)
        await links.registration(sub.site)
        await execute(pub.command)
        const selectedToken=({uri,selection:s})=>fixture(path.basename(uri.fsPath,'.cs')).split(/\r?\n/)[s.line].slice(s.column,s.last)
        assert.deepEqual(jumps.map(selectedToken),['OnBarcode','Subscribe','Publish'])
        const doc=document('Collector'),other=document('Traceability')
        const counts=()=>provider.provideCodeLenses(other).map(l=>l.command.title)
        assert.deepEqual(counts(),['1 个发布方','1 个订阅方'])
        await execute(provider.provideCodeLenses(doc)[1].command)
        assert.equal(selectedToken(jumps.at(-1)),'OnBarcode')
        const line=pub.site.call.line
        assert.equal(links.nameAt({document:doc,selection:{active:{line,character:1}}}),'扫码完成')
        doc.isDirty=true
        doc.getText=()=>fixture('Collector').replace('Topics.扫码完成.Publish(barcode);','Topics.扫码完成.Publish(barcode);\n        Topics.扫码完成.Publish(barcode);')
        workspace.textDocuments.push(doc)
        callbacks.edit({document:doc,contentChanges:[{}]})
        await until(()=>counts()[0]==='2 个发布方')
        await execute(provider.provideCodeLenses(other)[0].command)
        assert.equal(selected.length,2)
        assert.equal(jumps.at(-1).selection.line,line+1)
        doc.isDirty=false
        callbacks.close(doc)
        await until(()=>counts()[0]==='1 个发布方')
        const files=solutions.get(sol('Collector'))
        const rename=path.join('Collector','Renamed.cs')
        files[rename]=files[path.join('Collector','Collector.cs')]
        delete files[path.join('Collector','Collector.cs')]
        callbacks.delete(doc.uri)
        callbacks.create(file(path.join(sol('Collector'),rename)))
        await until(()=>scan().children[0].site.call.file===(compact?'Renamed.cs':rename))
        assert.equal(provider.provideCodeLenses(doc).length,0)
        fakeFolders.shift()
        await links.refresh()
        files[path.join('Collector','Collector.cs')]=files[rename]
        delete files[rename]
        assert.deepEqual(counts(),['0 个发布方','1 个订阅方'])
        assert.equal(messages.length,0)
        console.log('PASS',compact?'source roots':'solution roots','catalog refresh, navigation, CodeLens, multiple results, unsaved edits, discard, rename and removal')
    }finally{
        for(const sub of context.subscriptions)sub?.dispose?.()
    }
}
analyzerChecks().then(()=>editorChecks(true)).then(()=>editorChecks(false)).catch(error=>{console.error(error);process.exitCode=1})
