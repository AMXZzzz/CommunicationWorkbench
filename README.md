<h1 align="center">
  <a name="workbench"></a>
  <img src="docs/screenshots/workbench-banner.svg" width="100%" alt="通讯调试工具 · CommunicationWorkbench" />
</h1>

<p align="center">
  Windows x64 工业通讯工作台，支持桌面与浏览器同步监控产线。
</p>

<p align="center">
  <a href="https://github.com/AMXZzzz/CommunicationWorkbench/releases/download/v1.0.41/CommunicationWorkbench-Setup-1.0.41.exe" title="Windows x64 安装版 EXE"><img src="docs/screenshots/download-setup.svg" alt="下载 Windows x64 安装版 EXE" /></a>
  <a href="https://github.com/AMXZzzz/CommunicationWorkbench/releases/download/v1.0.41/CommunicationWorkbench-Windows-x64-1.0.41.zip" title="Windows x64 便携版 ZIP"><img src="docs/screenshots/download-portable.svg" alt="下载 Windows x64 便携版 ZIP" /></a>
  <a href="https://github.com/AMXZzzz/CommunicationWorkbench/releases/download/v1.0.41/Workbench.vsix" title="Workbench 1.6.1 插件 VSIX"><img src="docs/screenshots/download-vsix.svg" alt="下载 Workbench 1.6.1 插件 VSIX" /></a>
</p>

<p align="center">
  <a href="docs/releases/1.0.41.txt">v1.0.41</a> ·
  <a href="#现场快速上手">上手</a> ·
  <a href="#浏览器与手机">手机</a> ·
  <a href="#扩展开发">扩展</a> ·
  <a href="#本地构建">构建</a> ·
  <a href="docs/使用说明.md">手册</a>
</p>

[![MES 监控示例。上板机、接驳台和下板机分别显示当前宽度和目标宽度，底部是三站写入回执](docs/screenshots/mes-monitor.png)](docs/screenshots/mes-monitor.png)

<p align="center"><sub>浏览器工作台 · 三工站调宽演示 · 模拟数据</sub></p>

## 现场快速上手

长期部署选**安装版**。临时调试可下载**便携版**，完整解压后运行 `CommunicationWorkbench.exe`。日常监控和配置无需安装开发工具。

首次启动以只读身份进入 MES 监控，点左下角头像创建管理员，保存好一次性恢复码。

