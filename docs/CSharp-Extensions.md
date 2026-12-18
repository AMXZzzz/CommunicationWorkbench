# C# 扩展工作区

使用工程师或管理员账号登录桌面版后，点击左下角头像 → 扩展开发，或按 Ctrl+Alt+D 进入 C# 工作区。默认启动仍显示 Qt 现场界面。无窗口的 `--serve` 模式和截图模式不运行扩展。

**只启用经过审查的代码。** 每个工程在一个独立的本机进程中运行，拥有当前 Windows 用户权限，可以操作文件、访问网络和读写现场设备。进程隔离用于独立启停和故障隔离，不提供安全沙箱。

## 代码导航

在编辑器里右击标识符即可打开菜单。下列操作读取当前草稿，无需启用工程。

| 操作 | 用法 |
| --- | --- |
| F12 或 Ctrl + 单击 | 打开工程内的定义。SDK 成员打开只读源码，其他程序集显示符号签名。 |
| Alt + F12 | 在当前位置速览定义，Esc 关闭。 |
| Shift + F12 | 查看当前工程的定义和引用，选择结果跳到对应文件和行。 |
| F2 | 重命名当前工程的源码符号并同步修改各文件中的引用。Ctrl + S 保存，运行中的工程需要重新启用才会生效。 |
| Alt + 左方向键 | 返回上一次代码跳转前的位置。 |

对 `Devices.扫码枪.扫码` 中的「扫码枪」按 F12，在设备管理中高亮该设备。对「扫码」按 F12，在变量配置中选中该设备下的变量。定位只从代码进入图形化页面，配置页没有反向跳转入口。生成的绑定不能通过 F2 改名。

右键选择「查找事件发布和订阅」可列出所有扩展工程中使用相同主题的 SDK 调用，包括未启动的工程。支持字符串字面量和编译期常量。运行时拼接的主题无法静态定位。对事件字符串按 Shift + F12 也能打开列表。

## 工作流程

同一 Windows 用户只能运行一个工作台实例，托盘、桌面和后台服务共用运行锁。再次启动不会加载另一个工程。桌面内可以运行多个扩展，多个来源写同一地址时仍需规划写入责任。

### 现场交接

- 也可通过 `--studio` 启动开发工作区。关闭工作区不会退出账号。交班时，点击左下角头像 → 退出登录。工作区会关闭，运行中的扩展继续工作。工程文件和源码草稿还需通过 Windows 文件权限保护。
- 在扩展工程上右键选择「任务属性与授权」，填写用途、负责人、版本。默认现场只能查看。勾选「允许现场人员启停此版本」并保存后，现场人员可在运行中心确认启停。源码或绑定变动后需重新审核。停用不会撤回已经下发的指令。
- 点击标题栏「后台任务」，或进入「系统设置 → 通讯引擎 → 运行中心」。异常会标红，点击任务的「查看记录」筛选。每次启动恢复最近 300 条记录，工程日志目录下的 tasks 日期文件保留最近 30 份。操作记录包括实际写入回执、SDK 读取、自由协议收发、扩展启停与业务日志。业务日志由开发者提供，不能覆盖扩展绕开 SDK 自行执行的网络和文件操作。记录可能包含生产数据，请勿写入凭据。
- 变量详情仅用成功回执更新最后写入来源、时间和值。记录按设备路由和点位绑定区分，重启后只回溯最近的记录。PLC 程序或其他软件直接修改寄存器不在跟踪范围内。

### 开发操作

1. 右键「扩展工程 · SLN」选择「新建工程」，或按 Ctrl+Shift+N。在工程或文件夹上右键添加子目录、类和其他源码。一个工程可以有多个文件，需要一个可无参实例化的 `Extension` 入口类。
2. 输入 `publ`、`Devices.` 或局部变量名加点号获取补全。也可按 Ctrl+Space，Tab 或回车接受候选，Esc 关闭。右侧显示变量类型、地址和权限。
3. 右键工程选择「启用」。工作台使用 Roslyn 编译该工程内的全部源码，错误及行号在输出面板中显示。多个工程可同时运行。再次右键选择「停用」会取消该工程的待发请求，调用停止回调，超时后只结束该工程进程。已经发到设备的写入无法撤回。
4. Ctrl+S 保存草稿。改动不会热替换正在运行的代码，需停用后重新启用。关闭编辑窗口不会停止工程。退出工作台会停止各进程。成功启用的工程随同一个本机现场工程再次启动，前提是源码和设备绑定未变。旧预览里的启用标记不执行代码。
5. 右键「扩展工程 · SLN」选择「导出解决方案 (.sln)」，在子菜单中选择工程。也可以直接右键某个工程导出。导出的独立 VS 解决方案包含 Workbench.SDK.dll、生成的 Workbench.g.cs、项目和源文件。导出为单向快照，VS 保存后不会回写到工作台。当前工作台编译内置 C# 源码和框架引用，不自动还原自定义 NuGet 包、加载外部项目或编译 XAML。

