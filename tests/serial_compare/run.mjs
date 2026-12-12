// Run from a Qt-enabled terminal after building the standalone CMake project.
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../../', import.meta.url))
const build = resolve(process.argv[2] || join(root, 'build/serial-ab'))
const results = mkdtempSync(join(build, 'measure-'))
const git = (...args) => execFileSync('git', args, {cwd:root, encoding:'utf8'}).trim()
const hash = createHash('sha256')
const sources = git('ls-files','--cached','--others','--exclude-standard','--','src','qml/Workbench/Domain')
for (const file of sources.split('\n').sort()) {
    if (existsSync(join(root,file))) hash.update(file+'\0').update(readFileSync(join(root,file)))
}
const meta = {
    baseline: git('rev-parse','v1.0.2^0'), head: git('rev-parse','HEAD'),
    localChanges: !!git('status','--porcelain','--','src','qml/Workbench/Domain'),
    sourceSha256: hash.digest('hex'), environment: process.platform+'-'+process.arch,
    baud: 19200, framing: '8N1', minIoIntervalMs: 15, periodMs: 200, pulseMs: 80,
    runs: []
}
console.log(results)
const rtu = 'modbus-rtu', ascii = 'modbus-ascii', mew = 'panasonic-mewtocol'
const cases = [
    // mode, protocol, stations, points per station, GUI stall, sampling window, repetitions
    ['poll',rtu,1,1,0,6000,2],
    ['poll',rtu,2,4,0,8000,2],
    ['poll',rtu,2,4,240,8000,2],
    ['poll',ascii,2,2,0,5000,2],
    ['poll',mew,2,2,0,5000,2],
    ['shared',rtu,2,1], ['drop',rtu], ['raw','raw-serial'],
    ...[rtu,ascii,mew].map(protocol => ['fifo',protocol]),
    ...[rtu,ascii].flatMap(protocol => [['noise',protocol],['late',protocol,1,2]]),
    ['pulse',rtu,1,1,0,0,6], ['pulse',rtu,1,1,240,0,6]
]
for (const [mode,protocol,stations=1,points=1,stall=0,duration=0,rounds=2] of cases) {
    for (let round=1; round<=rounds; ++round) {
        const names = ['release102','current']
        if (round % 2 === 0) names.reverse()
        for (const name of names) {
            const filename = [mode,protocol,stations,points,stall,round,name].join('_')+'.json'
            const exe = process.platform === 'win32' ? join(build,'Release',name+'.exe') : join(build,name)
            execFileSync(exe, [mode,protocol,stations,points,meta.periodMs,stall,duration,join(results,filename)].map(String),
                {cwd:root, windowsHide:true, stdio:'inherit', timeout:duration+10000})
            meta.runs.push(filename)
            writeFileSync(join(results,'runs.json'), JSON.stringify(meta,null,2)+'\n')
        }
    }
    console.log(mode,protocol,stations+'x'+points,'stall',stall,rounds+' rounds')
}
const { summarize } = await import('./analyze.mjs')
summarize(results)
