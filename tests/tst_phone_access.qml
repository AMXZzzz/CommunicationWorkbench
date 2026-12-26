import QtQuick
import QtTest
import Workbench.Settings
import Workbench.Theme

Item {
    id: screen
    width: 1140
    height: 750
    WorkbenchTheme { id: colors; themeId: "dark"; motionEnabled: false }
    QtObject {
        id: service
        property string revision: "1"
        property string status: "监听中"
        property string tunnelStatus: "未启用"
        property var settings: ({})
        property var addresses: []
        property var adapters: []
        property var submitted: []
        signal changed()
        function lanInterfaces() { return adapters }
        function apply(values, password) {
            submitted.push(values)
            settings = Object.assign({},settings,values)
            if(password)settings=Object.assign({},settings,{hasPassword:true})
            if(values.clearPassword)settings=Object.assign({},settings,{hasPassword:false})
            if(values.bind){
                const suffix=":"+settings.port+settings.prefix+"/"
                addresses=["http://127.0.0.1"+suffix,"http://"+settings.bind+suffix]
            }
            changed()
            return ""
        }
    }
    SettingsPage {
        id: page
        anchors.fill: parent
        theme: colors
        remoteAccess: service
    }
    TestCase {
        name: "PhoneAccess"
        when: windowShown
        function item(key) { return findChild(page,key) }
        function show(options,urls) {
            page.selected=0
            service.settings=Object.assign({
                enabled:true, bind:"127.0.0.1",port:64001,remoteConfigured:false,hasPassword:true,prefix:"",
                proxyEnabled:false,proxy:"",https:false,publicOrigin:"",tunnel:false,server:"",serverPort:7000,remotePort:8080
            }, options)
            service.addresses=urls||["http://127.0.0.1:64001/"]
            page.selected=4
            tryCompare(item("phoneAccessCard"),"visible",true)
            waitForRendering(page)
        }
        function init() {
            service.submitted=[]
            service.adapters=[{name:"设备网",ip:"192.168.1.20",gateway:false,wifi:false},
                              {name:"WLAN",ip:"192.168.5.9",gateway:true,wifi:true}]
        }
        function test_loopback() {
            show({hasPassword:false})
            compare(item("remoteAddressTitle").text,"远程候选地址")
            compare(item("currentBrowserUrl").text,"http://127.0.0.1:64001/")
            compare(item("phoneUrl").text,"http://192.168.5.9:64001/")
            compare(item("phoneStatus").text,"仅本机开放")
            verify(item("phoneHint").text.includes("设置口令"))
            mouseClick(item("phoneAction"))
            compare(page.selected,5)
            compare(item("localAccessStatus").text,"免登录")
            verify(item("remoteAccessStatus").text.includes("未设置口令"))
            verify(item("newRemotePassword").enabled)
            verify(!item("clearRemotePassword").enabled)
            compare(service.submitted.length,0)
        }
        function test_passwordSeparateFromListener() {
            show({hasPassword:false})
            page.selected=5
            mouseClick(item("saveRemoteSettings"))
            compare(service.submitted.length,0)
            item("newRemotePassword").text="test-only"
            mouseClick(item("saveRemoteSettings"))
            compare(service.submitted.length,0)
            item("confirmRemotePassword").text="test-only"
            mouseClick(item("saveRemoteSettings"))
            compare(service.submitted.length,1)
            compare(Object.keys(service.submitted[0]).join(","),"revision")
            compare(item("localAccessStatus").text,"免登录")
            verify(item("remoteAccessStatus").text.includes("已设置"))
            verify(item("clearRemotePassword").enabled)
            compare(service.settings.bind,"127.0.0.1")
            show({remoteConfigured:true, bind:"192.168.5.9"},["http://127.0.0.1:64001/","http://192.168.5.9:64001/"])
            compare(item("phoneStatus").text,"已监听")
            compare(item("currentBrowserUrl").text,"http://127.0.0.1:64001/")
            page.selected=5
            verify(!item("clearRemotePassword").enabled)
            verify(item("newRemotePassword").enabled)
            compare(item("localAccessStatus").text,"免登录")
        }
        function test_saveIsExplicit() {
            show({prefix:"/workbench"})
            compare(item("phoneNetwork").currentIndex,0)
            mouseClick(item("phoneAction"))
            compare(item("listenIp").text,"192.168.5.9")
            item("listenPort").text="9001"
            compare(item("phoneUrl").text,"http://192.168.5.9:9001/workbench/")
            compare(item("phoneStatus").text,"尚未监听此地址")
            compare(service.submitted.length,0)
            mouseClick(item("saveRemoteSettings"))
            compare(service.submitted.length,1)
            compare(service.submitted[0].bind,"192.168.5.9")
            compare(service.submitted[0].port,9001)
            compare(item("phoneStatus").text,"已监听")
            verify(!item("phoneAction").visible)
            item("listenPort").text=""
            compare(item("phoneUrl").text,"")
            compare(item("phoneStatus").text,"请检查端口")
        }
        function test_networkChange() {
            show({bind:"0.0.0.0"},["http://192.168.5.9:64001/","http://127.0.0.1:64001/","http://192.168.1.20:64001/"])
            compare(item("phoneStatus").text,"已监听")
            compare(item("currentBrowserUrl").text,"http://127.0.0.1:64001/")
            item("phoneNetwork").activated(1)
            compare(item("phoneUrl").text,"http://192.168.1.20:64001/")
            compare(item("listenIp").text,"0.0.0.0")
            service.adapters=[]
            mouseClick(item("refreshAdapters"))
            compare(item("phoneUrl").text,"")
            verify(!item("phoneNetwork").visible)
            service.adapters=[{name:"LAN",ip:"10.1.1.51",gateway:true,wifi:false}]
            mouseClick(item("refreshAdapters"))
            compare(item("phoneUrl").text,"http://10.1.1.51:64001/")
            compare(item("phoneStatus").text,"尚未监听此地址")
            compare(service.submitted.length,0)
        }
        function test_secureProxy() {
            show({https:true,proxyEnabled:true,remoteConfigured:true},["http://127.0.0.1:58100/site/","https://example.test/site/"])
            compare(item("currentBrowserUrl").text,"http://127.0.0.1:58100/site/")
            compare(item("phoneUrl").text,"https://example.test/site/")
            verify(!item("phoneAction").visible)
            verify(!item("phoneNetwork").visible)
            show({https:true,proxyEnabled:true},[])
            compare(item("phoneUrl").text,"")
            verify(item("phoneHint").text.includes("HTTPS"))
        }
        function test_wiredRouter() {
            service.adapters=[{name:"Wi-Fi",ip:"10.1.0.10",gateway:false,wifi:true},
                              {name:"LAN",ip:"172.16.10.9",gateway:true,wifi:false}]
            show({enabled:false},[])
            compare(item("phoneUrl").text,"http://172.16.10.9:64001/")
            compare(item("phoneStatus").text,"未启用")
        }
    }
}
