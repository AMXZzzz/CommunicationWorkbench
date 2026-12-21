// Exercise the packaged extension without touching a running workbench or the user's .NET projects.
'use strict'
const assert=require('node:assert/strict')
const {readFileSync}=require('node:fs')
const {createRequire}=require('node:module')
const path=require('node:path')
const {compileFunction}=require('node:vm')
const dir=path.resolve(process.argv[2])
const packageJSON=require(path.join(dir,'package.json'))
const {menus,commands}=packageJSON.contributes
const prefix='workbenchQt.csharp.'
const explorer=menus['explorer/context']
const actions=['revealInProjectDetails','buildSolution','rebuildSolution','cleanSolution','restoreSolution',
    'publish','addProjectReference','removeProjectReference','manageUserSecrets']
const debug=['debug.projectDebugLaunch','debug.noDebugProjectLaunch','debug.stepIntoProjectLaunch']
const nuget=['addNuGetPackage','updateNuGetPackage','removeNuGetPackage']
const commandIds=entries=>entries.map(entry=>entry.command)
assert.deepEqual(commandIds(menus[prefix+'debug']),debug.map(id=>prefix+id))
assert.deepEqual(commandIds(menus[prefix+'nuget']),nuget.map(id=>prefix+id))
assert.deepEqual(commandIds(menus['workbenchQt.projectActions']),
    ['start','restart','stop','debug','logs','openProject','export'].map(id=>'workbenchQt.'+id))
assert.ok(!JSON.stringify(packageJSON.contributes).includes('"workbenchQt.build"'))
assert.equal(packageJSON.contributes.keybindings.find(t=>t.key==='ctrl+shift+b').command,prefix+'buildSolution')
for(const id of [...actions,'debug','nuget','projectActions']){
    const key=id==='projectActions'?'workbenchQt.projectActions':prefix+id
    const matches=explorer.filter(entry=>(entry.command||entry.submenu)===key)
    assert.equal(matches.length,1,key)
    const {when}=matches[0]
    for(const guard of ['workbenchQt.active','explorerResourceIsFolder','!listMultiSelection','resourcePath in workbenchQt.projectFolders'])
        assert.ok(when.includes(guard),key+' '+guard)
    if(id==='projectActions')assert.ok(!when.includes('workbenchQt.devKit'))
    else{
        assert.ok(when.includes('workbenchQt.devKit'))
        assert.ok(when.includes('resourcePath not in csdevkit.'+(id==='revealInProjectDetails'?'loadedProjectFolders':'foldersWithProjects')))
    }
}

const file=fsPath=>({scheme:'file',fsPath})
const uri=(...parts)=>file(path.join(__dirname,'测试工程',...parts))
const collector=uri('Collector','Collector'), trace=uri('Traceability')
const selectedFile=uri('Collector','Collector','Collector.csproj')
const traceFile=uri('Traceability','Traceability','Traceability.csproj')
const contexts={},handlers={},errors=[],calls=[],onFolders=[]
let devKit=true,missing=false,onExtensions,opened
const workspace={
    isTrusted:true,workspaceFile:uri('Workbench.code-workspace'),
    workspaceFolders:[{uri:collector},{uri:trace},{uri:uri('Collector','Other')}],
    fs:{async stat(){if(missing)throw Error('ENOENT')}},
    onDidChangeWorkspaceFolders:cb=>onFolders.push(cb),
    getWorkspaceFolder:resource=>workspace.workspaceFolders.find(f=>resource.fsPath.startsWith(f.uri.fsPath)),
    createFileSystemWatcher:()=>({onDidChange(){},onDidCreate(){}})
}
const api={
    workspace,Uri:{file},RelativePattern:class {},TreeItem:class {},ThemeIcon:class {},
    TreeItemCollapsibleState:{},EventEmitter:class {fire(){}},debug:{onDidTerminateDebugSession(){}},
    window:{
        activeTextEditor:{document:{uri:uri('Traceability','Traceability','Traceability.cs')}},
        createOutputChannel(){},registerTreeDataProvider(){},
        showErrorMessage:message=>errors.push(message),showTextDocument:file=>{opened=file}
    },
    commands:{
        registerCommand:(id,cb)=>{handlers[id]=cb},
        async executeCommand(id,...args){
            if(id==='setContext')contexts[args[0]]=args[1]
            else calls.push([id,...args])
        }
    },
    extensions:{
        getExtension:id=>id==='ms-dotnettools.csdevkit' && devKit,
        onDidChange:cb=>{onExtensions=cb}
    }
}
const mocks={vscode:api,'node:fs/promises':{async access(){},async readFile(){return '[]'}},
    'node:net':{connect(){throw Error('offline')}}}
function load(name){
    const filename=path.join(dir,name+'.js'),local=createRequire(filename),module={exports:{}}
    compileFunction(readFileSync(filename,'utf8'),['require','module'],{filename})(id=>mocks[id]??local(id),module)
    return module.exports
}
mocks['./eventLinks']={...load('eventLinks'),registerEvents:()=>({refresh(){}})}
mocks['./projectMenu']=load('projectMenu')
async function check(){
    const subscriptions=[]
    await load('extension').activate({subscriptions,extension:{packageJSON}})
    assert.deepEqual(contexts['workbenchQt.projectFolders'],[collector.fsPath,trace.fsPath,path.dirname(traceFile.fsPath)])
    assert.equal(contexts['workbenchQt.devKit'],true)
    for(const id of [...actions,...debug,...nuget]){
        const command=prefix+id
        assert.equal(commands.filter(c=>c.command===command).length,1)
        assert.ok(menus.commandPalette.some(c=>c.command===command && c.when==='false'))
        await handlers[command](collector,[collector])
        assert.deepEqual(calls.shift(),['csdevkit.'+id,selectedFile])
    }
    await handlers['workbenchQt.openProject'](collector)
    assert.deepEqual(opened,selectedFile)
    const build=handlers[prefix+'buildSolution']
    for(const target of [undefined,trace,uri('Traceability','Traceability')]){
        await build(target)
        assert.deepEqual(calls.shift(),['csdevkit.buildSolution',traceFile])
    }
    assert.deepEqual(errors,[])
    api.window.activeTextEditor=undefined
    for(const target of [undefined,uri('Collector','Collector','Models'),{...collector,scheme:'git'}])
        await build(target)
    await build(collector,[collector,trace])
    assert.equal(errors.length,4)
    devKit=false
    await onExtensions()
    assert.equal(contexts['workbenchQt.devKit'],false)
    await build(collector)
    assert.match(errors.pop(),/C# Dev Kit/)
    devKit=true
    await onExtensions()
    missing=true
    await build(collector)
    assert.match(errors.pop(),/Collector\.csproj/)
    missing=false
    workspace.workspaceFolders=[{uri:trace}]
    for(const cb of onFolders)await cb()
    assert.ok(!contexts['workbenchQt.projectFolders'].includes(collector.fsPath))
    await build(collector)
    assert.match(errors.pop(),/单个扩展工程/)
    assert.deepEqual(calls,[])
    for(const sub of subscriptions)sub?.dispose?.()
    console.log('Explorer project routing, C# Dev Kit commands and menu visibility OK')
}
check().catch(error=>{console.error(error);process.exitCode=1})