1. **设备管理**　选择[协议](#支持协议与寻址)，填写 IP 和端口或串口参数。核对站号、字节序后连接。
2. **变量配置**　选择设备，填写变量地址、读写权限和轮询周期。先核对一个已知读数和单位，再批量导入点表。
3. **产线配置**　拖动工站排定顺序。按需绑定状态、启动、停止和复位，每个工站可选最多 4 项卡片监控。
4. **MES 监控**　点击工站读数可定位到对应变量。整线下发后，点击底部回执的「明细」逐站核对应答。

> **调宽时怎样判断是否到位？** 回执中的「写入已确认」表示目标值已获写入应答。请在各工站卡片核对当前宽度、目标宽度和调宽状态。冻结画面期间，采集和报警仍在继续。

### 桌面工作台

<table>
  <tr>
    <td width="50%"><a href="docs/screenshots/devices-overview.png"><img src="docs/screenshots/devices-overview.png" width="100%" alt="设备管理，按连接状态筛选设备" /></a><br/><strong>设备管理</strong> · 核对连接端点和站号</td>
    <td width="50%"><a href="docs/screenshots/variables-theme.png"><img src="docs/screenshots/variables-theme.png" width="100%" alt="变量配置，设备列表、点表和变量详情" /></a><br/><strong>变量配置</strong> · 查看点表、读数与备注</td>
  </tr>
  <tr>
    <td><a href="docs/screenshots/line-topology.png"><img src="docs/screenshots/line-topology.png" width="100%" alt="产线配置，按工艺顺序排列三台设备并绑定变量" /></a><br/><strong>产线配置</strong> · 编排工站和整线参数</td>
    <td><a href="docs/screenshots/desktop-mes.png"><img src="docs/screenshots/desktop-mes.png" width="100%" alt="桌面浅色模式，工站与离散设备共用离线标签" /></a><br/><strong>MES 监控</strong> · 同屏查看工站和离散设备</td>
  </tr>
</table>

<details>
<summary><strong>账号权限、恢复密码与交班</strong></summary>

| 桌面角色 | 权限逐级增加 |
| --- | --- |
| 员工 | 只读查看设备、变量、产线、报警、日志和运行中心 |
| 操作员 | 连接设备、读写变量、控制产线、下发参数、确认报警、启停已授权扩展 |
| 工程师 | 修改配置和系统设置、使用自由协议终端、开发扩展并授权 |
| 管理员 | 管理账号、分配角色、重置密码和停用账号 |

已有账号可从头像菜单生成恢复码。忘记密码时，点登录窗口的「忘记密码？」，输入该账号的恢复码，设置新密码并保存新码。没有恢复码时请另一位管理员重置。详见[本机账号](docs/使用说明.md#qt-本机账号)。

交班前请退出账号并在运行中心核对后台任务。退出账号或关闭 VS Code 后，正式运行的扩展仍会继续执行。同一 Windows 用户下，桌面、托盘和 `--serve` 共用运行锁。更换工程前请完全退出工作台。

</details>

<details>
<summary><strong>整线控制、轮询与故障排查</strong></summary>

- **整线启停**　每次点击只触发一次，未绑定该动作的工站会跳过。各站独立配置整字或按位写入、保持或脉冲。单站控制有独立的状态核对机制。参见[整线启停与复位](docs/使用说明.md#整线启停与复位)。
- **变量采集**　轮询周期是设定值，实际更新时间看「读数更新」。打开详情只展示已有读数。手动读取和 C# 主动读取会刷新变量。离线预填的值在重连后不会自动下发。
- **串口与重连**　同一串口的多个从站轮流通讯，参数冲突时会提示。异常掉线后重连间隔逐步延长，手动断开后停止重试。
- **报警与日志**　确认报警和设备复位是两项独立操作。通讯日志可按级别、分类和内容筛选。变量详情可查最近一次成功写入的来源。参见[快速查找和排障](docs/使用说明.md#快速查找和排障)。

</details>

## 浏览器与手机

在 **系统设置 → 浏览器访问** 启用监听。电脑上点「打开浏览器」使用本机免登录地址。网页与桌面共用工程，修改配置会在同一工程生效。

手机和电脑接入同一路由器后，先保存**远程口令**。在「远程候选地址」选择连接路由器的网卡，点「填入监听 IP」并保存。显示「已监听」后，在手机浏览器打开卡片上的完整网址，输入口令。

<table>
  <tr>
    <td width="33%" align="center"><a href="docs/screenshots/mobile-mes.png"><img src="docs/screenshots/mobile-mes.png" width="100%" alt="手机 MES 监控，左右切换工站" /></a><br/><strong>切换工站</strong></td>
    <td width="34%" align="center"><a href="docs/screenshots/mobile-variables.png"><img src="docs/screenshots/mobile-variables.png" width="100%" alt="手机变量卡片，核对地址、读数与刷新时间" /></a><br/><strong>核对变量</strong></td>
    <td width="33%" align="center"><a href="docs/screenshots/mobile-log.png"><img src="docs/screenshots/mobile-log.png" width="100%" alt="手机通讯日志，按级别筛选收发记录" /></a><br/><strong>查通讯日志</strong></td>
  </tr>
</table>

局域网、反向代理和内网穿透都需要验证远程口令。代理应指向配置的监听端口，切勿转发本机免登录地址。详见[浏览器工作台](docs/使用说明.md#浏览器工作台)。

## 支持协议与寻址

| 协议 | 端点与变量示例 |
| --- | --- |
| Modbus TCP | `127.0.0.1:1502`<br/>`40001`、`holding:0`、`00001` |
| Modbus RTU / ASCII | `COM4 · 19200 8N1` 或 TCP<br/>`30001`、`400001.3` |
| 松下 MEWTOCOL | `127.0.0.1:9094` 或串口<br/>`DT100`、`R100`、`WR0` |
| 西门子 S7-1200 / S7-200 SMART | `127.0.0.1:102`<br/>`DB1.DBX0.0`、`DB1.DBW2`、`VW2` |
| 自由协议 TCP / 串口 | `127.0.0.1:9100` 或串口<br/>选择「自由协议」，按 HEX 或 ASCII 收发 |

共用命令字可用 Bool 类型和 `寄存器.位号` 指定位。按设备能力选择写入方式，使用读改写前请核对[并发写入限制](docs/使用说明.md#整线启停与复位)。外部协议可按 [C++ 插件接口](src/protocols/protocolplugin.h) 开发，将 DLL 放入 `plugins/`。可用协议 ID 见[内置协议目录](src/protocols/protocolcatalog.cpp)。

## 扩展开发

**C# SDK 3.0 · Workbench 插件 1.6.1**　使用 Visual Studio 或 VS Code 生成工程，工作台校验并运行已生成的版本。每个扩展独立运行，能访问现场设备。请先在离线工程测试可信代码。

1. 开发机安装 x64 .NET SDK 10 或 11。宿主面向 `net10.0-windows`，运行机推荐安装 x64 .NET 10 Desktop Runtime。
2. 以工程师或管理员登录，按 `Ctrl+Alt+D` 打开「扩展开发」。使用 VS Code 时，安装 Workbench 插件、微软 C# 扩展和 C# Dev Kit，点「在 VS Code 中打开」。
3. 输入 `Devices.` 查看强类型变量。在资源管理器右键工程目录选「生成」，成功后回到工作台点「启动」或「重启」。升级旧工程先阅读[现有扩展升级](docs/CSharp-Extensions.md#现有扩展升级)。

### 两个可在本机运行的示例

| 示例 | 运行后观察什么 | 从哪里读代码 |
| --- | --- | --- |
| [三工站调宽](examples/WidthControl/README.md) | 给三个模拟从站下发 `138.5 mm`，观察各站到位后分别复位。切换接驳台就绪状态，验证整线拦截。 | [整线 Hook](examples/WidthControl/WidthControl.cs) · [单站逻辑](examples/WidthControl/Axis.cs) · [模拟 PLC](examples/WidthControl/LoopbackPlc.cs) |
| [扫码写入 PLC](examples/BarcodeToPlc/README.md) | 先启动「扫码追溯」，再启动「数据采集」。点「模拟扫码」，再选「重发上次条码」，检查两次事件及写入回读。 | [事件发布](examples/BarcodeToPlc/Collector.cs) · [订阅与写入](examples/BarcodeToPlc/Traceability.cs) |

<details>
<summary><strong>示例代码 · 订阅一个变量，并主动读取一次</strong></summary>

假设设备「一号线」有一个无小数位的 Int16 变量「速度」。请用代码提示选择工程中的实际名称。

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

<details>
<summary><strong>工程生成、部署、授权与事件调试</strong></summary>

- **生成**　Qt 维护 `Workbench.g.cs` 和工作区索引，业务逻辑写在自己的源文件中。保存或生成不会中断已运行的版本。首次升级后先打开「扩展开发」同步工程，再回到 VS 生成。
- **启动与重启**　工作台检查源码、依赖和入口。源码已修改、生成失败或输出被清除时需重新生成。重启检查失败时原进程继续运行。
- **授权与恢复**　正式工程下次打开时自动恢复。操作员只能启动已授权的版本。换版本或改变设备、产线绑定后需要重新审核。停止工程会清除它的自动启动计划。
- **跨工程事件**　两个工程分别声明 `private static readonly Topic<string> 扫码完成 = new("扫码完成");`。按事件名和类型匹配，事件只发给当时的订阅方。可在[事件关系树](docs/CSharp-Extensions.md#查看事件的发布方和订阅方)定位双方，在[事件监控](docs/CSharp-Extensions.md#运行时事件监控与数据查看)查看运行记录。
- **操作 Hook**　用 `Before` 检查条件、`Replace` 接管执行、`After` 查看回执，也可以注册[自定义操作](docs/CSharp-Extensions.md#自定义操作)。在后台回调中更新 WPF 控件时请使用窗口的 Dispatcher。

</details>

[开发指南](docs/CSharp-Extensions.md) · [批量读写与订阅](docs/CSharp-Extensions.md#批量读写与多点订阅) · [操作 Hook](docs/CSharp-Extensions.md#操作-hook) · [跨工程服务](docs/CSharp-Extensions.md#工程间服务调用) · [SDK 源码](extensions/Workbench.SDK)

## 下载与更新

已安装用户可在 **系统设置 → 关于与更新 → 立即检查更新** 检查版本。请在允许中断通讯时升级。使用独立安装包时，先保存工程并从托盘退出。VS Code 插件可从工作台安装，也可用「扩展 → 从 VSIX 安装」选择 `Workbench.vsix`。

[最新版](https://github.com/AMXZzzz/CommunicationWorkbench/releases/latest) · [所有发布包](https://github.com/AMXZzzz/CommunicationWorkbench/releases) · [历次更新说明](docs/releases)

<details>
<summary><strong>工厂内网更新</strong></summary>

默认更新源是 `github:AMXZzzz/CommunicationWorkbench`。内网可同时托管安装包和 `latest.json`，将清单的 `url` 指向相同安装包的内网地址，保留对应的 SHA-256 和文件大小。

</details>

## 本地构建

[![Windows 构建与测试](https://github.com/AMXZzzz/CommunicationWorkbench/actions/workflows/ci.yml/badge.svg)](https://github.com/AMXZzzz/CommunicationWorkbench/actions/workflows/ci.yml)

Windows x64 需要 MSVC、CMake 3.22+ 和 Qt 6.10+。Qt 组件包括 Quick、QuickControls2、Network、SerialPort、WebSockets、HttpServer、Widgets 和 Concurrent。默认构建 C# 宿主和插件，需要 .NET SDK 10 或 11。首次构建还原 Roslyn 依赖，插件测试需要 Node.js 18+。

<details>
<summary><strong>编译、测试与制作安装包</strong></summary>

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
<summary><strong>快捷键与命令行</strong></summary>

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

## 系统架构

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

- [工程会话](qml/Workbench/Shell/WorkbenchSession.qml) 为桌面和网页提供同一份工程状态。`--serve` 使用非可视 QML 会话。浏览器按变化请求数据，未变化时返回 HTTP 304。
- [应用调度](src/application) 与[通讯内核](src/runtime) 独立于界面。切换点表后丢弃旧计划的应答。已确认置位的脉冲由通讯线程按时发出复位请求。
- [Hook 调度](src/studio/hookcoordinator.cpp) 管理操作范围、超时和取消。[扩展进程](src/studio/extensionpipe.cpp) 分段接收消息，按订阅传递读数。

## 性能实测

以下是通讯调度移入独立线程**之前**的历史基准。测试使用同一台 Windows 11 工作站，4 台设备各 64 点，全点持续变化，轮询设定为 200 ms。现场结果随设备应答和传输条件变化。

<details>
<summary><strong>展开历史基准与 4,000 点测试范围</strong></summary>

| 指标 | Qt 工作台 | .NET WebMaster |
| --- | ---: | ---: |
| 实际采集吞吐 | 1,093.7 点/秒 | 658.8 点/秒 |
| 端到端刷新延迟 P50 / P95 | 122 / 221 ms | 182 / 387 ms |
| 同地址应答间隔 P50 / P95 | 230 / 283 ms | 399 / 419 ms |
| 应用 CPU 占用 | 0.74 核 | 2.42 核 |
| 应用私有内存 | 81 MiB | 135 MiB |

4,000 点回归分开验证模型更新耗时、调度顺序和过期应答处理。上表仅列出 256 点测试数据。

</details>

[测试条件与原始数据](docs/WebMaster与Qt性能实测.md) · [Qt 串口仿真对比](docs/Qt串口仿真对比.md) · [返回首页顶部](#workbench)
