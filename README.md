<div align="center">

<img src="remote/workbench.svg" width="76" height="76" alt="CommunicationWorkbench Logo" />

<h1>通讯调试工具 · CommunicationWorkbench</h1>

<p>
  Windows 工业通讯与 MES 监控工作台，支持图形化配置和可选的 C# 扩展。
</p>

<p>
  <a href="https://github.com/AMXZzzz/CommunicationWorkbench/actions/workflows/ci.yml">
    <img src="https://github.com/AMXZzzz/CommunicationWorkbench/actions/workflows/ci.yml/badge.svg" alt="CI Status" />
  </a>
  <a href="https://github.com/AMXZzzz/CommunicationWorkbench/releases">
    <img src="https://img.shields.io/github/v/release/AMXZzzz/CommunicationWorkbench?label=Release&color=2563eb" alt="Latest Release" />
  </a>
  <img src="https://img.shields.io/badge/Platform-Windows%20x64-0ea5e9" alt="Windows x64" />
  <img src="https://img.shields.io/badge/Stack-Qt%206.10%2B%20%C2%B7%20C%2B%2B17-10b981" alt="Qt 6 C++17" />
</p>

<p>
  <a href="https://github.com/AMXZzzz/CommunicationWorkbench/releases/latest"><strong>下载 Windows x64</strong></a> ·
  <a href="#现场快速上手">现场快速上手</a> ·
  <a href="#扩展开发">扩展开发</a> ·
  <a href="#支持协议与寻址">支持协议</a> ·
  <a href="#本地构建">本地构建</a> ·
  <a href="docs/使用说明.md">使用手册</a>
</p>

<img src="docs/screenshots/mes-monitor.png" width="100%" alt="MES 监控界面，按产线查看工站、设备状态和报警" />
</div>

## 下载与更新

