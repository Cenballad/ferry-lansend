; Ferry 电脑端安装脚本
; 安装方式：快速安装（默认路径）/ 自定义安装（用户自选目录）

#define MyAppName "Ferry"
#define MyAppVersion "1.0"
#define MyAppPublisher "Ferry"
#define MyAppExeName "Ferry.exe"

[Setup]
AppId={{B7D41C2E-9A83-4F16-8E5D-3C71A2B90F44}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=C:\DevEnv\inno-setup\output
OutputBaseFilename=Ferry-1.0-Setup
SetupIconFile=C:\APP\Agent\Ferry\desktop\windows\runner\resources\app_icon.ico
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName}
CloseApplications=yes

[Languages]
Name: "chs"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; Flags: checkedonce

[Files]
Source: "C:\APP\Agent\Ferry\desktop\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "C:\APP\Agent\Ferry\desktop\使用说明.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "C:\APP\Agent\Ferry\desktop\windows\runner\resources\app_icon.ico"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "运行 {#MyAppName}"; Flags: nowait postinstall skipifsilent

[Code]
var
  ChoicePage: TWizardPage;
  QuickChosen: Boolean;

// 注意：这里不用单选按钮（TInputOptionWizardPage）。
// 在 200% 高 DPI 下，Inno 的单选圆圈控件不会自动缩放，圆圈会被裁掉一半。
// 改用两个普通按钮：按钮是 Inno 内置页一直在用的控件，任何 DPI 下都渲染正常，
// 而且点一下直接往下走，比"先选中再点下一步"少一步操作。
procedure QuickInstallClick(Sender: TObject);
begin
  QuickChosen := True;
  WizardForm.NextButton.OnClick(WizardForm.NextButton);
end;

procedure CustomInstallClick(Sender: TObject);
begin
  QuickChosen := False;
  WizardForm.NextButton.OnClick(WizardForm.NextButton);
end;

procedure InitializeWizard;
var
  QuickBtn, CustomBtn: TNewButton;
begin
  ChoicePage := CreateCustomPage(wpWelcome, '选择安装方式',
    '快速安装会把程序装到默认位置；自定义安装可以自己选安装目录。');

  QuickBtn := TNewButton.Create(ChoicePage);
  QuickBtn.Parent := ChoicePage.Surface;
  QuickBtn.Left := 0;
  QuickBtn.Top := ScaleY(8);
  QuickBtn.Width := ScaleX(240);
  QuickBtn.Height := ScaleY(50);
  QuickBtn.Caption := '快速安装' + #13#10 + '（推荐，装到默认位置）';
  QuickBtn.OnClick := @QuickInstallClick;

  CustomBtn := TNewButton.Create(ChoicePage);
  CustomBtn.Parent := ChoicePage.Surface;
  CustomBtn.Left := ScaleX(260);
  CustomBtn.Top := ScaleY(8);
  CustomBtn.Width := ScaleX(240);
  CustomBtn.Height := ScaleY(50);
  CustomBtn.Caption := '自定义安装' + #13#10 + '（自己选择安装目录）';
  CustomBtn.OnClick := @CustomInstallClick;
end;

function ShouldSkipPage(PageID: Integer): Boolean;
begin
  // 快速安装时跳过目录选择页；自定义安装时正常显示。
  Result := (PageID = wpSelectDir) and QuickChosen;
end;