## 读取和订阅

下面假定设备名为「一号线」，变量「速度」为无小数位的 Int16。实际使用时从代码提示中选取工程内的名称。

```csharp
using Workbench.SDK;

public sealed class SpeedMonitor : Extension
{
    public override async Task OnStartAsync()
    {
        var device = Devices.一号线;
        var speed = device.速度;
        speed.ValueChanged += OnSpeed;
        if (device.IsConnected)
        {
            short value = await speed.ReadAsync();
            Log.Info($"速度 {value} {speed.Unit}");
        }
    }

    private void OnSpeed(short value) => Events.Publish("速度更新", value);

    public override void OnStop() => Devices.一号线.速度.ValueChanged -= OnSpeed;
}
```

- `ReadAsync()` 发起读取并等待 Qt 通讯回执。`HasValue` 表示是否有有效缓存，强类型 `Value` 在没有读数时会抛出异常。订阅不会自动打开轮询，请根据需要在变量配置中启用轮询。
- 有小数位的整数以 decimal 表示，普通整数按符号和位宽映射。Bool、Float、Double、String、Hex 分别对应 bool、float、double、string、byte[]。
- 同一工程可同时访问多个设备，例如 `await Devices.二号线.目标.WriteAsync(value);`。写入沿用 Qt 的连接状态、变量权限、类型校验和通讯队列。写入成功表示收到通讯回执。
- 使用 `Devices.GetAll()`、`device.Variables`、`Variables.GetById<short>(key)` 获取实例。设备或变量名称经过标识符转换，同名加序号。运行中已绑定的设备、变量配置或排列变化会使当前共享该表的扩展停用，重新启用时使用新绑定。
- `await Devices.AddAsync(new DeviceConfig("新设备", "modbus-tcp", "127.0.0.1:1502"))` 会保存为设备管理中的新设备，默认不连接。先检查是否已存在，避免重复创建。通过返回的设备对象调用 `ConnectAsync()` 或 `DisconnectAsync()` 提交连接请求，实际状态查看 `IsConnected`。
- 对自由协议变量使用 `FrameReceived`、`StartAsync()`、`SendAsync(text)`、`StopAsync()`。收发沿用工作台已有的独占通道，使用变量配置的起止符。
- 另一工程可用 `Events.Subscribe<short>("速度更新", n => Log.Info(n.ToString()))` 订阅并通过返回的 IDisposable 取消订阅。事件只向当前已启动或正在启动的工程广播，不保留历史。通过 `Extensions.Traceability.IsRunning` 查询工程状态。
- 入口和事件回调在扩展自己的 STA 调度线程执行，可使用 C# 创建 WPF 窗口。请避免长时间阻塞该线程。长任务在后台执行并观察 `Stopping` 取消令牌。在 `OnStop` 或 `OnStopAsync` 中清理资源，停用后不再接受新的设备请求。

## 扫码枪接入「扫码追溯」

1. 在设备管理中连接名为「扫码枪」的设备。在变量配置中新建自由协议变量「扫码」，接收起止符按设备设置。例如扫码枪以回车换行结束时，结束符填 `0D 0A`。关闭占用该通道的手动收发窗口。
2. 先启用「扫码追溯」。该工程已用 `Events.Subscribe<string>("扫码完成", OnBarcode)` 订阅字符串事件。
3. 在另一个工程「数据采集」中，用下面的代码替换原来的入口类并启用。实际名称不同时，通过 `Devices.` 的代码提示选择设备和变量。

```csharp
using System.Threading.Tasks;
using Workbench.SDK;

public sealed class Scanner : Extension
{
    public override async Task OnStartAsync()
    {
        var channel = Devices.扫码枪.扫码;
        channel.FrameReceived += OnScan;
        await channel.StartAsync();
    }

    private void OnScan(string barcode) => Events.Publish("扫码完成", barcode);

    public override void OnStop() => Devices.扫码枪.扫码.FrameReceived -= OnScan;
}
```

扫码一次，在「扫码追溯」输出中查看「收到条码 …」。停用采集工程时工作台会释放通道。多个工程需要条码时，只让一个工程打开通道，其他工程订阅同名、同类型事件。

没有扫码枪时，可在另一个工程的 `OnStart()` 中单独调用 `Events.Publish("扫码完成", "ABC123");` 验证订阅。先启动订阅方，错过的事件不会补发。

## 构建

Windows 使用完整 .NET SDK 10 或 11，包含 dotnet-format 的 Roslyn 组件。CMake 会把宿主及 SDK 放到程序目录下的 extensions 子目录。运行时需匹配 Workbench.Host.runtimeconfig.json 中列出的 .NET Desktop Runtime 主版本。纯 Qt 构建可以配置 -DWORKBENCH_CSHARP=OFF。
