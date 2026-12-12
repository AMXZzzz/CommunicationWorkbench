import QtQuick
import QtTest
import Workbench.Domain
import "../qml/Workbench/Domain/BindingCatalog.js" as Bindings
import "../qml/Workbench/Domain/MesObservations.js" as Observations

TestCase {
    name: "AlarmIdentity"
    readonly property var device: ({id:"d",protocol:"modbus-tcp",endpoint:"localhost:1502",station:1,online:true})
    readonly property var point: ({key:"v",deviceId:"d",device:0,kind:"UInt16",access:"RO",address:"40001",
                                   lastReadValue:"1",lastReadAt:5000,period:30000,poll:true})
    readonly property var lines: [{id:"l",masterDeviceId:"d",rules:[{id:"r",variableKey:"v",op:"on"}]}]
    function sample(d,p,prior,now) {
        return Observations.observations(Bindings.create([d],[p]),lines,prior,now)
    }
    function test_address_and_route_change_end_the_previous_occurrence() {
        const first=sample(device,point,[],6000).active[0]
        first.ackedAt=6200
        const waiting=sample(Object.assign({},device,{online:false}),point,[first],7000)
        compare(waiting.active[0].ackedAt,6200)
        verify(waiting.active[0].waiting)
        const next=sample(device,Object.assign({},point,{address:"40002"}),waiting.active,8000)
        compare(next.ended.length,1)
        compare(next.ended[0].address,"40001")
        compare(next.active[0].ackedAt,0)
        compare(next.active[0].raisedAt,8000)
        const swapped=sample(Object.assign({},device,{station:2}),point,[first],9000)
        compare(swapped.active[0].ackedAt,0)
        const missing=sample(device,Object.assign({},point,{address:"40002",lastReadAt:0}),[first],10000)
        compare(missing.active.length,0)
        compare(missing.ended.length,1)
    }
    MesWorkflow { id:workflow }
    function test_old_confirmation_cannot_acknowledge_a_rebound_alarm() {
        const now=Date.now()
        workflow.devices=[device]
        workflow.lines=lines
        workflow.rows=[Object.assign({},point,{lastReadAt:now})]
        workflow.activeWorkspace=true
        workflow.observe(now)
        compare(workflow.activeAlarms.length,1)
        const previous=workflow.activeAlarms[0]
        workflow.rows=[Object.assign({},point,{lastReadAt:now,address:"40009"})]
        const error=workflow.acknowledgeOccurrences([Observations.occurrenceId(previous)])
        verify(!!error)
        compare(workflow.history.length,1)
        const next=workflow.activeAlarms[0]
        compare(next.address,"40009");compare(next.ackedAt,0)
        compare(workflow.acknowledge(next.key,next.raisedAt),"")
        verify(workflow.activeAlarms[0].ackedAt>0)
        workflow.activeWorkspace=false
    }
    function test_label_change_and_slow_poll_keep_the_same_alarm() {
        const first=sample(device,point,[],6000).active[0]
        first.ackedAt=6200
        const next=sample(device,Object.assign({},point,{name:"更名"}),[first],34000)
        compare(next.active[0].ackedAt,6200)
        verify(!next.active[0].waiting)
    }
}
