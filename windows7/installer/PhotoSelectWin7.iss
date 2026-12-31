#define AppName "PhotoSelect для Windows 7"
#define AppVersion "0.1.1"
#define AppPublisher "PhotoSelect"
#define AppExeName "PhotoSelectWin7.exe"

[Setup]
AppId={{B42323C3-ABCA-43CF-90E8-A5B7E5B0B2D0}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
DefaultDirName={pf}\PhotoSelect Win7
DefaultGroupName=PhotoSelect Win7
DisableProgramGroupPage=yes
OutputBaseFilename=PhotoSelectWin7Setup
Compression=lzma
SolidCompression=yes
MinVersion=6.1
PrivilegesRequired=admin
UninstallDisplayIcon={app}\{#AppExeName}

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Tasks]
Name: "desktopicon"; Description: "Создать ярлык на рабочем столе"; GroupDescription: "Дополнительные ярлыки:"; Flags: unchecked

[Files]
Source: "..\PhotoSelect.Win7\bin\Release\{#AppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion isreadme

[Icons]
Name: "{group}\PhotoSelect Win7"; Filename: "{app}\{#AppExeName}"
Name: "{group}\Удалить PhotoSelect Win7"; Filename: "{uninstallexe}"
Name: "{autodesktop}\PhotoSelect Win7"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "Запустить PhotoSelect Win7"; Flags: nowait postinstall skipifsilent

[Code]
function IsDotNet35Enabled(): Boolean;
var
  Installed: Cardinal;
begin
  Result := RegQueryDWordValue(HKLM32, 'SOFTWARE\Microsoft\NET Framework Setup\NDP\v3.5', 'Install', Installed)
    and (Installed = 1);
end;

function InitializeSetup(): Boolean;
begin
  Result := IsDotNet35Enabled();
  if not Result then
  begin
    MsgBox(
      'Для PhotoSelect Win7 нужен компонент .NET Framework 3.5.' + #13#10 + #13#10 +
      'Включите Microsoft .NET Framework 3.5.1 (Windows 7) или .NET Framework 3.5 (Windows 8.1) ' +
      'в разделе «Панель управления → Программы и компоненты → Включение или отключение компонентов Windows».',
      mbCriticalError,
      MB_OK);
  end;
end;
