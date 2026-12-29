@echo off
setlocal
chcp 65001 >nul
set "app=%~dp0..\..\CommunicationWorkbench.exe"
if not exist "%app%" set "app=%~dp0..\..\out\Release\CommunicationWorkbench.exe"
if not exist "%app%" (
  echo 找不到示例配套的工作台。请先构建 Release 或从完整的程序目录打开本示例。
  pause
  exit /b 1
)
tasklist /fi "IMAGENAME eq CommunicationWorkbench.exe" /nh /fo csv | findstr /i /c:"CommunicationWorkbench.exe" >nul
if not errorlevel 1 (
  echo 工作台正在运行。请在现场允许时保存并从托盘退出，再打开独立的相机扫码示例。
  pause
  exit /b 1
)
set "folder=%LOCALAPPDATA%\CommunicationWorkbench\Examples\CameraScan"
set "project=%folder%\CameraScan.json"
if not exist "%folder%" mkdir "%folder%"
if not exist "%project%" copy /b "%~dp0CameraScan.json" "%project%" >nul
if not exist "%project%" (
  echo 无法创建示例工程。请检查示例目录和写入权限。
  pause
  exit /b 1
)
rem Validate the saved copy before the workbench can auto-connect any device.
powershell.exe -NoProfile -NonInteractive -Command ^
  "$ErrorActionPreference='Stop'; $cfg=Get-Content -LiteralPath $env:project -Raw -Encoding UTF8 | ConvertFrom-Json;" ^
  "if ($cfg.extensionExample -cne 'CameraScan' -or $cfg.devices.Count -ne 2) {exit 1};" ^
  "foreach ($d in $cfg.devices) {if ($false -ne $d.autoConnect -or $false -ne $d.autoReconnect -or $d.endpoint -notmatch '^127\.0\.0\.1:[0-9]{1,5}$') {exit 1}}"
if errorlevel 1 (
  echo 示例只允许两台本机回环设备，且必须关闭自动连接和自动重连。请检查示例副本。
  echo "%project%"
  pause
  exit /b 1
)
start "" "%app%" --project "%project%" --page mes --studio
