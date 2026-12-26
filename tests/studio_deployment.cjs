// Run only against temporary deployments. No workbench profile or device is opened.
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const crypto = require('node:crypto')
const readline = require('node:readline')
const { once } = require('node:events')
const { spawnSync, spawn } = require('node:child_process')
const assert = require('node:assert/strict')

const [, , binaries, dotnet = 'dotnet'] = process.argv
const host = path.resolve(binaries, 'Workbench.Host.exe')
const tmp = fs.realpathSync.native(os.tmpdir())
const base = fs.mkdtempSync(path.join(tmp, 'workbench-retention-'))
const runtime = path.join(base, 'Runtime')
const output = path.join(base, 'build')
const header = { protocolVersion: 2, runtime }
const options = { cwd: base, windowsHide: true, encoding: 'utf8', timeout: 45000 }
const project = 'ArchiveTest'

function prune(retained, protocolVersion = 2) {
    const input = JSON.stringify({ ...header, retained, protocolVersion }) + '\n'
    const r = spawnSync(host, ['--prune'], { ...options, input })
    assert.equal(r.status, protocolVersion === 2 ? 0 : 1, r.stderr || r.stdout)
    const [hello, result] = r.stdout.trim().split(/\r?\n/).map(line => JSON.parse(line))
    assert.deepEqual(hello, { op: 'hello', protocolVersion: 2 })
    return result
}

function snapshot(i) {
    const staging = path.join(base, 'staging')
    fs.cpSync(output, staging, { recursive: true })
    fs.writeFileSync(path.join(staging, 'revision.txt'), String(i))
    const hash = crypto.createHash('sha256')
    for (const name of fs.readdirSync(staging).sort()) {
        hash.update(name + '\0')
        hash.update(crypto.createHash('sha256').update(fs.readFileSync(path.join(staging, name))).digest())
    }
    const version = hash.digest('hex').toUpperCase()
    const dest = path.join(runtime, version)
    fs.renameSync(staging, dest)
    return version
}

async function test() {
    const config = JSON.parse(fs.readFileSync(path.join(binaries, 'Workbench.Host.runtimeconfig.json')))
    assert.equal(config.runtimeOptions.tfm, 'net10.0')
    assert.equal(config.runtimeOptions.rollForward, 'Major')
    fs.mkdirSync(runtime)
    fs.copyFileSync(path.join(binaries, 'Workbench.SDK.dll'), path.join(base, 'Workbench.SDK.dll'))
    fs.writeFileSync(path.join(base, project + '.csproj'),
        '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net10.0-windows</TargetFramework>' +
        '</PropertyGroup><ItemGroup><Reference Include="Workbench.SDK"><HintPath>Workbench.SDK.dll</HintPath>' +
        '</Reference></ItemGroup></Project>')
    fs.writeFileSync(path.join(base, 'Probe.cs'),
        'public sealed class Probe : Workbench.SDK.Extension { public override void OnInitialize() => ' +
        'Workbench.SDK.Log.Info("runtime="+System.Environment.Version.Major); }')
    const build = spawnSync(dotnet, ['build', '-o', output, '-p:NuGetAudit=false', '--nologo'], options)
    assert.equal(build.status, 0, build.stdout + build.stderr)
    const versions = []
    for (let i = 0; i < 7; i++) {
        versions.push(snapshot(i))
        // Windows creation timestamps need to distinguish consecutive versions.
        await new Promise(resolve => setTimeout(resolve, 25))
    }
    const [active, approved, corrupted, obsolete] = versions
    const exists = v => fs.existsSync(path.join(runtime, v))
    fs.appendFileSync(path.join(runtime, corrupted, 'revision.txt'), 'changed')
    const unknown = 'A'.repeat(64)
    fs.mkdirSync(path.join(runtime, unknown))
    assert.match(prune([], 1).message, /协议不匹配/)
    assert.ok(versions.every(exists))
    const child = spawn(host, [], { cwd: base, windowsHide: true, stdio: ['pipe', 'pipe', 'inherit'] })
    const exit = once(child, 'exit')
    try {
        child.stdin.write(JSON.stringify({ ...header, id: project, directory: base,
            version: active, devices: [], running: [] }) + '\n')
        let ready = false
        for await (const line of readline.createInterface({ input: child.stdout })) {
            const packet = JSON.parse(line)
            if (packet.op === 'log') console.log(packet.message)
            if (packet.op === 'started') { ready = true; break }
        }
        assert.ok(ready)
        assert.equal(prune([approved]).removed, 1)
        assert.ok(!exists(obsolete))
        assert.ok(versions.filter(v => v !== obsolete).every(exists))
        assert.ok(exists(unknown))
        assert.equal(prune([approved]).removed, 0)
    } finally {
        if (child.exitCode === null) child.stdin.end('{"op":"stop"}\n')
        assert.equal((await exit)[0], 0)
    }
    assert.equal(prune([approved]).removed, 1)
    assert.ok(!exists(active))
    assert.ok([approved, corrupted, unknown, ...versions.slice(-3)].every(exists))
    console.log('OK: protocol, active, pinned, recent, corrupted, unknown and obsolete versions')
}

test().catch(error => { console.error(error); process.exitCode = 1 }).finally(() => {
    const actual = fs.realpathSync.native(base)
    assert.equal(path.dirname(actual), tmp)
    assert.ok(path.basename(actual).startsWith('workbench-retention-'))
    fs.rmSync(actual, { recursive: true, force: true })
})
