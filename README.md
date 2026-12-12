# 通讯调试工具 (CommunicationWorkbench)

基于 **Qt 6 / QML / C++17** 构建的工业上位机通讯调试与产线 MES 监控工作台。

## 核心特性

- **多协议工业内核**：内置 Modbus TCP / RTU / ASCII、松下 MEWTOCOL（含 `StringFp` 兼容）、西门子 S7-1200 / S7-200SMART、自由协议 TCP/串口，支持 `plugins/` 外部动态协议插件（SDK 见 `src/protocols/protocolplugin.h`）。
- **现场级通讯健壮性**：异常断线指数退避自动重连（5→10→20→40→60 s）、RS-485 一口多站共享与冲突拦截、同 Key 并发读请求合并、整数小数位双向精确换算、脉冲复位重试与断线重连补发。
- **高性能 C++ 增量模型**：`VariableTableModel`（33 ms 帧合流增量刷新 + 变值微闪，4000 点轮询刷新 ~12 ms）与 `LogBufferModel`（2000 条环形缓冲 + 按天落盘 30 天）。
- **ISA-101 工业人机体验**：
  - 工艺拓扑机柜面板头栏 + 功能语义色点位 + 仅报警时弹出脉冲徽章；
  - 禁用按钮悬停显示原因、冻结读数强防呆横幅、缺配精准直达目标工站与点位、防风暴浮动 Toast、内置 **F1 交互式使用手册**；
  - 关闭窗口防误退（托盘驻留保护）、单实例防双开、每日滚动备份与坏文件 `quarantine/` 一键隔离。
- **手机浏览器与在线更新**：内置 HTTP 工作台（`ETag / 304` 500 ms 增量同步 + 手机底部 5 键栏 + `frpc` 内网穿透 + `--serve` 无头模式）；内置 **在线自动更新**（支持内网 `latest.json` 与 `github:owner/repo`，SHA-256 校验与静默自动重启升级）；内置 **33 套主题**（20 纯色 + 13 二次元背景，支持自定义本地壁纸）。

## 本地构建

需要 Qt 6.10+（含 `Quick`、`QuickControls2`、`Network`、`SerialPort`、`HttpServer`、`Widgets`、`Concurrent`）、CMake 3.22+、Visual Studio（MSVC x64）与 Inno Setup 6（仅打安装包需要）。

```powershell
# 配置与编译（带测试）
cmake --preset qt-msvc-x64 -DWORKBENCH_BUILD_TESTS=ON
cmake --build build --config Release --target deploy workbench_model_tests workbench_runtime_tests workbench_project_tests workbench_qml_tests -- /m

# 运行全套测试
ctest --test-dir build -C Release --output-on-failure

# 生成 Windows 安装包与 latest.json
powershell -ExecutionPolicy Bypass -File .\installer\build-installer.ps1 -Version 1.0.0 -VersionNum 1.0.0.0
```

## 在线更新配置

在软件「系统设置 → 关于与更新」的**更新源地址**中填写：
- GitHub Releases：`github:AMXZzzz/CommunicationWorkbench`
- 内网静态托管：`http://<内网IP>/latest.json`

## 文档

详细操作说明见 [docs/使用说明.md](docs/使用说明.md)，运行软件后随时按 **F1** 也可打开内置手册。
