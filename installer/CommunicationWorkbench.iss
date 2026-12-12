; =============================================================================
; 通讯调试工具 (Qt 6) Windows 安装包脚本 (Inno Setup 6)
; 输出：out\CommunicationWorkbench-Setup-<版本>.exe
; =============================================================================

#define AppName        "通讯调试工具"
#define AppShortName   "CommunicationWorkbench"
#define AppPublisher   "CommunicationWorkbench"
#define AppExeName     "CommunicationWorkbench.exe"
#define SrcDir         "..\out\Release"

#ifndef AppVersion
  #define AppVersion     "1.0.2"
#endif
#ifndef AppVersionNum
  #define AppVersionNum  "1.0.2.0"
#endif

[Setup]
AppId={{8F3D4B19-7C62-4E88-9A41-2D75B6C3E1F2}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
VersionInfoVersion={#AppVersionNum}
VersionInfoProductTextVersion={#AppVersion}

DefaultDirName={autopf}\{#AppShortName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
AllowNoIcons=yes

; 普通用户可直接安装到用户目录；有管理员权限时也可选择为所有用户安装
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog

Compression=lzma2/max
SolidCompression=yes
LZMANumBlockThreads=4

OutputDir=..\out
OutputBaseFilename=CommunicationWorkbench-Setup-{#AppVersion}
SetupIconFile=..\assets\workbench.ico
UninstallDisplayIcon={app}\{#AppExeName}
UninstallDisplayName={#AppName}

ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

WizardStyle=modern
ShowLanguageDialog=no

[Languages]
Name: "chs"; MessagesFile: "Languages\ChineseSimplified.isl"

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "快捷方式:"
Name: "autostart";   Description: "开机自动启动并收进系统托盘"; GroupDescription: "启动选项:"; Flags: unchecked

[Files]
Source: "{#SrcDir}\*"; DestDir: "{app}"; \
    Flags: ignoreversion recursesubdirs createallsubdirs; \
    Excludes: "*.pdb,*.ilk,*.exp,*.lib"

[Dirs]
Name: "{app}\plugins"
Name: "{app}\wallpapers"

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExeName}"; WorkingDir: "{app}"
Name: "{group}\使用说明"; Filename: "{app}\使用说明.md"; WorkingDir: "{app}"
Name: "{group}\{cm:UninstallProgram,{#AppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Registry]
Root: HKA; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; \
    ValueType: string; ValueName: "{#AppShortName}"; ValueData: """{app}\{#AppExeName}"" --tray"; \
    Flags: uninsdeletevalue; Tasks: autostart

[Run]
Filename: "{app}\{#AppExeName}"; Description: "立即启动 {#AppName}"; \
    WorkingDir: "{app}"; Flags: nowait postinstall skipifsilent
; 在线静默升级传入 /RESTARTAPP 时，安装完成后自动重新拉起新版程序
Filename: "{app}\{#AppExeName}"; WorkingDir: "{app}"; \
    Flags: nowait postinstall; Check: ShouldRestartAfterUpdate

[Code]
function ShouldRestartAfterUpdate(): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
  begin
    if CompareText(ParamStr(I), '/RESTARTAPP') = 0 then
    begin
      Result := True;
      Exit;
    end;
  end;
end;

procedure StopRunningInstance();
var
  ResultCode: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'),
       '/F /IM {#AppExeName}',
       '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Sleep(1000);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  StopRunningInstance();
  Result := '';
end;

function InitializeUninstall(): Boolean;
begin
  StopRunningInstance();
  Result := True;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  DataDir: String;
begin
  if (CurUninstallStep = usPostUninstall) and (not UninstallSilent) then
  begin
    DataDir := ExpandConstant('{localappdata}\{#AppShortName}');
    if DirExists(DataDir) then
    begin
      if MsgBox('是否一并删除现场工程配置、日志与自动备份？' + #13#10 + #13#10 +
                '数据位置：' + DataDir + #13#10 + #13#10 +
                '选「否」将保留全部配置与日志，重新安装后可继续使用。',
                mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
        DelTree(DataDir, True, True, True);
    end;
  end;
end;
