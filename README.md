<h1 align="center">
  <a name="workbench"></a>
  <img src="docs/screenshots/workbench-banner.svg" width="100%" alt="通讯调试工具 · CommunicationWorkbench" />
</h1>

<p align="center">
  <a href="https://github.com/AMXZzzz/CommunicationWorkbench/actions/workflows/ci.yml"><img src="https://github.com/AMXZzzz/CommunicationWorkbench/actions/workflows/ci.yml/badge.svg" alt="Windows 构建与测试" /></a>
  <a href="https://github.com/AMXZzzz/CommunicationWorkbench/releases/latest"><img src="docs/screenshots/badge-version.svg" alt="最新正式版" /></a>
  <a href="#构建与部署"><img src="docs/screenshots/badge-stack.svg" alt="Qt 6.10+ · C# SDK 3.0" /></a>
</p>

<p align="center">Windows x64 · PLC 通讯调试与产线监控</p>

<p align="center">
  <a href="https://github.com/AMXZzzz/CommunicationWorkbench/releases/download/v1.0.55/CommunicationWorkbench-Setup-1.0.55.exe" title="Windows x64 安装版 EXE"><img src="docs/screenshots/download-setup.svg" alt="下载 Windows x64 安装版 EXE" /></a>
  <a href="https://github.com/AMXZzzz/CommunicationWorkbench/releases/download/v1.0.55/CommunicationWorkbench-Windows-x64-1.0.55.zip" title="Windows x64 便携版 ZIP"><img src="docs/screenshots/download-portable.svg" alt="下载 Windows x64 便携版 ZIP" /></a>
  <a href="https://github.com/AMXZzzz/CommunicationWorkbench/releases/latest/download/Workbench.vsix" title="Workbench 插件 VSIX"><img src="docs/screenshots/download-vsix.svg" alt="下载 Workbench 插件 VSIX" /></a>
</p>

<p align="center">
  <a href="docs/使用说明.md">使用手册</a> ·
  <a href="docs/使用说明.md#浏览器工作台">手机访问</a> ·
  <a href="#扩展开发">离线示例</a> ·
  <a href="#构建与部署">源码构建</a>
</p>

