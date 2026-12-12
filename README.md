<div align="center">

<img src="remote/workbench.svg" width="76" height="76" alt="CommunicationWorkbench Logo" />

<h1>通讯调试工具 · CommunicationWorkbench</h1>

<p>
  基于 <strong>Qt 6 / QML / C++17</strong> 构建的工业上位机多协议通讯调试与产线 MES 监控工作台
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
  <img src="https://img.shields.io/badge/Themes-33%20%E5%A5%97%E4%B8%BB%E9%A2%98-8b5cf6" alt="33 Themes" />
</p>

<p>
  <a href="#-界面预览">界面预览</a> ·
  <a href="#-核心特性">核心特性</a> ·
  <a href="#-支持协议与寻址">支持协议</a> ·
  <a href="#-性能实测">性能实测</a> ·
  <a href="#-快速下载与在线更新">下载与更新</a> ·
  <a href="#-本地构建">本地构建</a>
</p>

<br />

<img src="docs/screenshots/mes-monitor.png" width="100%" alt="MES 产线监控主界面" />
<sub><strong>MES 产线监控</strong> — 工艺流态势一览、整线参数一键下发、防呆状态提示与离散设备监控</sub>

</div>

<br />

## ✨ 核心特性

<table>
  <tr>
    <td width="50%" valign="top">
      <strong>🔌 多协议工业内核与插件扩展</strong><br /><br />
      <ul>
        <li>内置 <strong>Modbus TCP / RTU / ASCII</strong>、<strong>松下 MEWTOCOL</strong>（兼容 <code>StringFp</code>）、<strong>西门子 S7-1200 / S7-200SMART</strong>、<strong>自由协议 TCP / 串口</strong></li>
        <li>支持 <code>plugins/</code> 目录加载外部 C++ 动态协议插件（SDK 头文件见 <code>src/protocols/protocolplugin.h</code>）</li>
        <li>RS-485 同一 COM 口多从站轮询共享与参数冲突拦截</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <strong>⚡ 高性能 C++ 增量模型与自愈</strong><br /><br />
      <ul>
        <li><code>VariableTableModel</code> 33 ms 帧合流增量刷新 + 变值微闪，4,000 点轮询刷新仅约 <strong>12 ms</strong></li>
        <li><code>LogBufferModel</code> 2,000 条环形缓冲 + 按天落盘（自动保留 30 天）</li>
        <li>异常断线 <strong>5 → 10 → 20 → 40 → 60 s</strong> 指数退避重连、同 Key 并发读合并、脉冲复位重试与补发</li>
      </ul>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>🛡️ ISA-101 工业人机防呆体验</strong><br /><br />
      <ul>
        <li>工艺拓扑机柜面板头栏 + 功能语义色点位，平时静默、仅报警时弹出脉冲徽章</li>
        <li>禁用按钮悬停直出原因、冻结读数强防呆横幅、缺配引导直达目标工站与点位</li>
        <li>内置 <strong>F1 十章交互式手册</strong>（随页面自动定位 + 全文检索）、关闭防误退托盘保护、单实例防双开与坏文件 <code>quarantine/</code> 一键隔离</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <strong>📱 手机浏览器、33 套主题与在线更新</strong><br /><br />
      <ul>
        <li>内置 HTTP 工作台，<code>ETag / 304</code> 500 ms 零流量同步 + 手机底部 5 键导航 + <code>frpc</code> 托管 + <code>--serve</code> 无头后台模式</li>
        <li>内置 <strong>33 套主题</strong>（20 纯色 + 13 二次元壁纸），支持导入本地图片自动取色并调节毛玻璃遮罩</li>
        <li>内置 <strong>在线静默更新</strong>，支持 GitHub Releases 与内网 <code>latest.json</code>，下载自动校验 SHA-256 并重启升级</li>
      </ul>
    </td>
  </tr>
</table>

---

