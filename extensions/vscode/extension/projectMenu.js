'use strict'
const vscode=require('vscode')
const path=require('node:path')
const {commands,extensions,workspace,Uri}=vscode
const {solutionDir}=require('./eventLinks')
const devKitId='ms-dotnettools.csdevkit'

function projectFile(folder){
    const name=path.basename(folder.uri.fsPath)
    return Uri.file(path.join(solutionDir(folder),name,name+'.csproj'))
}

function registerProjectMenu(context,folders){
    // The workspace opens either <id>/<id> or <id>. In the latter case both
    // the solution root and its project folder address the same .csproj.
    const projects=new Map()
    function updateFolders(){
        projects.clear()
        for(const folder of folders()){
            const file=projectFile(folder)
            projects.set(folder.uri.fsPath,file)
            projects.set(path.dirname(file.fsPath),file)
        }
        return commands.executeCommand('setContext','workbenchQt.projectFolders',[...projects.keys()])
    }
    function updateDevKit(){
        return commands.executeCommand('setContext','workbenchQt.devKit',!!extensions.getExtension(devKitId))
    }
    context.subscriptions.push(workspace.onDidChangeWorkspaceFolders(updateFolders),extensions.onDidChange(updateDevKit))
    updateFolders()
    updateDevKit()

    // Use Dev Kit's project-file commands. Folder discovery skips hidden
    // .csproj files. Never fall back to the active editor or the whole solution.
    return async function run(command,uri,selection){
        const file=uri?.scheme==='file' && projects.get(uri.fsPath)
        if(!file || selection?.length>1)throw Error('请在资源管理器中右键单个扩展工程目录。')
        if(!extensions.getExtension(devKitId))throw Error('请安装并启用 Microsoft C# Dev Kit。')
        try { await workspace.fs.stat(file) }
        catch { throw Error('无法访问项目文件 '+file.fsPath) }
        return commands.executeCommand('csdevkit.'+command,file)
    }
}

module.exports={projectFile,registerProjectMenu}
