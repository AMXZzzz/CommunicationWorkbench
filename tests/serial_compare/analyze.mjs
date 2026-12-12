import assert from 'node:assert/strict'
import { readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'

const sum = xs => xs.reduce((a,b) => a+b,0)
const round = n => Math.round(n*100)/100
const quantile = (xs,p) => [...xs].sort((a,b) => a-b)[Math.ceil(p*xs.length)-1]
const distribution = xs => ({
    count: xs.length, p50: round(quantile(xs,.5)), p95: round(quantile(xs,.95)), max: round(Math.max(...xs))
})

function polling(r) {
    const {stations, points, duration, stall} = r.options
    const inWindow = t => t >= r.startMs && t < r.endMs
    assert.ok(r.startMs > 0 && r.endMs-r.startMs >= duration-5)
    assert.equal(r.stalls.length,stall ? duration/1000 : 0)
    assert.ok(r.checks > 0)
    assert.equal(r.mismatches,0)
    assert.ok(r.shown.every(row => row[2] && !row[3]))
    assert.equal(r.shown.length,stations*points)
    const previous = new Map(), gaps = [], byStation = Array(stations).fill(0)
    let duringPause = 0
    for (const [i,e] of r.events.entries()) {
        if (e.ms >= r.endMs) break
        assert.equal(e.op,'read')
        assert.ok(e.s >= 1 && e.s <= stations && e.reg >= 0 && e.reg < points)
        if (i) assert.ok(r.received[i-1].ms <= e.ms,'overlapping requests')
        if (!inWindow(e.ms)) continue
        ++byStation[e.s-1]
        const key = e.s + '-' + e.reg
        if (previous.has(key)) gaps.push(e.ms-previous.get(key))
        previous.set(key,e.ms)
        if (r.stalls.some(([a,b]) => e.ms >= a && e.ms < b)) ++duringPause
    }
    assert.equal(previous.size,stations*points)
    assert.ok(gaps.length > 0)
    // A shared serial port has only one active transaction. Validate the whole
    // stream including warm-up. A final request can still be in flight at shutdown.
    let delivered = 0
    for (const [i,[ms,id,value,error]] of r.replies.entries()) {
        const request = r.events[i]
        assert.equal(error,'')
        assert.equal('s'+request.s,id)
        assert.equal(String(request.v),value)
        assert.ok(ms >= r.received[i].ms)
        if (inWindow(ms)) ++delivered
    }
    assert.ok(delivered > 0)
    const checkedReplies = r.replies.length
    return {windowMs:round(r.endMs-r.startMs), byStation, delivered, duringPause, checkedReplies, gaps}
}

function functional(r) {
    const {mode,stall} = r.options
    const rx = r.received, tx = r.events
    const reads = r.shown.map(row => row[1])
    const errors = r.receipts.map(a => !!a[1])
    if (!['late','drop'].includes(mode)) assert.ok(errors.every(v => !v))
    switch (mode) {
    case 'fifo': {
        const order = tx.map(e => e.op+'('+e.v+')').join(' -> ')
        const callbacks = r.receipts.map(a => a[0]).join(' -> ')
        const old = r.variant === 'release102'
        assert.equal(order, old ? 'read(100) -> write(437)' : 'read(100) -> write(437) -> read(437)')
        assert.equal(callbacks,old ? 'before -> after -> write' : 'before -> write -> after')
        assert.equal(reads[0],old ? '100' : '437')
        return {order,callbacks,displayed:reads[0],fresh:reads[0] === '437'}
    }
    case 'shared':
        assert.equal(r.conflictRejected,true)
        assert.deepEqual(tx.map(e=>e.s),[1,2,2])
        assert.deepEqual(tx.map(e=>e.v),[17,34,51])
        assert.ok(tx[1].ms >= rx[0].ms && tx[2].ms >= rx[1].ms)
        assert.ok(r.states.some(([ms,id,state]) => id === 's1' && state === 'offline'))
        assert.deepEqual(r.receipts.map(a => a[0]), ['first','second','remaining'])
        assert.deepEqual(reads,['17','51'])
        return {portOpens:r.portOpens,conflictRejected:true,overlap:false,lastRead:reads[1]}
    case 'noise':
        assert.equal(tx.length,1)
        assert.equal(rx.length,4)
        assert.ok(r.receipts[0][2] >= rx[3].ms)
        assert.deepEqual(reads,['100'])
        return {displayed:reads[0],ignoredWrongStationAndChecksum:true}
    case 'late':
        assert.deepEqual(errors,[true,false])
        assert.match(r.receipts[0][1],/超时/)
        assert.ok(rx[0].ms > r.receipts[0][2] && rx[0].ms < rx[1].ms)
        assert.deepEqual(tx.map(e=>e.op),['read','sync','read'])
        assert.equal(reads[1],'101')
        return {timeout:true,sync:true,displayed:reads[1]}
    case 'drop':
        assert.deepEqual(errors,[true,false])
        assert.ok(r.states.some(s => s[2] === 'reconnecting'))
        assert.equal(reads[0],'100')
        return {reopened:r.portOpens===2,displayed:reads[0],recoveryMs:round(r.receipts[1][2]-r.receipts[0][2])}
    case 'raw':
        assert.deepEqual(tx.map(e=>e.op),['raw'])
        assert.deepEqual(r.frames,['OLD','NEW','HALF'])
        assert.equal(reads[0],'HALF')
        return {frames:r.frames,displayed:reads[0]}
    case 'pulse':
        assert.deepEqual(tx.map(e=>[e.op,e.v]),[['write',1],['write',0]])
        assert.equal(rx.length,2)
        assert.equal(r.receipts.length,1)
        assert.ok(r.ackMs >= rx[0].ms)
        assert.equal(r.stalls.length,stall ? 1 : 0)
        if (stall && r.variant === 'current') assert.ok(tx[1].ms < r.stalls[0][1], 'reset delayed until GUI resumed')
        return {toResetMs:round(tx[1].ms-rx[0].ms),writeSpacingMs:round(tx[1].ms-tx[0].ms),
            resetDuringStall:r.stalls.some(([a,b]) => tx[1].ms>=a && tx[1].ms<b)}
    default: throw new Error(mode)
    }
}

export function summarize(dir) {
    const load = file => JSON.parse(readFileSync(join(dir,file),'utf8'))
    const { runs, ...metadata } = load('runs.json')
    const groups = new Map()
    for (const file of runs) {
        const r = load(file)
        assert.ok(!r.error,file)
        assert.equal(r.badFrames,0,file)
        assert.equal(r.portOpens,r.options.mode === 'drop' ? 2 : 1,file)
        metadata.qt ??= r.qt
        assert.equal(metadata.qt,r.qt,file)
        const key = JSON.stringify(r.options)
        if (!groups.has(key)) groups.set(key,{options:r.options,release102:[],current:[]})
        const list = groups.get(key)[r.variant]
        try {
            list.push(r.options.mode === 'poll' ? polling(r) : functional(r))
        } catch (e) { console.error(file); throw e }
    }
    const report = {metadata, trials:runs.length, checkedPollRepliesIncludingWarmup:0, cases:[...groups.values()]}
    for (const group of report.cases) {
        const {mode,protocol,stations,points,stall} = group.options
        const result = []
        for (const v of ['release102','current']) {
            const list = group[v]
            assert.equal(list.length,mode === 'pulse' ? 6 : 2)
            if (mode === 'poll') {
                const gapMs = distribution(list.flatMap(x=>x.gaps))
                for (const row of list) {
                    row.gapMs = distribution(row.gaps)
                    delete row.gaps
                }
                report.checkedPollRepliesIncludingWarmup += sum(list.map(x=>x.checkedReplies))
                const requests = sum(list.flatMap(x=>x.byStation))
                const seconds = sum(list.map(x=>x.windowMs))/1000
                const requestsPerSecond = round(requests/seconds)
                group[v] = {requests,requestsPerSecond,gapMs,rounds:list}
                result.push(requestsPerSecond+' req/s, p95 '+gapMs.p95+' ms')
            } else if (mode === 'pulse') {
                const toResetMs = distribution(list.map(x=>x.toResetMs))
                group[v] = {toResetMs, rounds:list}
                result.push('p50 '+toResetMs.p50+' ms')
            } else {
                result.push(mode === 'fifo' ? 'displayed '+list[0].displayed : 'OK')
            }
        }
        console.log(mode,protocol,stations+'x'+points,stall,result.join(' vs '))
    }
    assert.equal(groups.size,17)
    writeFileSync(join(dir,'summary.json'),JSON.stringify(report,null,2)+'\n')
}
if (import.meta.url === pathToFileURL(process.argv[1]).href) summarize(process.argv[2])