| Windows x64 | 适用场景 |
| --- | --- |
| [下载安装版 v1.0.40](https://github.com/AMXZzzz/CommunicationWorkbench/releases/download/v1.0.40/CommunicationWorkbench-Setup-1.0.40.exe) | 长期部署，可选开机启动和托盘运行 |
| [下载便携版 v1.0.40](https://github.com/AMXZzzz/CommunicationWorkbench/releases/download/v1.0.40/CommunicationWorkbench-Windows-x64-1.0.40.zip) | 临时调试，完整解压后运行 `CommunicationWorkbench.exe` |
| [下载 VS Code 插件 1.6.1](https://github.com/AMXZzzz/CommunicationWorkbench/releases/download/v1.0.40/Workbench.vsix) | 在 VS Code 的「扩展 → 从 VSIX 安装」中选择文件，重新加载窗口 |
| [查看所有版本](https://github.com/AMXZzzz/CommunicationWorkbench/releases) | 查看变更说明、历史安装包和在线更新清单 |

已有客户端可在 **系统设置 → 关于与更新 → 立即检查更新** 中升级。默认更新源为 `github:AMXZzzz/CommunicationWorkbench`。工厂内网可托管安装包和 `latest.json`，将清单中的 `url` 指向同一安装包的内网地址，保留对应的 SHA-256 和文件大小。

## 现场快速上手

启动后直接进入 MES 监控，默认用户拥有只读的员工权限。查看状态、配置设备和监控产线都无需安装 VS Code。首次配置时，点击左下角头像创建本机管理员，再按岗位分配账号。

1. **设备管理** → 选择协议，填写设备地址和连接参数。TCP 的端口与站号分别填写，串口按设备设置选择 COM 口、波特率和校验方式。
2. **变量配置** → 选择已有设备，录入地址、类型、读写权限和轮询周期。先核对读数、字节序与单位。离线时可预填写入值，重连后不会自动下发。
3. **产线配置** → 拖动工站卡片排定工艺顺序，从设备管理和变量配置中选择绑定。按需设置控制点、报警规则、整线参数、KPI 和离散设备。
4. **MES 监控** → 查看工站状态、离散设备和活动报警。冻结读数只暂停画面刷新。确认报警与设备复位是两项独立操作。按 `F1` 打开当前页面的操作说明。

| Qt 本机角色 | 权限逐级增加 |
| --- | --- |
| 员工 | 只读查看监控、变量、报警、日志和运行中心 |
| 操作员 | 连接设备、读写变量、控制产线、下发参数、确认报警、启停已授权扩展 |
| 工程师 | 修改配置和系统设置、使用自由协议终端、开发扩展并授权 |
| 管理员 | 创建账号、分配角色、重置密码和停用账号 |

**忘记密码时**，点击登录窗口的「忘记密码？」，使用该账号预先保存的一次性恢复码设置新密码。保存换发的新码后，用新密码登录。首次创建管理员会生成恢复码，已有账号请先登录，点击 **左下角头像 → 生成恢复码**。没有恢复码时，可请另一位管理员在「账号管理」中重置密码。

**交班时**，从头像菜单退出账号，并在运行中心核对后台任务。退出账号或关闭 VS Code 后，正式运行的扩展仍会继续执行。

**浏览器访问**与 Qt 共用现场工程，独立于桌面账号。在「系统设置 → 浏览器访问」中启用监听，点击「打开浏览器」即可通过本机地址免登录使用。局域网、反向代理和内网穿透均要求验证远程口令。请先在「访问口令」中设置并保存，再启用远程入口。详见[浏览器工作台](docs/使用说明.md#浏览器工作台)。

### 常用现场功能

| 场景 | 使用方法 |
| --- | --- |
| 工站按需控制 | 状态、启动、停止、复位均可不绑定。标题栏的一键启动、停止和复位每次只触发一次，各工站独立配置变量、写入值和脉冲。支持混合整字写入和 Modbus 寄存器按位写入。 |
| 整线一键下发 | 为各工站绑定可写变量。下发后可逐站查看回执，部分失败时保留输入值。实际读数在对应工站的卡片监控中查看。 |
| 串口总线与重连 | 同一 COM 口的多个从站轮流通讯，串口参数冲突时会提示。异常断线后会逐步延长重连间隔，人工断开后停止重试。 |
| 故障追踪 | 在通讯日志中按级别、分类和内容筛选。在运行中心查看扩展任务及其操作记录，在变量详情查看最近一次成功写入的来源。 |
| 画面与主题 | 在「界面外观」选择纯色或背景主题，也可以添加本地图片、调节透明度。夜班可锁定深色，按 `F11` 进入全屏。 |

同一 Windows 用户只能运行一个工作台，桌面、托盘和 `--serve` 共用运行锁。切换现场工程前请先完全退出工作台。

## 扩展开发

扩展开发使用原生 VS Code 编辑和调试 C#。Qt 负责设备通讯、工程启停、授权与日志。一个现场工程可以同时运行多个独立的扩展解决方案，每个解决方案可包含多个文件夹和 `.cs` 文件。

1. 开发机安装 Windows x64 .NET SDK 10 或 11、桌面版 VS Code 和微软 C# 扩展 `ms-dotnettools.csharp`。宿主固定编译为 `net10.0-windows`，运行机推荐安装 x64 .NET 10 Desktop Runtime。升级前请查看[扩展回调线程和版本管理说明](docs/CSharp-Extensions.md#现有扩展升级)。
2. 在 Qt 以工程师或管理员登录，点击 **头像 → 扩展开发** 或按 `Ctrl+Alt+D`。点击「安装 VS Code 插件」，再点「在 VS Code 中打开」。插件也可从安装目录的 `extensions/Workbench.vsix` 离线安装。
3. 在工作区的 C# 文件中输入 `Devices.` 查看当前设备和强类型变量。右键设备或变量选择「在 Qt 中定位」。Qt 会重新生成 `Workbench.g.cs` 及其注释，业务代码请写在自己的源文件中。
4. 保存后在 VS Code 右键工程目录并点 **生成**，或在 Visual Studio 中生成独立解决方案。生成成功后回到工作台点 **启动**，更新运行中的工程时点 **重启**。从 VS Code 发起操作时，回到 Qt 确认请求。只运行可信代码，扩展能读写实际设备。

| 操作 | 工程行为 |
| --- | --- |
| 生成、Ctrl+Shift+B | 使用 VS Code 的 C# Dev Kit 生成所选项目。生成不会中断正在运行的版本 |
| 启动 | 工作台校验并加载该工程最近一次成功生成的版本。源码已修改、生成失败或输出被清除时，会提示在 VS 重新生成 |
| 重启 | 先检查新版本的源码、依赖和入口。校验失败时原进程继续运行，保留原有授权和自动启动计划 |
| 停止 | 停止该工程并清除其自动启动计划，其他工程继续运行 |

正式工程启动成功后，工作台下次打开会自动恢复该版本。操作员只能在运行中心启动工程师已授权的版本。仅保存源文件不会改变现场运行版本，切换运行版本或更改设备、产线绑定后需要重新审核。

**v1.0.40 沿用 SDK 3.0，业务回调改在后台执行。** 在回调中更新 WPF 界面时，请先查看[升级说明](docs/CSharp-Extensions.md#现有扩展升级)。 每次启动调用一次 `OnInitialize()` 或 `OnInitializeAsync()`，初始化完成后工程继续运行、接收事件。正常停止时调用 `OnShutdown()` 或 `OnShutdownAsync()` 清理资源。使用 SDK 2.x 的工程请按[生命周期方法对照表](docs/CSharp-Extensions.md#工程生命周期)更新方法名，重新生成并按需授权。

Workbench 插件已更新至 1.6.1，内置事件分析器同步使用 SDK 3.0。在 [VS Code 资源管理器](docs/CSharp-Extensions.md#源码编译与运行)里右键 `Collector` 等工程目录即可操作选中的工程，`.csproj` 仍默认隐藏。

- 安装并启用微软 C# Dev Kit 后，点「生成」可在本地编译，点「C# 包管理」可管理 NuGet 依赖。
- 工作台不再编译源码。**首次升级**先打开一次「扩展开发」同步工程，再回到 VS 生成。右键「通讯调试工具」可启动、重启、停止、调试、查看输出、打开项目文件和导出。

在「扩展开发 → 事件监控」[查看运行时事件和数据](docs/CSharp-Extensions.md#运行时事件监控与数据查看)，也可从[事件关系树或代码](docs/CSharp-Extensions.md#查看事件的发布方和订阅方)直接打开对应事件。

扩展支持[批量读写与多点订阅](docs/CSharp-Extensions.md#批量读写与多点订阅)、[产线、工站与报警](docs/CSharp-Extensions.md#产线工站与报警)、[工作台按钮、菜单与通知](docs/CSharp-Extensions.md#工作台按钮菜单与通知)和[工程间服务调用](docs/CSharp-Extensions.md#工程间服务调用)。

不同设备可同时收发自由协议报文。同一设备或共享串口仍由一个会话独占。扩展可以重写设备、采样、数值变化、报文和错误回调，也可以用请求号关联读写回执。参见[通信示例和错误分类](docs/CSharp-Extensions.md#通信回调与回执)。

### 用 Hook 控制整线调宽

新建调宽示例时，工作台会生成三个源文件。[WidthControl.cs](examples/WidthControl/WidthControl.cs) 绑定工站和整线操作，[Axis.cs](examples/WidthControl/Axis.cs) 处理单站就绪、启动和到位复位，[LoopbackPlc.cs](examples/WidthControl/LoopbackPlc.cs) 模拟 PLC。升级时保留已有工程源码。

[操作 Hook](docs/CSharp-Extensions.md#操作-hook) 支持执行前检查、替代执行、执行后回执和自定义业务操作。打开[三工站调宽示例](examples/WidthControl/README.md)，在 VS 生成 `WidthControl` 后启动扩展。在 MES 监控下发 `138.5` mm，三台本地模拟 PLC 会依次到位并复位。上板机和下板机读取 Bool 就绪信号，接驳台要求就绪码等于 2。开始调宽可独立选择 Bool 线圈或数值寄存器，统一置 1 启动、到位清 0。目标宽度和当前宽度可以混用整数和小数变量。切换多个工站为未就绪，可以验证整线拒绝下发并列出全部未就绪工站。

### 用两个工程验证扫码事件

打开[扫码写入 PLC 示例](examples/BarcodeToPlc/README.md)，在 VS 分别生成两个工程，先启动「扫码追溯」，再启动「数据采集」。点击「扩展操作 → 模拟扫码」即可看到完整流程。

1. [Collector](examples/BarcodeToPlc/Collector.cs) 接收扫码枪的每一帧，用 `扫码完成.Publish(barcode)` 发布。相同条码连续扫两次会发布两次。
2. [Traceability](examples/BarcodeToPlc/Traceability.cs) 用 `扫码完成.Subscribe(OnBarcode)` 订阅，按顺序写入测试 PLC 的 400101–400116，读回一致后记录成功。

两个入口类各自声明 `private static readonly Topic<string> 扫码完成 = new("扫码完成");`，按事件名和数据类型配对。每个工程可独立编译、导出和重启。插件能跨工程跳转，并在同名事件类型不一致时提示。

**从 v1.0.22 升级**时，工作台会解除自动添加的共享引用，保留原文件。已有工程请将用到的事件移入各自入口类，并将 `Topics.扫码完成` 改为 `扫码完成`。详见[跨工程事件](docs/CSharp-Extensions.md#跨工程事件)。

在 VS Code 打开「通讯调试工具 → 事件 → 扫码完成」，点击发布方可定位 `Collector.OnScan`，点击订阅方可查看 `Traceability.OnBarcode`。代码上方的「1 个发布方 | 1 个订阅方」也可以点击。查看关系时无需启动扩展或连接设备。

事件只发给当时已订阅的工程，不补发历史。独立示例自带本机模拟设备，单工程「扫码写入 PLC」和双工程示例任选一种运行。

[查看 C# 开发指南](docs/CSharp-Extensions.md) · [变量读取与订阅示例](docs/CSharp-Extensions.md#读取和订阅) · [查看 SDK 源码](extensions/Workbench.SDK)

## 界面预览

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/screenshots/line-topology.png" width="100%" alt="产线工艺拓扑配置" /><br />
      <sub><strong>产线配置与工艺拓扑</strong> — 拖拽排序、语义色点位绑定与报警规则分离</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/screenshots/devices-overview.png" width="100%" alt="多协议设备管理" /><br />
      <sub><strong>多协议设备管理</strong> — 协议色带区分、语义状态筛选与一键批量连接</sub>
    </td>
  </tr>
  <tr>
    <td colspan="2" align="center">
      <img src="docs/screenshots/variables-theme.png" width="100%" alt="变量配置与二次元主题" /><br />
      <sub><strong>变量配置与主题外观</strong> — 左侧设备树 + 中间 30 Hz 增量点表 + 右侧实时读写详情卡</sub>
    </td>
  </tr>
</table>

---

## 支持协议与寻址

| 协议 ID | 传输介质 | 端点示例 | 点表地址示例 | 特性说明 |
| :--- | :--- | :--- | :--- | :--- |
| `modbus-tcp` | TCP / IP | `192.168.0.10:502` | `40001`、`holding:0`、`00001` | 事务号校验、ABCD/CDAB 等字节序切换 |
| `modbus-rtu` / `modbus-ascii` | RS-485 串口或 TCP | `COM4 · 19200 8N1` | `40001`、`30001`、`00001` | 同串口多从站总线共享、冲突拦截 |
| `panasonic-mewtocol` | TCP / 串口 | `192.168.0.90:9094` | `DT100`、`R100`、`WR0` | 兼容旧工程 `StringFp` 文本格式 |
| `siemens-s7-1200` / `siemens-s7-200smart` | TCP / IP | `192.168.0.12:102` | `DB1.DBX0.0`、`DB1.DBW2`、`VW2` | 原生 ISO-on-TCP / S7 协议栈 |
| `raw-tcp` / `raw-serial` | TCP / 串口 | `127.0.0.1:9100` | 自由协议收发 | HEX / ASCII 调试、扫码枪与称重仪表 |
| 外部协议插件 | 自定义 | 放入 `plugins/` | 由插件定义 | C++ 插件接口见 [protocolplugin.h](src/protocols/protocolplugin.h) |

---

## 性能实测

下表记录通讯调度迁入独立线程前的历史基准。两款程序在同一台 Windows 11 工作站测试，256 个点持续变化，轮询周期 200 ms。详见 [测试条件与原始数据](docs/WebMaster与Qt性能实测.md)。

| 指标（4 台 × 64 点 · 全点持续变化） | Qt 桌面工作台 | .NET WebMaster | 表现对比 |
| :--- | :---: | :---: | :--- |
| **实际采集吞吐** | **1,093.7 点/秒** | 658.8 点/秒 | 吞吐提高 **66%** |
| **端到端刷新延迟（P50 / P95）** | **122 / 221 ms** | 182 / 387 ms | 延迟降低 **33% / 43%** |
| **同地址两次应答间隔（P50 / P95）** | **230 / 283 ms** | 399 / 419 ms | 更贴近 200 ms 目标节拍 |
| **应用 CPU 占用（逻辑核）** | **0.74 核** | 2.42 核 | 降低 **69%** |
| **应用私有内存** | **81 MiB** | 135 MiB | 降低 **40%** |

> **4,000 点测试**分两组执行。`workbench_models` 检查批量更新与刷新耗时低于 150 ms、数据时间更新低于 100 ms。`workbench_runtime` 检查调度顺序和过期应答丢弃。实机采集吞吐还取决于传输介质、站数和设备应答时间。

---

## 系统架构

```mermaid
flowchart LR
    UI["Qt Quick 桌面"] --> S["WorkbenchSession<br/>工程配置 · 变量 · MES"]
    Code["VS Code + Workbench 插件"] <-->|本机请求| Studio["Qt 扩展工程管理"]
    Studio <-->|每个工程一个进程| Host["Workbench.Host + C# SDK"]
    Studio <--> S
    HTTP["浏览器"] --> R["RemoteAccess / RemoteBridge"]
    R --> S
    S <--> M["workbench_models<br/>变量表与日志"]
    S --> ST["workbench_storage<br/>工程存储与单实例"]
    UI --> D["workbench_desktop<br/>壁纸与更新"]
    S <--> F["FieldService"]
    subgraph IO["FieldIO 通讯线程"]
        Q["FieldScheduler<br/>轮询和脉冲时序"] <--> RT["WorkbenchRuntime<br/>连接 · 收发 · 重连"]
        RT --> P["ProtocolCatalog<br/>内置协议和动态插件"]
    end
    F <--> Q
    F <--> RT
```

- [工程会话](qml/Workbench/Shell/WorkbenchSession.qml) 为桌面和浏览器共用。工程文件保存成功后才替换生效配置。批量连接一次保存所选设备，实际连接结果按设备返回。
- [应用调度](src/application) 与 [通讯内核](src/runtime) 各自编译，不依赖 Qt Quick。每条路由按到期时间选择下一次轮询，切换点表后丢弃旧计划的应答。界面繁忙时，已确认置位的脉冲仍由通讯线程按原点位发出复位请求。
- [协议目录](src/protocols/protocolcatalog.cpp) 提供传输方式、端口、字节序、串口数据位及 S7 槽位默认值，桌面、浏览器和工程转换共用。
- `--serve` 使用 `QCoreApplication` 和非可视 QML 会话。浏览器通过 `X-Workbench-Cursor` 请求有变化的分区，未变化时返回 HTTP 304。更换会话或宿主重启后重新取得完整状态。

---

## 本地构建

Windows x64 构建需要 MSVC、CMake 3.22+ 和 Qt 6.10+，包含 Quick、QuickControls2、Network、SerialPort、WebSockets、HttpServer、Widgets 和 Concurrent。默认会构建 C# 扩展宿主和 VS Code 插件，请安装 .NET SDK 10 或 11。插件的事件分析器首次构建时从 NuGet 还原 Roslyn，安装 Node.js 18 或更高版本后 CTest 会包含插件集成测试。制作安装包另需 Inno Setup 6。

仓库预设使用 Visual Studio 2026 和 `D:/Qt/6.11.1/msvc2022_64`。不同环境可使用下列命令，并将 Qt 路径替换为本机安装目录。

```powershell
# 1. 配置与编译（含 C++、QML 和 HTTP 集成测试）
cmake -S . -B build -A x64 -DQt6_ROOT="D:/Qt/6.11.1/msvc2022_64" -DWORKBENCH_BUILD_TESTS=ON
cmake --build build --config Release --target deploy workbench_model_tests workbench_runtime_tests workbench_project_tests workbench_qml_tests workbench_remote_tests -- /m

# 2. 运行回归，HTTP 用例会自动启动临时工程及 256 点 Modbus TCP 回环从站
ctest --test-dir build -C Release --output-on-failure

# 3. 打包 Windows 安装程序与在线更新清单 latest.json
powershell -ExecutionPolicy Bypass -File .\installer\build-installer.ps1
```

构建结果位于 `out/Release`，安装包和更新清单位于 `out`。仅需 Qt 现场功能时，可在首次配置时添加 `-DWORKBENCH_CSHARP=OFF`。

<details>
<summary><strong>⌨️ 常用快捷键与命令行参数（点击展开）</strong></summary>

#### 快捷键
| 快捷键 | 功能 |
| :--- | :--- |
| `F1` | 打开内置使用手册（自动定位当前页面章节） |
| `Ctrl + 1..7` | 快速切换工作台 7 个主页面 |
| `Ctrl + S` | 产线配置页保存草稿 / 其他页面立即持久化工程 |
| `Ctrl + F` | 聚焦当前页面搜索框（设备 / 变量 / 日志） |
| `Ctrl + Alt + D` | 打开扩展工程管理窗口（工程师或管理员） |
| `F11` | 切换 / 退出全屏监控模式 |
| `Alt + ← / →` | 页面历史后退 / 前进 |

#### 命令行参数
```powershell
CommunicationWorkbench.exe --project "D:\车间\一号线.json"   # 打开指定现场工程，同一 Windows 用户只启动一个工作台
CommunicationWorkbench.exe --tray                            # 启动后直接最小化至系统托盘
CommunicationWorkbench.exe --serve                           # 无窗口后台宿主模式（仅运行浏览器工作台）
CommunicationWorkbench.exe --page mes --theme starry-town    # 启动直达指定页面与主题
```

</details>

---

## 文档

- [现场操作与账号权限](docs/使用说明.md)
- [C# 扩展开发与调试](docs/CSharp-Extensions.md)
- [Qt 串口仿真对比](docs/Qt串口仿真对比.md)
- [WebMaster 与 Qt 性能实测及原始数据](docs/WebMaster与Qt性能实测.md)
- [v1.0.40 更新说明](docs/releases/1.0.40.txt)
- [v1.0.39 更新说明](docs/releases/1.0.39.txt)
- [v1.0.38 更新说明](docs/releases/1.0.38.txt)
- [v1.0.37 更新说明](docs/releases/1.0.37.txt)
- [v1.0.36 更新说明](docs/releases/1.0.36.txt)
- [v1.0.35 更新说明](docs/releases/1.0.35.txt)
- [v1.0.34 更新说明](docs/releases/1.0.34.txt)
- [v1.0.33 更新说明](docs/releases/1.0.33.txt)
- [v1.0.32 更新说明](docs/releases/1.0.32.txt)
- [v1.0.31 更新说明](docs/releases/1.0.31.txt)
- [v1.0.30 更新说明](docs/releases/1.0.30.txt)
- [v1.0.29 更新说明](docs/releases/1.0.29.txt)
- [v1.0.28 更新说明](docs/releases/1.0.28.txt)
- [v1.0.27 更新说明](docs/releases/1.0.27.txt)
- [v1.0.26 更新说明](docs/releases/1.0.26.txt)
- [v1.0.25 更新说明](docs/releases/1.0.25.txt)
- [v1.0.21 更新说明](docs/releases/1.0.21.txt)
- [v1.0.20 更新说明](docs/releases/1.0.20.txt)
- [v1.0.19 更新说明](docs/releases/1.0.19.txt)
- [v1.0.18 更新说明](docs/releases/1.0.18.txt)
- [v1.0.17 更新说明](docs/releases/1.0.17.txt)
- [v1.0.16 更新说明](docs/releases/1.0.16.txt)
- [v1.0.15 更新说明](docs/releases/1.0.15.txt)
- [v1.0.13 更新说明](docs/releases/1.0.13.txt)
- [v1.0.12 更新说明](docs/releases/1.0.12.txt)
- [v1.0.11 更新说明](docs/releases/1.0.11.txt)
- [v1.0.10 更新说明](docs/releases/1.0.10.txt)
- [v1.0.9 更新说明](docs/releases/1.0.9.txt)