## 🖼️ 界面预览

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
      <sub><strong>变量配置与主题外观</strong> — 左侧设备树 + 中间 30 Hz 增量点表 + 右侧实时读写详情卡（演示主题：<code>sky-mirror-train</code>）</sub>
    </td>
  </tr>
</table>

---

## 🔌 支持协议与寻址

| 协议 ID | 传输介质 | 端点示例 | 点表地址示例 | 特性说明 |
| :--- | :--- | :--- | :--- | :--- |
| `modbus-tcp` | TCP / IP | `192.168.0.10:502` | `40001`、`holding:0`、`00001` | 事务号校验、ABCD/CDAB 等字节序切换 |
| `modbus-rtu` / `modbus-ascii` | RS-485 / 串口 | `COM4 · 19200 8N1` | `40001`、`30001`、`00001` | 同串口多从站总线共享、冲突拦截 |
| `panasonic-mewtocol` | TCP / 串口 | `192.168.0.90:9094` | `DT100`、`R100`、`WR0` | 兼容旧工程 `StringFp` 文本格式 |
| `siemens-s7-1200` / `s7-200smart` | TCP / IP | `192.168.0.12:102` | `DB1.DBX0.0`、`DB1.DBW2`、`MW10` | 原生 ISO-on-TCP / S7 协议栈 |
| `raw-tcp` / `raw-serial` | TCP / 串口 | `127.0.0.1:9100` | 自由协议收发 | HEX / ASCII 调试、扫码枪与称重仪表 |
| 外部协议插件 | 自定义 | 放入 `plugins/` | 由插件定义 | C++ 插件接口见 [protocolplugin.h](src/protocols/protocolplugin.h) |

---

## 📊 性能实测

在同台 Windows 11 工作站（256 点持续变化、200 ms 周期）与原 `.NET WebMaster` 实测对比，完整数据与复现条件见 [docs/WebMaster与Qt性能实测.md](docs/WebMaster与Qt性能实测.md)：

| 指标（4 台 × 64 点 · 全点持续变化） | Qt 桌面工作台 | .NET WebMaster | 表现对比 |
| :--- | :---: | :---: | :--- |
| **实际采集吞吐** | **1,093.7 点/秒** | 658.8 点/秒 | **+66%** 采集达成率 |
| **端到端刷新延迟（P50 / P95）** | **122 / 221 ms** | 182 / 387 ms | 延迟降低 **33% / 43%** |
| **同地址两次应答间隔（P50 / P95）** | **230 / 283 ms** | 399 / 419 ms | 更贴近 200 ms 目标节拍 |
| **应用 CPU 占用（逻辑核）** | **0.74 核** | 2.42 核 | 降低 **69%** |
| **应用私有内存** | **81 MiB** | 135 MiB | 降低 **40%** |

> 单元测试内建 **4,000 点性能门禁**（`workbench_models`）：4,000 点批量读值合流 + 刷新耗时实测约 **12 ms**（远低于 33 ms 帧预算）。

---

## 🏗️ 系统架构

```mermaid
flowchart LR
    subgraph UI["界面与远程接入"]
        QML["Qt Quick / QML 工作台<br/>MES · 拓扑 · 设备 · 变量 · 日志 · F1 手册"]
        WEB["内置 HTTP 浏览器端<br/>500 ms ETag 同步 · 手机 5 键导航"]
    end

    subgraph CORE["C++17 核心层 (workbench_core)"]
        MDL["增量数据模型<br/>VariableTableModel · LogBufferModel"]
        RT["通讯运行调度<br/>指数退避重连 · RS-485 共享 · 并发合并"]
        ST["安全与运维<br/>原子存储 · 滚动备份 · 单实例 · 在线更新"]
    end

    subgraph PROTO["协议与插件层"]
        BUILTIN["Modbus · MEWTOCOL<br/>Siemens S7 · 自由协议"]
        PLUG["plugins/*.dll<br/>外部动态协议插件"]
    end

    QML <--> MDL
    WEB <--> RT
    MDL <--> RT
    RT <--> ST
    RT <--> BUILTIN
    RT <--> PLUG
```

