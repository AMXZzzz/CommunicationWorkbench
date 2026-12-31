param(
    [string]$Version = "1.0.57",
    [string]$VersionNum = "1.0.57.0",
    [string]$Notes = "例行版本更新与体验优化。",
    [string]$BaseUrl = ""
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$releaseDir = Join-Path $root "out\Release"

foreach ($req in @("CommunicationWorkbench.exe", "qt.conf", "Qt6Core.dll", "extensions/Workbench.SDK.dll", "extensions/Workbench.SDK.xml", "使用说明.md", "协议接入.md", "open62541-LICENSE.txt", "sdk\protocolplugin.h",
                   "CSharp-Extensions.md", "examples/BarcodeToPlc/打开扫码示例.cmd", "examples/BarcodeToPlc/BarcodeToPlc.json",
                   "extensions/Workbench.vsix",
                   "examples/CameraScan/打开相机扫码示例.cmd", "examples/CameraScan/CameraScan.json", "examples/CameraScan/README.md",
                   "examples/CameraScan/CameraScan.cs", "examples/CameraScan/DemoDevices.cs",
                   "examples/WidthControl/打开调宽示例.cmd", "examples/WidthControl/WidthControl.json", "examples/WidthControl/README.md",
                   "examples/WidthControl/WidthControl.cs", "examples/WidthControl/Axis.cs", "examples/WidthControl/LoopbackPlc.cs",
                   "examples/YxdWidthControl/WidthControl.cs", "examples/YxdWidthControl/Axis.cs", "examples/YxdWidthControl/README.md",
                   "examples/BarcodeToPlc/Collector.cs", "examples/BarcodeToPlc/Traceability.cs",
                   "examples/BarcodeToPlc/BarcodeToPlc.cs", "examples/BarcodeToPlc/DemoDevices.cs", "examples/BarcodeToPlc/README.md")) {
    $full = Join-Path $releaseDir $req
    if (-not (Test-Path $full)) {
        throw "缺少发布文件：$req（请先执行 cmake --build --preset release）"
    }
}

$candidates = @(
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
)
$iscc = ($candidates | Where-Object { Test-Path $_ } | Select-Object -First 1)
if (-not $iscc) {
    $cmd = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($cmd) { $iscc = $cmd.Source }
}
if (-not $iscc) {
    throw "未找到 Inno Setup 6（ISCC.exe）。可通过 winget install JRSoftware.InnoSetup 安装。"
}

$iss = Join-Path $PSScriptRoot "CommunicationWorkbench.iss"
Write-Host "Using ISCC: $iscc"
& $iscc "/DAppVersion=$Version" "/DAppVersionNum=$VersionNum" $iss
if ($LASTEXITCODE -ne 0) {
    throw "ISCC 编译失败，退出码 $LASTEXITCODE"
}

$fileName = "CommunicationWorkbench-Setup-$Version.exe"
$outExe = Join-Path $root "out\$fileName"
if (-not (Test-Path $outExe)) {
    throw "未生成预期安装包：$outExe"
}
$info = Get-Item $outExe
$sizeMB = [Math]::Round($info.Length / 1MB, 1)
if ($sizeMB -lt 15) {
    throw "安装包体积异常偏小（${sizeMB} MB），请检查 windeployqt 部署目录。"
}

# Compute SHA-256 and emit latest.json for the built-in online updater.
$sha256 = (Get-FileHash $outExe -Algorithm SHA256).Hash.ToLower()
$downloadUrl = if ($BaseUrl) { $BaseUrl.TrimEnd('/') + '/' + [Uri]::EscapeDataString($fileName) } else { $fileName }
$manifest = [ordered]@{
    version     = $Version
    publishedAt = (Get-Date -Format "yyyy-MM-dd")
    notes       = $Notes
    url         = $downloadUrl
    sha256      = $sha256
    size        = $info.Length
}
$manifestPath = Join-Path $root "out\latest.json"
[IO.File]::WriteAllText($manifestPath, ($manifest | ConvertTo-Json -Depth 4) + "`n", (New-Object Text.UTF8Encoding($false)))

Write-Host "OK: $outExe (${sizeMB} MB)"
Write-Host "SHA256: $sha256"
Write-Host "Manifest: $manifestPath"
