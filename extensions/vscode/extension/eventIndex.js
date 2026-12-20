'use strict'
const {spawn}=require('node:child_process')
const {createInterface}=require('node:readline')
const path=require('node:path')

// Requests are serialized by the editor. Reuse Roslyn while editing, then let
// the process go idle without keeping the workspace's files open.
class Analyzer {
    constructor(directory=path.join(__dirname,'analyzer')) {
        this.directory=directory
    }
    analyze(files) {
        if(this.closed)return Promise.reject(Error('事件分析已停止'))
        if(this.pending)return Promise.reject(Error('正在分析事件'))
        clearTimeout(this.idle)
        if(!this.child){
            const child=spawn('dotnet',['Workbench.EventIndex.dll'],{
                cwd:this.directory,windowsHide:true,stdio:['pipe','pipe','pipe']
            })
            this.child=child
            let detail=''
            child.stderr.setEncoding('utf8')
            child.stderr.on('data',s=>{detail=(detail+s).slice(-1000)})
            const fail=error=>{
                if(this.child!==child)return
                this.child=null
                clearTimeout(this.deadline)
                child.kill()
                this.pending?.reject(Error('事件分析失败，请检查 .NET 10 或 11 运行环境。'+(detail||error.message)))
                this.pending=null
            }
            child.on('error',fail)
            child.stdin.on('error',fail)
            child.on('close',code=>fail(Error('退出码 '+code)))
            createInterface({input:child.stdout}).on('line',line=>{
                if(this.child!==child || !this.pending)return
                clearTimeout(this.deadline)
                const request=this.pending
                this.pending=null
                try{
                    const result=JSON.parse(line)
                    if(result.error)throw Error(result.error)
                    request.resolve(result)
                }catch(e){request.reject(e)}
                this.idle=setTimeout(()=>this.stop(),90000)
            })
        }
        return new Promise((resolve,reject)=>{
            this.pending={resolve,reject}
            this.deadline=setTimeout(()=>this.stop('事件分析超时'),30000)
            this.child.stdin.write(JSON.stringify(files)+'\n')
        })
    }
    stop(message='事件分析已停止'){
        clearTimeout(this.idle)
        clearTimeout(this.deadline)
        this.pending?.reject(Error(message))
        this.pending=null
        const child=this.child
        this.child=null
        child?.kill()
    }
    dispose(){this.closed=true;this.stop()}
}

function buildGraph(results){
    const topics=new Map()
    const files=new Map()
    const topicFor=name=>{
        if(!topics.has(name))topics.set(name,{name,types:new Set(),note:'',publish:[],subscribe:[]})
        return topics.get(name)
    }
    for(const [root,{definitions,sites}] of results){
        for(const def of definitions){
            const topic=topicFor(def.name)
            topic.note=def.note
            topic.declaration=def.declaration
            topic.types.add(def.type)
        }
        for(const site of sites){
            const topic=topicFor(site.name)
            topic.types.add(site.type)
            const entry={...site,root,project:path.basename(root)}
            topic[site.role].push(entry)
            const file=path.join(root,site.call.file)
            if(!files.has(file))files.set(file,[])
            files.get(file).push(entry)
        }
    }
    return {topics,files}
}
module.exports={Analyzer,buildGraph}
