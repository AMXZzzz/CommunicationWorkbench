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
tasklist /fi "IMAGENAME eq CommunicationWorkbench.exe" /nh | findstr /i /c:"CommunicationWorkbench.exe" >nul
if not errorlevel 1 (
  echo 工作台已经运行。请在合适时机退出工作台后再打开独立的扫码示例。
  pause
  exit /b 1
)
set "folder=%LOCALAPPDATA%\CommunicationWorkbench\Examples\BarcodeToPlc"
set "project=%folder%\BarcodeToPlc.json"
if not exist "%folder%" mkdir "%folder%"
if not exist "%project%" copy /b "%~dp0BarcodeToPlc.json" "%project%" >nul
if not exist "%project%" (
  echo 无法创建示例工程。请检查示例目录和写入权限。
  pause
  exit /b 1
)
start "" "%app%" --project "%project%" --page variables --studio
