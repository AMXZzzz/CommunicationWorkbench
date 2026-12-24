import QtQuick
import QtQuick.Controls
import QtTest
import Workbench.Shell
import Workbench.Theme

TestCase {
    name:"AccountRecovery"
    when:windowShown
    ApplicationWindow {
        id:win;visible:true;width:920;height:720
        WorkbenchTheme {id:colors;themeId:"dark";motionEnabled:false}
        AccountLogin {id:login;theme:colors;access:isolatedAccounts}
        AccountPanel {id:panel;theme:colors;access:isolatedAccounts}
    }
    SignalSpy {id:signedIn;target:login;signalName:"authenticated"}
    function field(key){return findChild(login.contentItem,key)}
    function control(key){return findChild(panel.contentItem,key)}
    function test_recoverAndRotate(){
        isolatedAccounts.setup("管理员","temp-pass-1")
        tryCompare(isolatedAccounts,"busy",false,18000)
        verify(isolatedAccounts.administrator)
        isolatedAccounts.saveAccount("测试账号","工程师","sample-123",true,true)
        tryCompare(isolatedAccounts,"busy",false,15000)
        isolatedAccounts.logout()
        isolatedAccounts.login("测试账号","sample-123")
        tryCompare(isolatedAccounts,"busy",false,15000)
        verify(!isolatedAccounts.hasRecoveryCode)
        panel.open()
        tryCompare(panel,"opened",true)
        mouseClick(control("manageRecoveryCode"))
        compare(panel.mode,"recovery")
        verify(!control("accountPassword").visible)
        control("accountCurrentPassword").text="sample-123"
        mouseClick(control("accountSave"))
        const card=control("accountRecoveryCard")
        tryCompare(card,"visible",true,18000)
        verify(isolatedAccounts.hasRecoveryCode)
        compare(control("accountCurrentPassword").text,"")
        verify(!control("copyRecoveryCode").visible)
        // Both opening and revealing the card can move its buttons.
        waitForRendering(card)
        mouseClick(control("revealRecoveryCode"))
        const code=control("recoveryDisplay").text
        compare(code.length,39)
        waitForRendering(card)
        mouseClick(control("finishRecoveryCode"))
        compare(card.code,"")
        verify(!card.revealed)
        compare(panel.mode,"home")
        compare(control("manageRecoveryCode").text,"更换恢复码")
        panel.close()
        tryCompare(panel,"visible",false)
        isolatedAccounts.logout()
        login.requestLogin(true)
        tryCompare(login,"opened",true)
        win.requestActivate()
        waitForRendering(field("submitLogin"))
        const submit=field("submitLogin")
        const loginY=submit.mapToItem(win.contentItem,0,0).y
        login.submit()
        compare(field("loginError").text,"请输入密码")
        tryCompare(field("loginPassword"),"activeFocus",true)
        verify(!isolatedAccounts.busy)
        waitForRendering(field("forgotPassword"))
        compare(submit.mapToItem(win.contentItem,0,0).y,loginY)
        verify(field("forgotPassword").visible)
        field("loginPassword").text="discard"
        mouseClick(field("forgotPassword"))
        verify(login.recovering)
        const token=field("loginRecoveryCode"),pass=field("loginPassword"),again=field("loginConfirm")
        compare(pass.text,"")
        compare(token.echoMode,TextInput.Password)
        login.submit()
        compare(field("loginError").text,"请输入一次性恢复码")
        tryCompare(token,"activeFocus",true)
        token.text=code;pass.text="new-test-pass";again.text="incorrect"
        waitForRendering(field("submitLogin"))
        mouseClick(field("submitLogin"))
        verify(field("loginError").text.includes("不一致"))
        verify(!isolatedAccounts.busy)
        field("loginName").text="管理员"
        compare([token.text,pass.text,again.text],["","",""])
        field("loginName").text="测试账号"
        token.text=code
        waitForRendering(field("cancelLogin"))
        mouseClick(field("cancelLogin"))
        compare(token.text,"")
        verify(!login.recovering && login.opened)
        waitForRendering(field("forgotPassword"))
        mouseClick(field("forgotPassword"))
        verify(login.recovering)
        token.text="invalid";pass.text="new-test-pass";again.text=pass.text
        waitForRendering(field("submitLogin"))
        mouseClick(field("submitLogin"))
        tryCompare(isolatedAccounts,"busy",false,15000)
        verify(field("loginError").text.includes("恢复码无效"))
        verify(login.opened && !isolatedAccounts.user)
        token.text=code
        waitForRendering(field("submitLogin"))
        mouseClick(field("submitLogin"))
        const renewal=field("loginRecoveryCard")
        tryCompare(renewal,"visible",true,23000)
        compare([token.text,pass.text,again.text],["","",""])
        verify(!renewal.revealed && renewal.code!==code)
        compare(signedIn.count,0)
        verify(!isolatedAccounts.user && !isolatedAccounts.canOperate)
        waitForRendering(renewal)
        mouseClick(field("finishRecoveryCode"))
        compare(renewal.code,"")
        verify(login.opened && !login.recovering && field("loginSuccess").visible)
        compare(field("loginName").text,"测试账号")
        pass.text="new-test-pass"
        waitForRendering(field("submitLogin"))
        mouseClick(field("submitLogin"))
        tryCompare(login,"visible",false,15000)
        compare(signedIn.count,1)
        compare(signedIn.signalArguments[0][0],true)
        compare(isolatedAccounts.role,"工程师")
        verify(!isolatedAccounts.administrator)
        isolatedAccounts.logout()
        win.close()
    }
}