---

## 🚀 快速下载与在线更新

> [!TIP]
> 前往 [**GitHub Releases**](https://github.com/AMXZzzz/CommunicationWorkbench/releases) 下载最新版本：
> - **Windows 安装版（推荐）**：`CommunicationWorkbench-Setup-<版本>.exe`，支持一键安装、开机自启托盘与**后续在线静默升级**。
> - **绿色便携版**：`CommunicationWorkbench-Windows-x64-<版本>.zip`，解压后直接运行 `CommunicationWorkbench.exe`。

### 在线自动更新
软件已默认内置更新源 `github:AMXZzzz/CommunicationWorkbench`，在「**系统设置 → 关于与更新**」点击 **立即检查更新** 即可自动检测、SHA-256 校验并一键静默升级（全程保留现场工程配置与日志）。
- **无外网工厂内网**：将打包生成的 `Setup.exe` 与 `latest.json` 放至内网静态文件服务，把更新源地址改为 `http://<内网IP>/latest.json` 即可。

### 手机与平板访问
在「**系统设置 → 访问口令**」设置登录口令，再在「**系统设置 → 浏览器访问**」开启监听并将监听 IP 设为 `0.0.0.0`（默认端口 `64001`），手机连同一 WiFi 打开局域网地址即可实时监控与调试；支持配合同目录 `frpc.exe` 实现外网穿透。

---

## 🛠️ 本地构建

**环境要求**：Qt `6.10+`（`Quick`、`QuickControls2`、`Network`、`SerialPort`、`WebSockets`、`HttpServer`、`Widgets`、`Concurrent`）、CMake `3.22+`、Visual Studio（MSVC x64）、Inno Setup 6（仅打安装包需要）。

```powershell
# 1. 配置与编译（含全部 6 套 C++ / QML 测试）
cmake --preset qt-msvc-x64 -DWORKBENCH_BUILD_TESTS=ON
cmake --build build --config Release --target deploy workbench_model_tests workbench_runtime_tests workbench_project_tests workbench_qml_tests -- /m

# 2. 运行全部自动化测试
ctest --test-dir build -C Release --output-on-failure

# 3. 打包 Windows 安装程序与在线更新清单 latest.json
powershell -ExecutionPolicy Bypass -File .\installer\build-installer.ps1 -Version 1.0.0 -VersionNum 1.0.0.0
```

<details>
<summary><strong>⌨️ 常用快捷键与命令行参数（点击展开）</strong></summary>

#### 快捷键
| 快捷键 | 功能 |
| :--- | :--- |
| `F1` | 打开内置使用手册（自动定位当前页面章节） |
| `Ctrl + 1..7` | 快速切换工作台 7 个主页面 |
| `Ctrl + S` | 产线配置页保存草稿 / 其他页面立即持久化工程 |
| `Ctrl + F` | 聚焦当前页面搜索框（设备 / 变量 / 日志） |
| `F11` | 切换 / 退出全屏监控模式 |
| `Alt + ← / →` | 页面历史后退 / 前进 |

#### 命令行参数
```powershell
CommunicationWorkbench.exe --project "D:\车间\一号线.json"   # 打开独立工程文件（支持多工程同时运行）
CommunicationWorkbench.exe --tray                            # 启动后直接最小化至系统托盘
CommunicationWorkbench.exe --serve                           # 无窗口后台宿主模式（仅运行浏览器工作台）
CommunicationWorkbench.exe --page mes --theme starry-town    # 启动直达指定页面与主题
```

</details>

---

## 📖 文档

- 完整功能与现场操作指南：[docs/使用说明.md](docs/使用说明.md)（软件内按 **`F1`** 随时查阅交互式手册）
- 实测性能对比与原始数据：[docs/WebMaster与Qt性能实测.md](docs/WebMaster与Qt性能实测.md)
