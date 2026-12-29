# 使用 VS Code 开发 C# 扩展

现场界面、账号、设备通讯和运行中心由 Qt 管理。工程师和管理员点击左下角头像 → 扩展开发，或按 Ctrl+Alt+D 打开工程管理窗口。网页和无窗口服务不提供开发入口。

**只打开、编译和运行可信工程。** MSBuild 可以执行构建脚本。每个工程在独立的本机进程中运行，拥有当前 Windows 用户的文件和网络权限，能够读写现场设备。进程隔离不提供安全沙箱。请先在离线工程调试。

**v1.0.55 沿用 SDK 3.0 和 Workbench 插件 1.6.1。** 使用 SDK 2.x 的工程需要按[工程生命周期](#工程生命周期)更新方法名并重新生成。使用过 v1.0.22 共享事件的工程，还需按[跨工程事件](#跨工程事件)更新两端源码。

## 首次使用

1. 开发机安装 Windows x64 .NET SDK 10 或 11、桌面版 VS Code 和微软 C# 扩展 `ms-dotnettools.csharp`。首次构建可能需要还原 .NET 10 Windows 桌面目标包。宿主固定编译为 `net10.0-windows`。运行机推荐安装 x64 .NET 10 Desktop Runtime。仅有更高主版本时允许向前滚动。
2. 在 Qt 扩展工程窗口点击「安装 VS Code 插件」。也可在 VS Code 的「扩展 → 从 VSIX 安装」选择程序目录中的 `extensions/Workbench.vsix`。安装后重新加载 VS Code 窗口。
3. 点击「在 VS Code 中打开」。使用 Qt 生成的 `Workbench.code-workspace` 打开整个工作区。单独打开子目录或 .sln 可以编辑、编译，但没有 Qt 联动。保留 Qt 工程师登录，管理窗口可以关闭。
4. 在 VS Code 资源管理器的「通讯调试工具」里查看工程、设备和事件。右键「扩展工程」可在 Qt 新建解决方案。在上方资源管理器右键工程目录，选择「生成」。成功后在「通讯调试工具」中启动、停止、重启、调试、查看输出或导出。Qt 会弹窗确认外部的启停和调试请求。若状态过期，点击刷新。
5. 在源文件中输入 `Devices.` 获得提示。右键设备或变量名选择「在 Qt 中定位」。F12、Shift+F12、F2 使用 VS Code 的 C# 定义、引用和重命名功能。图形化界面没有反向代码跳转。右键设备树中的变量可插入代码片段，请在适合的方法中使用并按类型填写参数。

## 源码、编译与运行

现场工程 `project.json` 旁会生成 `project.Extensions/Workbench.code-workspace`。VS Code 直接打开每个工程的源码目录，展开 `Collector` 就能看到 `Collector.cs`。磁盘上仍保留独立解决方案、SDK 和生成代码。

工作台在工作区文件旁维护 `Workbench.g.slnx`，让 C# Dev Kit 在隐藏项目文件时也能加载所有工程、提供代码提示和管理 NuGet 依赖。新增工程后会自动更新这份索引。每个工程仍单独编译、导出和运行。请勿手动修改生成的索引。升级后先打开一次「扩展开发」，已打开的 VS Code 窗口请重新加载。

**复制或替换扩展工程**时，先停止要替换的工程并备份原目录。将整个解决方案文件夹放到当前现场工程旁的 `project.Extensions` 下。例如调宽工程应同时包含以下两个文件。

- `project.Extensions/WidthControl/WidthControl.sln`
- `project.Extensions/WidthControl/WidthControl/WidthControl.csproj`

打开「扩展开发」时会扫描该目录。窗口打开期间，工程增减会自动同步，也可以点击「刷新」。如有正在运行或校验的工程受影响，工作台会保留原列表，待相关操作结束后再刷新。无需删除 `studio-drafts.ini`。首次复制到另一台电脑时，请核对现场工程 `project.json` 中的设备、变量和产线，再到 VS 重新生成并按需授权。仅复制扩展目录不会导入现场配置。

在上方的资源管理器中右键单个工程目录，例如 `Collector`。即使编辑器里开着 `Traceability.cs`，菜单也针对 `Collector`。工作区默认隐藏 `.csproj`。

- 安装并启用微软 C# Dev Kit（`ms-dotnettools.csdevkit`）后，右键可直接选择「生成」「重新生成」「清除」「还原」「发布」，也能调试、添加或移除项目引用、管理 NuGet 包和用户机密。C# Dev Kit 已提供的目录菜单会沿用原有入口。
- 「生成」使用 C# Dev Kit 当前配置。也可以在 Visual Studio 中打开对应的独立 `.sln` 生成工程。无论选择 Debug 还是 Release，工作台都读取最后一次成功生成的结果。调试前建议先生成 Debug，部署前建议生成 Release。
- 右键「通讯调试工具」可以启动、重启、停止、调试、查看输出、导出工程或打开项目文件。原生 C# 的「发布」使用项目发布设置，工作台无需这一步。
- 希望始终看到项目文件时，在工作区 `files.exclude` 里将 `**/*.csproj` 设为 `false`。若明确显示 `*.sln`、`**/Workbench.SDK.dll`、`**/Workbench.SDK.xml` 或 `**/Workbench.g.cs`，下次工作台同步会打开上一级解决方案目录。工作台会保留这些选择。

首次升级后，先在工作台打开「扩展开发」。同步会在每个解决方案目录中维护 `Workbench.g.targets`，向对应的 `.csproj` 添加一行导入，保留自定义依赖和源码。VS 生成成功后，MSBuild 在项目的 `obj/Workbench.lastbuild` 中记录本次输入、输出目录和文件摘要。请保留此导入，使用项目目录内的输出路径。首次同步、清除、生成失败或从其他电脑复制源码后，请在 VS 重新生成。

每个工程的 `.csproj` 和源码仍可直接编辑。开发者可创建文件夹、多个 .cs 文件、WPF XAML 或添加 NuGet 引用。请保留入口程序集名称、SDK 引用和 `Workbench.g.cs` 的编译链接。使用 Windows Forms 时可在项目中启用 UseWindowsForms。Qt 维护绑定文件、设备目录和工作区的 folders 列表，避免手工修改生成内容。

| 操作 | 效果 |
| --- | --- |
| Ctrl+S | 保存到磁盘，正在运行的版本保持不变 |
| F9、F5 | 在入口处设置断点，调试当前工程。工作台加载 VS 已生成的版本，宿主最多等待调试器 60 秒。调试会读写真实设备，不加入自动启动 |
| 停止调试 | 调试器可能直接结束进程。需要执行 OnShutdown 清理时，先让断点继续运行，再从 Qt 停止 |
| 生成、Ctrl+Shift+B | 右键指定工程，或在 C# 编辑器中按快捷键生成当前文件所属项目。生成操作不会启停工程 |
| 启动 | 工程师启动前，工作台检查生成记录、源码、绑定、输出文件和入口类，将通过校验的文件复制到本机 Runtime 目录运行。启动成功后保存自动启动计划 |
| 重启 | 校验通过后停止原进程并切换版本。源码已改但未生成、生成失败或输出损坏时，保留原进程、授权和自动启动计划 |
| 停止 | 清除自动启动计划，取消待发请求。已经发出的指令无法撤回 |
| 导出 | 另存当前工程的源码、项目文件、生成的绑定及 SDK，可单独构建。不包含 bin、obj 和已授权部署 |

编辑后先保存并在 VS 生成，再启动、重启或调试。工作台检查磁盘上已保存的文件，无法读取编辑器中未保存的内容。通过 VS Code 插件发起启停时会先保存所选工程的修改。若提示源码变动，请回到 VS 重新生成。外部依赖或工具链有变化时，也应手动重新生成。

工作台不会运行项目的构建脚本。工程师启动和重启时校验 VS 输出。自动恢复和现场人员启动使用工作台保留的运行副本，单独生成、清除或修改源码不会改变这些副本。现场人员只能启动工程师已授权的版本。

## 工程生命周期

一个工程只保留一个可无参实例化的非抽象 `Extension` 子类。**初始化方法返回后，工程继续运行。** 例如追溯工程在初始化时订阅「扫码完成」，之后每收到一条消息就调用一次 `OnBarcode`。无需用无限循环维持工程运行。

| 阶段 | 旧方法 | SDK 3.0 方法 | 调用时机 |
| --- | --- | --- | --- |
| 同步初始化 | `OnStart()` | `OnInitialize()` | 每次启动时执行一次，可订阅事件、注册操作 |
| 异步初始化 | `OnStartAsync()` | `OnInitializeAsync()` | 工作台等待返回的任务完成，再将工程标记为运行中 |
| 同步清理 | `OnStop()` | `OnShutdown()` | 正常停止时释放资源 |
| 异步清理 | `OnStopAsync()` | `OnShutdownAsync()` | 正常停止时等待清理完成，超过停止时限会强制结束进程 |

每个阶段按需重写同步或异步方法中的一个。宿主调用异步方法，默认实现转调同步方法。重写异步方法后，只有显式调用对应的基类实现才会转调同步方法。长任务应观察 `Stopping` 取消令牌。进入清理阶段时令牌已取消，不能再发起设备请求。

### 已有工程升级

1. 升级工作台后，以工程师身份打开「扩展开发」同步 SDK 和中文注释。工作台保留原有业务源码。使用 VS Code 时请安装配套插件并重新加载窗口。
2. 对照上表修改 `Extension` 子类中已有的重写方法和对应的 `base` 调用，保留原来的返回类型与业务逻辑。设备通道的 `StartAsync()` 和 `StopAsync()` 名称不变。
3. 在 VS 或 VS Code 重新生成各工程。旧 SDK 生成的运行副本不能在新版启动。由工程师启动新版本，核对运行结果和自动启动计划，按需重新授权现场人员。

多个工程可同时运行。请明确同一写入地址的责任方。同一 Windows 用户只能运行一个 Qt 工作台。关闭 VS Code 不会停止正式运行的扩展。Qt 账号退出会关闭本机插件通道和调试任务，正式任务继续运行；外部编辑器和源码文件仍需通过 Windows 权限保护。

## 现场交接

- 在「属性」填写用途、负责人和版本，加载版本后可勾选「允许现场人员启停此版本」。操作员可在运行中心确认启停。保存源码不改变已授权产物。切换运行版本或设备、产线绑定失效后需重新审核。
- 点击标题栏「后台任务」，或进入「系统设置 → 通讯引擎 → 运行中心」。异常会标红，点击任务的「查看记录」筛选。每次启动恢复最近 300 条记录，工程日志目录下的 tasks 日期文件保留最近 30 份。操作记录包括实际写入回执、SDK 读取、自由协议收发、扩展启停与业务日志。业务日志由开发者提供，不能覆盖扩展绕开 SDK 自行执行的网络和文件操作。记录可能包含生产数据，请勿写入凭据。
- 变量详情仅用成功回执更新最后写入来源、时间和值。记录按设备路由和点位绑定区分，重启后只回溯最近的记录。PLC 程序或其他软件直接修改寄存器不在跟踪范围内。

## 读取和订阅

下面假定设备名为「一号线」，变量「速度」为无小数位的 Int16。在入口类中声明要发布的速度事件。实际使用时从代码提示中选取工程内的名称。

```csharp
using Workbench.SDK;

public sealed class SpeedMonitor : Extension
{
    private static readonly Topic<short> 速度更新 = new("速度更新");

    public override async Task OnInitializeAsync()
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

    private void OnSpeed(short value) => 速度更新.Publish(value);
}
```

- 每次调用 `ReadAsync()` 或 `ReadWithResultAsync()` 相当于在变量表手动读取一次。即使同时读取同一变量，工作台也会逐次发送请求，每次返回对应的读数。读取沿用设备的通讯队列和最小 I/O 间隔。
- 关闭轮询后仍可主动读取。成功时会更新变量表、关联的实时监控和采样订阅。主动读取和订阅都不会自动打开轮询。
- `HasValue` 表示是否有有效缓存。首次查询未订阅点的 `Value` 或 `HasValue` 会向工作台同步该点的缓存，并跟踪后续更新直到本工程退出。此操作不访问 PLC。没有读数时强类型 `Value` 会抛出异常。
- 有小数位的整数以 decimal 表示，普通整数按符号和位宽映射。Bool、Float、Double、String、Hex 分别对应 bool、float、double、string、byte[]。
- 同一工程可同时访问多个设备，例如 `await Devices.二号线.目标.WriteAsync(value);`。写入沿用 Qt 的连接状态、变量权限、类型校验和通讯队列。写入成功表示收到通讯回执。
- 使用 `Devices.GetAll()`、`device.Variables`、`Variables.GetById<short>(key)` 获取实例。设备或变量名称经过标识符转换，同名加序号。运行中已绑定的设备、变量配置或排列变化会使当前共享该表的扩展停止，重新启动时使用新绑定。
- `await Devices.AddAsync(new DeviceConfig("新设备", "modbus-tcp", "127.0.0.1:1502"))` 会保存为设备管理中的新设备，默认不连接。先检查是否已存在，避免重复创建。通过返回的设备对象调用 `ConnectAsync()` 或 `DisconnectAsync()` 提交连接请求，实际状态查看 `IsConnected`。
- 对自由协议变量，主动上报用 `FrameReceived`，只需发送用 `SendAsync`，需要应答用 [RequestAsync](#自由协议请求与应答)。收发沿用工作台的独占通道和变量配置的起止符。
- 另一工程在自己的入口类里声明同名、同类型的事件，在 `OnInitialize()` 中调用 `速度更新.Subscribe(n => Log.Info(n.ToString()))`。通过 `Extensions.Traceability.IsRunning` 查询工程状态。
- 初始化、关闭和 `UI.AddCommand`、`UI.AddMenuItem` 的按钮处理器在扩展的 STA 界面线程执行。长任务应观察 `Stopping` 取消令牌。在 `OnShutdown` 或 `OnShutdownAsync` 中清理资源，停止后不再接受新的设备请求。

### 自由协议请求与应答

先连接设备，调用一次 `await channel.StartAsync()`，结束时用 `StopAsync()` 释放通道。以下是 `examples/CameraScan` 模拟相机的约定，真实指令和帧尾须按机型手册配置。示例已配置 CR LF，无需在字符串末尾再加换行。

```csharp
private async Task<string> ReadCodeAsync(uint request)
{
    var channel = Devices.视界相机.扫码;
    string prefix = $"CODE,{request},";
    return await channel.RequestAsync($"TRIGGER,{request}", 1200,
        text => text.StartsWith(prefix, StringComparison.Ordinal) || text == $"NOREAD,{request}", Stopping);
}
```

- 每次只发一帧，等待第一个匹配结果。没有匹配函数时取第一帧。上例忽略 ACK 和其他请求号，返回完整的 CODE 或 NOREAD 文本。无需另行订阅，原有收帧事件仍会收到每一帧，包括重复帧。
- `RequestFrameAsync` 使用 `Func<RawFrame,bool>` 匹配，返回的 `RawFrame` 包含文本、原始十六进制字节、通道和时间。指定 `hex:true` 可按十六进制发送。匹配函数运行在有序回调线程内，应快速返回，避免同步等待其他事件。
- 同一通道等待应答时，新的请求和普通发送都会抛出 `InvalidOperationException`。不同通道各自独立。超时覆盖发送和等待应答，抛出 `TimeoutException`。取消等待会抛出 `OperationCanceledException`，已发出的指令无法撤回。程序不会自动重发。
- 对已发出但结果不确定的请求，下一次请求前须先确认设备已同步，再调用 `ResetRequestState()`。此方法只解除请求限制，不清空设备缓存。模拟相机回显唯一请求号，下一轮可以按编号排除迟到结果。无编号的设备应按厂商协议重新同步后再继续。

完整示例见安装目录的 `examples/CameraScan/README.md`。打开同目录的「打开相机扫码示例.cmd」，启动扩展后由模拟 PLC 递增请求号。该示例只连接本机回环，相机作为产线离散设备保留独立卡片。

### 现有扩展升级

工作台、宿主和 SDK 应成套更新。启动、生成记录校验和历史清理均使用协议版本 2。版本不匹配时会拒绝加载。更新后打开「扩展开发」同步 SDK，在 VS 或 VS Code 重新生成修改过的工程。工作台继续按版本和现场绑定校验授权。

**涉及窗口操作的回调需要检查线程。** 采样、设备状态、通信完成、报警和同步事件按接收顺序在后台执行。每个异步事件订阅有独立队列。服务和 Hook 可并发执行，应保护共享的可变状态。更新 WPF 控件时，请使用创建窗口的调度器，例如 `await window.Dispatcher.InvokeAsync(() => label.Content = text);`。避免在同步回调里阻塞等待其他回调。同步执行超过 200 ms 时会在返回后记录警告，异步等待时间不计入。

工作区启动时按工程保留最近三份运行快照，另保留当前部署、已授权版本和正在使用的版本。清理只处理工作台可识别且内容校验一致的快照，跳过链接、未知目录和内容已改变的副本。源码和 VS 生成目录保持原样。

## 跨工程事件

每个扩展在独立进程中运行。将用到的 `Topic<T>` 声明在各自入口类中，工作台按事件名称转发，SDK 校验数据类型。无需在 Qt 注册事件，也无需互相引用项目。先启动订阅方，再启动发布方。

两个工程都使用 `"扫码完成"` 和 `string`。字段名可以不同，F2 重命名本地字段不会改变引号内的事件名称。编译器检查当前工程的参数和回调，插件可在打开的工作区中检查同名事件的类型。名称拼写不同会被当成两个独立事件。

**从 v1.0.22 升级**时，工作台会移除自动添加的 `../../Shared/Topics.cs` 编译链接，保留原文件及业务代码。请从原文件取出各工程实际使用的声明，改成下面的私有字段，并把调用中的 `Topics.扫码完成` 改为 `扫码完成`。其他事件同样处理，保留原事件名称和类型。如果手工修改过链接，也要检查项目文件。仅用来存放旧声明的文件可备份到工作区外。

**Collector 收到扫码枪的完整报文后发布**

```csharp
private static readonly Topic<string> 扫码完成 = new("扫码完成");

private void OnScan(string barcode)
{
    扫码完成.Publish(barcode);
}
```

**Traceability 启动时订阅，收到条码后写入并回读**

```csharp
private static readonly Topic<string> 扫码完成 = new("扫码完成");

public override void OnInitialize()
{
    扫码完成.Subscribe(OnBarcode);
}

private async Task OnBarcode(string barcode)
{
    var target = Devices.测试PLC.条码;
    await target.WriteAsync(barcode);
    string actual = await target.ReadAsync();
    if (actual != barcode) Log.Error($"条码回读不一致，收到「{actual}」");
}
```

- `FrameReceived += OnScan` 连接扫码枪与采集方法。`扫码完成` 连接采集工程与追溯工程。发布时只通知当前订阅者，不等待处理结果，不保存历史。
- 同步回调返回 `void`。异步回调返回 `Task`，避免使用 `async void`。每个异步订阅独立按序处理，上一条结束后才开始下一条。异常会记录到日志并继续处理下一条。
- 每个异步订阅默认最多排队 64 条，可用 `扫码完成.Subscribe(OnBarcode, capacity: 128)` 调整。队列满时拒绝新消息并记录错误。需要确认结果时使用工程间服务。
- 工程停止时自动解除订阅，清除待处理队列，释放自由协议通道。耗时操作请传入 `Stopping`。已发出的设备写入无法撤回。要提前解除单个订阅，可保存返回值并调用 `Dispose()`。
- 按 Shift+F12 查看当前字段的引用，跨工程检查收发双方请用插件的事件树。保存只更新源码和提示，运行中的版本不会切换。变更名称或类型时，请在同一停机窗口更新并生成相关工程，启动订阅方后再启动发布方。切换版本后按需重新授权。
- 仅运行时才知道名称的事件仍可用 `Events.Publish(name, value)` 和 `Events.Subscribe<string>(name, handler)`。收发双方应使用相同名称和类型，类型不一致时记录错误并跳过该消息。

### 查看事件的发布方和订阅方

在受信任的 `Workbench.code-workspace` 中，展开 VS Code 资源管理器的「通讯调试工具 → 事件」。内置扫码示例的关系如下。

```text
扫码完成  [string]  1 个发布方 · 1 个订阅方
├─ ↑ 发布  Collector.OnScan
└─ ↓ 订阅  Traceability.OnBarcode
```

- 点击发布方定位到 `Publish` 调用。点击订阅方定位到回调方法，右键选择「跳转到订阅语句」查看在哪里调用了 `Subscribe`。内联回调会定位到表达式。
- 点击事件声明或调用上方的「发布方」或「订阅方」数量可以跨工程跳转。存在多个位置时，从列表选择工程、文件及行号。若提示没有显示，请检查 VS Code 的 `editor.codeLens` 设置。
- 右键事件或 C# 调用，选择「查找事件发布与订阅」可以同时查看两端。悬停事件可查看中文说明。收发类型不同会显示警告。未引用的定义标为「未使用」。
- 数量按源码中的调用位置统计，重复扫码不会增加计数。修改代码后会自动更新，包括尚未保存的修改。也可以点击「通讯调试工具」标题栏的刷新按钮。

插件使用随附的 Roslyn 分别分析各工程中的只读 `Topic<T>` 字段和只读属性，读取名称、类型和 XML 注释。点击事件分组或单个事件旁的文件图标可选择工程，跳转到对应声明。分析时无需运行 Qt、编译用户工程或连接设备。可识别强类型调用及名称为编译期常量的 `Events` 调用。只有运行时才确定的名称、反射调用或依赖自定义构建条件的代码可能无法显示。

### 运行时事件监控与数据查看

使用工程师或管理员账号打开「扩展开发 → 事件监控」。也可以在 VS Code 的「事件」树上点击监控图标，或右键发布方、订阅方或 C# 调用语句，选择「在 Qt 中监控事件」。插件只发送筛选用的事件名。筛选列表包含已有运行记录中的事件，以及从 VS Code 选中的事件。首次发布前也可以从 VS Code 打开该事件并等待数据。Qt 在独立窗口里显示运行数据，打开窗口不会启动工程或读写设备。

1. 以扫码示例为例，先启动 Traceability，再启动 Collector。点击「模拟扫码」，在事件监控中选择「扫码完成」，再点击「重发上次条码」。两次发布的编号不同，数据相同。
2. 点击任意一行，左侧查看发布值和原始 JSON，右侧查看每个订阅方法、状态、耗时及错误。同一工程订阅多次时，方法后的序号区分本次发布的各个订阅。点击「复制」复制左侧当前内容。字节数组可切换十六进制和 JSON 中的 Base64 字符串。
3. 按事件、发布或订阅工程、状态筛选，或搜索条码、回调和错误。选中旧记录可以固定查看，点击「跟随最新」回到最新一条。暂停显示会冻结当前列表和回执，后台工程及记录仍会继续。顶部状态数量按保留记录统计，「匹配」显示筛选结果数。

| 看到的状态 | 如何判断 |
| --- | --- |
| 等待回执、排队中、执行中 | 等待工程确认、已进入异步队列或回调正在执行。耗时从开始处理算起，不含排队时间。 |
| 回调返回 | 所有已订阅的方法均正常返回。回调内部可能自行处理错误，PLC 写入与回读结果仍需核对工程输出。 |
| 无订阅 | 本次广播的各个工程都确认没有订阅。检查订阅工程是否已启动、事件名是否一致。已错过的消息不会补发。 |
| 类型不符、队列已满、回调异常、已取消、已中断 | 打开详情逐项查看。工程停止时尚未返回的回调会标记中断，已发出的设备操作可能仍会完成。 |

工作台在有配置权限期间接收事件，动态名称的 `Events` 消息同样可见。监控记录只放在内存中，最多 500 条，按约 8 MiB 的记录预算移出最早的数据。暂停期间另保留一份冻结视图。单条 JSON 超过 128 K 字符时仅保留开头并标注截断，实际传递的值保持完整。清空记录、切换账号、失去配置权限或退出时清除监控数据。工程自行输出的业务日志和已有的运行审计仍按各自规则保存。

## 批量读写与多点订阅

下面的代码可放在 `OnInitializeAsync()` 中。批量请求按设备并行，同一设备按输入顺序下发，沿用原有通讯队列。每个点位都有独立的 `CommunicationResult`，结果顺序与传入顺序一致。某项被拒绝时，其他项继续执行。批量写入不具备事务性，已写入的值不会回滚。

```csharp
var speed = Devices.一号线.速度;
var temp = Devices.二号线.温度;
using var subscription = Variables.Subscribe(
    new Variable[] { speed, temp },
    sample => Log.Info($"{sample.Name} = {sample.Value}"),
    changesOnly: true);

var values = await Variables.ReadBatchAsync(speed, temp);
foreach (var item in values.Items)
    Log.Info($"{item.VariableId} · {item.Error?.Message ?? item.Value}");

var written = await Variables.WriteBatchAsync(
    (Devices.一号线.目标, 138), (Devices.二号线.目标, 140));
foreach (var item in written.Items.Where(r => !r.Success))
    Log.Warn($"{item.VariableId} · {item.Error!.Code}");
```

`Subscribe` 默认通知每次有效采集和自由协议帧。传入 `changesOnly: true` 只接收值变化。重复点位只注册一次。示例在方法退出时取消订阅，需要长期监听时将返回值保存在字段中，在 `OnShutdown()` 调用 `Dispose()`。订阅沿用已有采集，不会更改轮询配置。

## 运行时目录

v1.0.53 起，需要按配置增减设备的工程可以在 `.csproj` 的 `PropertyGroup` 内添加 `<WorkbenchRuntimeCatalog>true</WorkbenchRuntimeCatalog>`。打开扩展开发同步文件，再生成一次。原有按名称生成的 C# 成员不适用于该模式。

- `Lines.GetById(id).GetStations()` 枚举本线工站。`station.ParameterBindings` 保存参数 ID 到变量 ID 的映射。单次参数下发以 `e.Targets` 为准，空工站 ID 表示线主控。
- `Devices.GetById(id).GetPoint<decimal>("yxd-mes-width","target")` 获取本设备的唯一目标宽度。按定义点位的模板和槽位识别，支持模板包含关系。缺失、重复或类型错误会报错。
- Hook 的 `slotTemplate` 和 `slotKey` 一起使用。只要任一目标匹配就对整次操作调用一次，处理器应检查其余目标。前置和替代规则持久化，扩展未运行时仍拒绝匹配操作。
- 跨回执任务可用 `Project.HoldConfiguration(说明, 产线ID, 参数ID)` 保护正在使用的绑定，在任务结束的 `finally` 中释放。保护期间请等待任务结束再保存配置或正常退出。

工程师保存绑定变化后，工作台会短暂停止正在运行的动态工程，重新核验源文件、原构建输出和现场绑定，再启动同一版本。更换二进制、账号切换、调试、原本停止、未登录工程师等情况需手动检查。旧的现场授权不会转移到新的绑定。日常增减设备不需改源码或编译。参见 [多产线调宽](../examples/YxdWidthControl/README.md)。

## 产线、工站与报警（默认静态目录）

在现场工程配置产线后，输入 `Lines.`，从中文提示中选取产线，再选择 `Stations` 或 `Parameters`。同名成员自动加序号。也可用 `Lines.GetAll()`、`Lines.GetById(id)`、`line.GetStations()`、`line.GetParameters()` 遍历目录。调整产线、工站的控制绑定、状态映射、参数或报警规则后，使用这份共享目录的运行工程会停止，需重新检查、在 VS 生成并按需授权。只改看板指标不影响扩展。下面各段按需单独使用，控制命令会写入实际设备。

```csharp
var line = Lines.一号线;
var station = line.Stations.上板机;
var snapshot = await station.GetSnapshotAsync();
Log.Info($"上板机状态 {snapshot.State}，活动报警 {snapshot.Alarms.Length}");
var width = line.Parameters.一轨宽度;
var reading = await width.ReadAsync();
Log.Info(reading.Mixed ? reading.Details : reading.Summary);
```

| 调用 | 现场行为 |
| --- | --- |
| `await line.StartAsync()` | 在 Qt 核对范围和写入目标，确认后下发 |
| `await station.StopAsync()` | 按该工站的停止配置直接下发 |
| `await station.ResetAsync()` | 先检查本工站和整线报警是否已确认，再请求现场确认，执行前重新检查 |
| `await line.CancelHoldAsync()` | 撤销保持补发，保留已经写入的值 |
| `await width.WriteAsync(138.0)` | 通过整线参数配置下发，工站运行时弹出现场确认 |

启动、停止、复位和参数写入返回 `LineResult`。通过 `Succeeded`、`Success`、`Total` 判断首次写入情况。`Items` 按目标顺序给出工站、设备、变量标识、写入值和失败原因，`Details` 提供中文摘要。实际运行状态由 `GetSnapshotAsync()` 查询。整线操作只触发一次，按各工站的绑定值和写入方式执行。单独启动或停止已绑定状态点位的工站，仍会每 5 秒核对状态并向未到位工站补发。扩展退出后撤销该工程的保持和等待连接的操作，已经发出的脉冲由通讯层完成回零。

```csharp
var station = Lines.一号线.Stations.上板机;
var alarm = await Alarms.RaiseAsync("扫码失败", station, code: "S01", advice: "检查条码方向");
if (await UI.ConfirmAsync("已核对该次扫码报警？"))
    await alarm.AcknowledgeAsync();
```

- 相同工程、范围和名称的活动报警只保留一次。故障消除后调用 `await Alarms.ClearAsync("扫码失败", station)`。省略范围可发布工程级报警。只能解除本工程发布的报警，停止工程后仍活动的业务报警以「扩展已停止」记入历史。
- `Alarms.GetActiveAsync()` 和 `Alarms.GetHistoryAsync()` 也能查看现场规则报警。重写 `OnAlarm(Alarm alarm)` 和 `OnAlarmCleared(Alarm alarm)` 接收新增及结束通知。确认只对当前这一次报警有效，恢复又触发时要重新核对。确认不会解除报警。

## 操作 Hook

工作台将 `Hooks`、`HookContext`、`HookResult` 写进每个工程自己的 `Workbench.g.cs`，通过 SDK 的 `Services` 请求和应答。打开一次扩展开发同步目录，再到 VS 生成。各工程无需公共源码目录，可分别为自定义操作注册处理器。

| 入口 | 使用的常量 | 可选筛选 |
| --- | --- | --- |
| 整线参数下发 | `Hooks.ParameterWrite` | `lineId`、参数 `targetId` |
| 整线控制 | `Hooks.LineStart`、`LineStop`、`LineReset` | `lineId` |
| 工站控制 | `Hooks.StationStart`、`StationStop`、`StationReset` | `lineId`、工站 `targetId` |
| 直接写普通变量 | `Hooks.VariableWrite` | 变量 `targetId` |

以下代码放在 [WidthControl 示例](../examples/WidthControl/README.md) 的扩展类中，演示同一操作的三个阶段。完整示例还会读取每台设备的就绪点，并在到位后复位。

```csharp
public override void OnInitialize()
{
    var width = Lines.整线调宽测试线.Parameters.宽度;
    Hooks.Before(Hooks.ParameterWrite, e =>
    {
        if (e.Targets.Length != 3) e.Cancel("请核对三个工站的宽度绑定");
        return Task.CompletedTask;
    }, priority: -10, lineId: width.LineId, targetId: width.Id);

    Hooks.Replace(Hooks.ParameterWrite, async e =>
    {
        if (e.Value == "0") return e.Fail("示例不接受零宽度");
        return await e.NextAsync();
    }, lineId: width.LineId, targetId: width.Id);

    Hooks.After(Hooks.ParameterWrite, e =>
    {
        Log.Info($"{e.OperationId} · {e.OriginalValue} → {e.Value} · {e.Success}");
        foreach (var item in e.Result!.Items ?? [])
            Log.Info($"{item.Name} · {item.VariableId} · {item.Success} {item.Error}");
        return Task.CompletedTask;
    }, lineId: width.LineId, targetId: width.Id);
}
```

- 先执行工作台原有权限、确认和报警检查。桌面、Web 和扩展发起同一类操作时走同一入口。每个阶段按 `priority` 从小到大执行，同优先级按工程 ID 和注册顺序执行。各注册方法返回 `IDisposable`，可在运行中注销。
- `Before` 可用 `e.Cancel("原因")` 拒绝操作，或修改 `e.Value`。仅参数和直接写变量允许改值，提交前重新验证点位、输入格式和操作有效性。运行中的产线如果改值需要重新核对。可使用 `e.Targets`、`e.Source`、`e.LineId`、`e.StationId`、`e.ParameterId`、`e.DeviceId`、`e.VariableId` 区分目标和来源。
- `Replace` 返回 `e.Ok(数据)` 或 `e.Fail("原因")` 接管操作。需要继续时只调用一次 `await e.NextAsync()`，由下一层或原方法执行。转交后保留真实写入回执。参数已写入但后续处理失败时，`LineResult.PostError` 提供原因，`Succeeded` 为假。直接接管会标记 `Replaced`，不会伪造 PLC 回执。不要在同一操作内重新调用同一目标。
- `After` 读取 `e.Result` 的 `Success`、`Error`、`Cancelled`、`Replaced`、`Items`。也会收到前置取消和部分失败的结果。回执代表首次下发，设备到位需另行读取。后置异常会提示并记日志，不能撤销已完成的写入。整线拆分、保持补发和脉冲回零不重复触发变量钩子。
- 每个处理器默认有 10 秒执行时间，等候 `NextAsync` 的时间由下一层负责。异步等待请传入 `e.Cancellation`。同一动作同一目标正在执行时会拒绝重复请求。离开回调后不应从该回调继续下发指令。
- 工程师正常启动工程后，前置和替代规则保存在现场工程的 `operationHooks`。相应工程未运行、无权操作、检查异常或超时都会拒绝受保护的操作。调试或操作员启动无法清除已保存的检查。需要移除规则时，工程师可注销注册，或移除注册代码，在 VS 生成并正常重启该工程。独立 `--serve` 不加载桌面扩展，已绑定检查的操作同样会被拦截。只注册 `After` 用于观察，工程停止后不再收到通知。
- 软件停止指令也可被 Hook 拦截。将急停和设备保护保留在设备控制系统中。

### 自定义操作

内置操作由工作台触发。自定义操作的名称、数据类型、业务主体和返回值由开发者约定。调用方可以等待结果，处理器之间通过 JSON 交换数据。

```csharp
Hooks.Before("扫码入站", e =>
{
    string code = e.Read<string>()?.Trim() ?? "";
    if (code.Length == 0) e.Cancel("空条码");
    else e.SetData(code);
    return Task.CompletedTask;
});

Hooks.Replace("扫码入站", async e =>
{
    if (e.Read<string>() == "DEMO") return e.Ok("模拟入站");
    return await e.NextAsync();
});

Hooks.After("扫码入站", e =>
{
    Log.Info(e.Success ? "入站完成" : e.Result!.Error);
    return Task.CompletedTask;
});

UI.AddCommand("测试入站", async () =>
{
    var result = await Hooks.ExecuteAsync("扫码入站", " PCB001 ",
        e => Task.FromResult(e.Ok($"已处理 {e.Read<string>()}")));
    UI.Notify(result.Success ? result.Read<string>()! : result.Error);
});
```

省略业务主体时，默认返回处理后的输入数据。使用 `Hooks.ExecuteAsync` 不能模拟内置的控制指令。仅需广播消息时仍使用 `Events.Publish`。

## 工作台按钮、菜单与通知

在 `OnInitialize()` 中注册操作。扫码示例假定本工程已启动该自由协议通道。`AddCommand` 同时显示在「运行中心」和标题栏「扩展操作」中。`AddMenuItem` 在标题栏菜单中按组显示。异步处理期间同一入口禁用，返回的 `IDisposable` 可提前移除入口。

```csharp
UI.AddCommand("重新扫码", async () =>
{
    if (!await UI.ConfirmAsync("确认重新扫码？")) return;
    await Devices.扫码枪.扫码.SendAsync("SCAN");
    UI.Notify("扫码指令已发送");
});
UI.AddMenuItem("维护", "采集状态", () =>
    UI.ShowMessageAsync(Devices.一号线.IsConnected ? "已连接" : "离线"));
```

通知直接显示在工作台。对话框需要当前用户有操作权限。工程师可操作运行中的工程，操作员仅可操作已授权的正式运行版本。产线控制、参数下发和报警确认也执行这一检查。账号或授权变化后原弹窗失效。同时仅显示一个扩展对话框，后续请求收到 `WorkbenchException`，其 `Code` 为 `Busy`。现场下发被用户取消时为 `Cancelled`，权限不足时为 `AccessDenied`。

## 工程间服务调用

服务提供方先启动，在 `Traceability` 的 `OnInitialize()` 注册服务。异步示例假设现场工程目录已有逐行保存条码的 `工单清单.txt`。每个工程内服务名唯一，调用注册对象的 `Dispose()` 后停止接受新请求。

```csharp
Services.Register<string, bool>("检查条码", code => code.StartsWith("PCB-"));
Services.RegisterAsync<string, bool>("核对工单", async (barcode, token) =>
{
    var path = System.IO.Path.Combine(Project.Directory, "工单清单.txt");
    var lines = await System.IO.File.ReadAllLinesAsync(path, token);
    return lines.Contains(barcode);
});
```

调用方在异步方法中按工程标识和服务名调用。服务发现使用 `await Services.GetAllAsync()`。请求和返回值使用 JSON 传递，两端约定一致的数据类型。

```csharp
try
{
    bool ok = await Services.CallAsync<bool>(Extensions.Traceability.Name,
        "检查条码", "PCB-001", TimeSpan.FromSeconds(3), Stopping);
    Log.Info(ok ? "通过" : "条码无效");
}
catch (TimeoutException) { Log.Warn("检查条码超时"); }
catch (WorkbenchException e) { Log.Warn($"{e.Code} · {e.Message}"); }
```

默认超时为 10 秒。未注册或提供方退出时返回 `ServiceUnavailable`，服务处理器抛出异常时返回 `ServiceError`。主动取消会抛出 `OperationCanceledException`。超时、调用方取消或退出时通知异步处理器取消，处理器应在耗时操作中使用令牌。已经完成的外部操作无法撤销。工作台不自动重试。需要广播且无需返回值时继续使用 `Events.Publish`。

## 通信回调与回执

只关心少量点位时，使用 `ValueChanged`、`Changed`、`Variables.Subscribe` 或 `FrameReceived`。取消最后一个处理器后，该点不再推送给本工程，独立跟踪缓存或全局监听的点除外。重写 `OnSample` 或 `OnValueChanged` 会接收全局采样。仅重写 `OnError` 也能收到未订阅点的轮询失败。

普通读数按接收顺序合包，定时周期为 20 ms。达到 256 条、达到批量大小阈值或需要发送回执时提前发送。相同值保留每次采样，变化回调仅在值发生变化时触发。批量传输不改变 PLC 轮询周期。自由协议报文单独转发。持续积压超过队列上限时会记录错误并停止该工程。

| 可重写方法 | 触发条件 |
| --- | --- |
| `OnDeviceConnected(Device device)`、`OnDeviceDisconnected(Device device)` | 在线状态发生切换。启动时用 `IsConnected` 检查已有连接，用 `LastError` 查看当前连接异常 |
| `OnSample(Sample point)` | 每次成功采集普通变量时触发，包括轮询、手动读取和 C# 主动读取。连续读到相同数值也会逐次触发 |
| `OnValueChanged(Sample point)` | 缓存收到不同的有效值，包括首次有效读数。使用 `point.Value` 和 `point.Timestamp` 读取本次快照 |
| `OnFrameReceived(RawFrame frame)` | 自由协议每个完整帧，重复条码也触发。可读 `Channel`、`Text`、`Hex` 和 `Timestamp` |
| `OnCommunicationCompleted(CommunicationResult result)` | 本工程发出的 SDK 请求收到成功或失败回执。连接请求成功表示工作台已受理 |
| `OnWriteCompleted(CommunicationResult result)` | 本工程普通变量写入完成，含写入被拒绝。与通用回执使用同一 Ticket |
| `OnError(Error error)` | 请求失败、轮询失败、解码失败、连接异常或通道异常关闭。后台通知的 Ticket 为 0 |

设备请求的回执由独立通信线程接收。优先使用 `await`，不要在采样回调中无条件再次读取同一点，也不要在写入回调中自动重复写入。如工程已有同名模型，使用 `Workbench.SDK.Sample` 和 `Workbench.SDK.Error` 区分。

### 两台扫码枪并行接收

示例假定两台设备已在线且都配置了「扫码」自由协议变量。

```csharp
using Workbench.SDK;

public sealed class TwoScanners : Extension
{
    public override Task OnInitializeAsync() => Task.WhenAll(
        Devices.扫码枪A.扫码.StartAsync(),
        Devices.扫码枪B.扫码.StartAsync());

    public override void OnFrameReceived(RawFrame frame)
    {
        if (frame.Channel == Devices.扫码枪A.扫码)
            Events.Publish("A线扫码", frame.Text);
        else if (frame.Channel == Devices.扫码枪B.扫码)
            Events.Publish("B线扫码", frame.Text);
    }

    public override void OnError(Workbench.SDK.Error error) =>
        Log.Error($"[{error.Code}] {error.DeviceId}/{error.VariableId} {error.Message}");
}
```

独立连接可分属同一个或不同工程。同一设备或共享串口只允许一个占用方，包括手动和远程终端。通道占用期间该连接的普通读写暂停。发送同一路的下一帧前先等待上一笔完成。调用 `await channel.StopAsync()` 释放指定通道，停止工程时工作台释放该工程的所有通道。断线后该通道关闭，设备重新上线后可再次调用 `StartAsync()`。其它通道继续运行。

### 定位一次通信失败

`ReadAsync()` 返回变量值，`ReadWithResultAsync()` 返回完整读取回执。写入和发送直接使用 `var result = await point.WriteAsync(value);` 或 `var result = await channel.SendAsync(text, hex);` 获取回执。下面的方法可放在入口类中。

```csharp
private async Task ReadSpeedAsync()
{
    try
    {
        var r = await Devices.一号线.速度.ReadWithResultAsync();
        Log.Info($"#{r.Ticket} {r.Address} = {r.Value}，耗时 {r.ElapsedMs} ms");
    }
    catch (CommunicationException ex)
    {
        var r = ex.Result;
        Log.Error($"#{r.Ticket} {r.Operation} {r.DeviceId}/{r.VariableId} {r.Error!.Code} {ex.Message}");
    }
}
```

`Ticket` 在本次工程进程内关联请求与回执。`Timestamp` 是回执时间，`ElapsedMs` 包含工作台排队和处理时间。`Value` 在读取时为读数文本，写入时为提交值，发送时为发送字节数文本。写入成功后如需确认现场结果，请另行回读。通道发送完成不保证对端已处理。

请求失败时，调用方收到 `CommunicationException`。错误回调另行通知，不能替代调用处的异常处理。工程停止时待处理请求可能取消，已发出的指令无法撤回。

| 错误分类 | 含义 |
| --- | --- |
| `Offline`、`Connection`、`NotFound` | 设备离线、连接异常或目标不存在 |
| `ChannelBusy`、`ChannelClosed`、`PulsePending`、`QueueFull` | 通道占用、通道关闭、脉冲待复位或队列已满 |
| `AccessDenied`、`InvalidValue`、`InvalidConfig`、`InvalidOperation` | 变量权限、输入值、配置或操作类型不符合要求 |
| `Timeout`、`Transport`、`PollFailed`、`Decode` | 请求超时、底层通信失败、后台轮询失败或数值解析失败 |
| `Rejected`、`Internal` | 工作台拒绝请求或处理请求时发生内部错误，具体原因见 Message |

## 扫码写入测试 PLC

双击程序目录的 `examples/BarcodeToPlc/打开扫码示例.cmd`，登录工程师账号。先启动「扫码追溯」订阅事件，再启动「数据采集」接收扫码枪报文。在主窗口点击「扩展操作 → 模拟扫码」，选中测试 PLC 查看条码回读。第一次扫码应为 `PCB-000001`。单工程「扫码写入 PLC」也可独立运行。两种方式共用设备和端口，请勿同时运行。

## 扫码枪接入「扫码追溯」

1. 在 Qt 新建名为「扫码枪」的设备，配置自由协议变量「条码」。接收结束符按设备设置，回车换行对应 `0D 0A`。关闭占用该通道的手动收发窗口。
2. 新建「测试PLC」和可读写的 String 变量「条码」。示例使用 Modbus TCP 站号 1，字节序 ABCD，起始地址 400101，长度 32 字节。接入其他 PLC 时，先确认整个地址范围可用于测试。
3. 连接这两台设备，先启动 `Traceability`，再启动 `Collector`。普通工程使用 Qt 连接的设备。独立示例中的 `Collector` 还会启动本机模拟设备。
4. `Collector` 从 `FrameReceived` 获得完整报文，执行 `扫码完成.Publish(barcode)`。`Traceability` 在启动时执行 `扫码完成.Subscribe(OnBarcode)`，依次调用 `WriteAsync` 和 `ReadAsync`。收到相同条码也会再写一次。
5. 查看两个工程的输出和变量页的回读结果。停用时先停止采集，再停止追溯。未订阅时错过的事件不会补发。

未配置可读写的「测试PLC.条码」时，内置追溯模板只记录收到的条码，并提示配置点位。工作台仅在首次创建工程时生成模板，已有工程的用户源码保留。完整源码和点位表见程序目录的 `examples/BarcodeToPlc`。

## 构建应用

CMake 的 deploy 目标生成 Qt 主程序、Workbench.Host、SDK 和离线安装包 Workbench.vsix。构建插件无需 npm。仅需要现场界面时可配置 `-DWORKBENCH_CSHARP=OFF`，此时不部署 C# 组件。
