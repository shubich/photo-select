#define AppName "PhotoSelect для Windows 7"
#define AppVersion "0.1.0"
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
function IsDotNet48Installed(): Boolean;
var
  Release: Cardinal;
begin
  Result := RegQueryDWordValue(HKLM, 'SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full', 'Release', Release)
    and (Release >= 528040);
end;

function InitializeSetup(): Boolean;
begin
  Result := IsDotNet48Installed();
  if not Result then
  begin
    MsgBox(
      'Для PhotoSelect Win7 нужен .NET Framework 4.8 Runtime.' + #13#10 + #13#10 +
      'Установите его с сайта Microsoft, перезагрузите компьютер при необходимости и запустите этот установщик снова:' + #13#10 +
      'https://dotnet.microsoft.com/download/dotnet-framework/net48',
      mbCriticalError,
      MB_OK);
  end;
end;