**CommunicationWorkbench** 帮助自动化工程师通过网口或串口读写 PLC 变量、调试扫码枪、排查通讯故障。支持 [Modbus、松下 MEWTOCOL、西门子 S7、自由协议](docs/使用说明.md#支持协议与寻址) 和 [三菱 MC、欧姆龙 FINS、OPC UA](docs/协议接入.md)。

- **点表复用**　工站、报警和 C# 扩展共用变量，电脑和手机看同一条产线。
- **现场排障**　点击工站读数，直接查看对应设备、寄存器地址和更新时间。
- **整线下发**　各站地址可以不同。参数只填一次，写入结果逐站查看。

[![MES 监控示例。上板机、接驳台和下板机分别显示当前宽度和目标宽度，底部是三站写入回执](docs/screenshots/mes-monitor.png)](docs/screenshots/mes-monitor.png)

<p align="center"><sub>调宽模拟 ·「已确认 3/3」表示三站都已接收 160.0 mm 的目标值，三台设备仍在调宽。</sub></p>

## 现场快速上手

1. 首次启动时点左下角头像，创建管理员并保存恢复码。
2. 在「设备管理」连接 PLC，再到「变量配置」添加点位并核对读数。
3. 在「产线配置」绑定工站和变量，到「MES 监控」查看产线。

[协议寻址](docs/使用说明.md#支持协议与寻址) · [整线控制](docs/使用说明.md#整线启停与复位) · [账号权限](docs/使用说明.md#qt-本机账号) · [排障](docs/使用说明.md#快速查找和排障)

<details>
<summary>桌面预览与调宽回执</summary>

<table>
  <tr>
    <td width="50%"><a href="docs/screenshots/devices-overview.png"><img src="docs/screenshots/devices-overview.png" width="100%" alt="设备管理，按连接状态筛选设备" /></a><br/>设备管理</td>
    <td width="50%"><a href="docs/screenshots/variables-theme.png"><img src="docs/screenshots/variables-theme.png" width="100%" alt="变量配置，设备列表、点表和变量详情" /></a><br/>变量配置</td>
  </tr>
  <tr>
    <td><a href="docs/screenshots/line-topology.png"><img src="docs/screenshots/line-topology.png" width="100%" alt="产线配置，按工艺顺序排列三台设备并绑定变量" /></a><br/>产线配置</td>
    <td><a href="docs/screenshots/desktop-mes.png"><img src="docs/screenshots/desktop-mes.png" width="100%" alt="桌面浅色模式，工站与离散设备共用离线标签" /></a><br/>MES 监控</td>
  </tr>
</table>

每个工站最多显示 4 个监控项。下发后点底部回执的「明细」，可以逐站核对应答。

</details>

<details>
<summary>手机预览与局域网连接</summary>

在「系统设置 → 浏览器访问」启用监听。本机点「打开浏览器」即可免登录。

手机和电脑接入同一路由器后，保存远程口令，在「远程候选地址」选择对应网卡，点「填入监听 IP」并保存。显示「已监听」后，用手机打开卡片上的网址，输入口令。

<table>
  <tr>
    <td width="33%" align="center"><a href="docs/screenshots/mobile-mes.png"><img src="docs/screenshots/mobile-mes.png" width="100%" alt="手机 MES 监控，左右切换工站" /></a><br/>切换工站</td>
    <td width="34%" align="center"><a href="docs/screenshots/mobile-variables.png"><img src="docs/screenshots/mobile-variables.png" width="100%" alt="手机变量卡片，核对地址、读数与刷新时间" /></a><br/>核对变量</td>
    <td width="33%" align="center"><a href="docs/screenshots/mobile-log.png"><img src="docs/screenshots/mobile-log.png" width="100%" alt="手机通讯日志，按级别筛选收发记录" /></a><br/>查通讯日志</td>
  </tr>
</table>

网页与桌面共用工程。使用反向代理或内网穿透时，切勿转发本机免登录地址。详见[浏览器工作台](docs/使用说明.md#浏览器工作台)。

</details>

<details>
<summary>快捷键与命令行</summary>

| 快捷键 | 操作 |
| --- | --- |
| `F1` / `F11` | 打开当前页面的手册 / 切换全屏 |
| `Ctrl+1` 至 `Ctrl+7` | 切换主页面 |
| `Ctrl+S` | 保存产线草稿，其他页面保存当前工程 |
| `Ctrl+F` | 搜索设备、变量或日志 |
| `Ctrl+Alt+D` | 打开扩展开发窗口 |
| `Alt+←` / `Alt+→` | 在访问过的页面间后退 / 前进 |

```powershell
CommunicationWorkbench.exe --project "D:\车间\一号线.json"
CommunicationWorkbench.exe --tray
CommunicationWorkbench.exe --serve
CommunicationWorkbench.exe --page mes --theme starry-town
```

</details>

## 扩展开发

以下示例均自带模拟设备。用 VS Code 或 Visual Studio 生成 C# 工程，回到工作台启动。

- [三工站调宽](examples/WidthControl/README.md)　任一站未就绪时拦截下发。全线就绪后统一调宽，各站到位后独立复位。
- [视界相机扫码（模拟）](examples/CameraScan/README.md)　PLC 发请求，C# 经自由协议 TCP 触发相机，写入条码并等 PLC 确认。可测试重码、未读码和超时。
- [扫码写入 PLC](examples/BarcodeToPlc/README.md)　连续发送两次相同的条码，检查两次写入和回读。

[开发指南](docs/CSharp-Extensions.md) · [变量订阅](docs/CSharp-Extensions.md#读取和订阅) · [Hook](docs/CSharp-Extensions.md#操作-hook) · [SDK 源码](extensions/Workbench.SDK)

<details>
<summary>C# 示例 · 订阅变量并主动读取一次</summary>

假设「一号线」有一个无小数位的 Int16 变量「速度」。请用代码提示选择实际名称。旧工程请先阅读[升级说明](docs/CSharp-Extensions.md#现有扩展升级)。

```csharp
using System.Threading.Tasks;
using Workbench.SDK;

public sealed class SpeedMonitor : Extension
{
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

    private void OnSpeed(short value) => Log.Info($"速度变为 {value}");
}
```

`OnInitializeAsync()` 每次启动只执行一次，返回后扩展继续接收事件。每次 `ReadAsync()` 相当于手动读取一次。订阅和主动读取均不会自动打开轮询。退出时可在 `OnShutdown()` 或 `OnShutdownAsync()` 中释放资源。

</details>

## 构建与部署

<details>
<summary>编译、测试与制作安装包</summary>

在 Windows x64 上准备 MSVC（C/C++）、CMake 3.22+、Python 3、Qt 6.10+ 和 .NET SDK 10 或 11。Qt 组件包括 Quick、QuickControls2、Network、SerialPort、WebSockets、HttpServer、Widgets 和 Concurrent。首次构建会还原 Roslyn 依赖并下载校验 open62541 v1.4.23 的源码，插件测试需要 Node.js 18+。离线构建可通过 `-DFETCHCONTENT_SOURCE_DIR_OPEN62541=本地源码绝对路径` 指定已解压的同版本源码。

仓库预设使用 Visual Studio 2026。将下面的 Qt 路径换成本机安装目录。仅构建 Qt 现场功能时，配置命令可加 `-DWORKBENCH_CSHARP=OFF`。

```powershell
cmake -S . -B build -A x64 -DQt6_ROOT="D:/Qt/6.11.1/msvc2022_64" -DWORKBENCH_BUILD_TESTS=ON
cmake --build build --config Release --target deploy workbench_model_tests workbench_runtime_tests workbench_project_tests workbench_qml_tests workbench_remote_tests workbench_studio_tests -- /m
ctest --test-dir build -C Release --output-on-failure
```

部署目录为 `out/Release`。完整构建并安装 Inno Setup 6 后，运行下列命令，在 `out` 下生成 Windows 安装包与 `latest.json`。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\installer\build-installer.ps1
```

</details>

<details>
<summary>安装、在线更新与内网部署</summary>

- 安装版可在「系统设置 → 关于与更新」检查更新。手动升级前，请在允许中断通讯时保存工程并从托盘退出。
- 便携版完整解压后运行 `CommunicationWorkbench.exe`。VS Code 插件可从工作台安装，也可选择「扩展 → 从 VSIX 安装」。
- 默认更新源是 `github:AMXZzzz/CommunicationWorkbench`。内网可同时托管安装包和 `latest.json`，将清单的 `url` 指向相同安装包的内网地址，保留对应的 SHA-256 和文件大小。

[最新版](https://github.com/AMXZzzz/CommunicationWorkbench/releases/latest) · [所有发布包](https://github.com/AMXZzzz/CommunicationWorkbench/releases) · [历次更新说明](docs/releases)

</details>

<details>
<summary>系统架构、协议插件与性能实测</summary>

```mermaid
flowchart TD
    QT["Qt Quick 桌面"] --> S["工程会话 · 变量与 MES"]
    WEB["浏览器"] --> R["网页服务"] --> S
    VS["VS Code"] --> E["扩展管理与 Hook 调度"]
    E <--> H["C# 独立宿主"]
    E <--> S
    S --> Store["工程存储"]
    S <--> F["FieldService"]
    subgraph IO["FieldIO 通讯线程"]
        Q["轮询与脉冲调度"] <--> RT["连接、收发与重连"]
        RT --> P["内置协议与插件"]
    end
    F <--> Q
    F <--> RT
```

- [工程会话](qml/Workbench/Shell/WorkbenchSession.qml) 为桌面和网页提供同一份工程状态。`--serve` 使用非可视 QML 会话。MES 监控和变量页通过 SSE 接收读数变化。推送不可用时，浏览器自动切回增量轮询。
- [应用调度](src/application) 与[通讯内核](src/runtime) 独立于界面。切换点表后丢弃旧计划的应答。已确认置位的脉冲由通讯线程按时发出复位请求。
- [Hook 调度](src/studio/hookcoordinator.cpp) 管理操作范围、超时和取消。[扩展进程](src/studio/extensionpipe.cpp) 分段接收消息，按订阅传递读数。

外部协议可按 [C++ 插件接口](src/protocols/protocolplugin.h) 开发，将 DLL 放入 `plugins/`。参见[内置协议目录](src/protocols/protocolcatalog.cpp)。

[256 点历史基准](docs/WebMaster与Qt性能实测.md)记录了通讯调度移入独立线程前的结果。另见 [Qt 串口仿真对比](docs/Qt串口仿真对比.md)。

</details>

[返回顶部](#workbench)
