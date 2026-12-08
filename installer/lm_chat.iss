; Lumen Bridge — установщик для Windows.
; Сборка: ISCC.exe installer\lm_chat.iss
; Результат: dist\lumen-bridge-setup-<версия>.exe

#define MyAppName "Lumen Bridge"
#ifndef MyAppVersion
#define MyAppVersion "1.8.0"
#endif
#ifndef MyAppVersionNumeric
#define MyAppVersionNumeric "1.8.0.0"
#endif
#define MyAppExeName "Lumen Bridge.exe"

[Setup]
AppId={{B5E3A0C4-9D7F-4A62-8D0B-2F6C1E9A4B73}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher=Lumen Bridge Contributors
DefaultDirName={localappdata}\Programs\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=..\dist
OutputBaseFilename=lumen-bridge-setup-{#MyAppVersion}
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
SetupLogging=yes
CloseApplications=yes
RestartApplications=no
VersionInfoVersion={#MyAppVersionNumeric}
VersionInfoCompany=Lumen Bridge Contributors
VersionInfoDescription={#MyAppName} installer
VersionInfoProductName={#MyAppName}
VersionInfoProductVersion={#MyAppVersionNumeric}

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; Основной exe переименовывается для меню «Пуск» и диспетчера задач.
Source: "..\build\windows\x64\runner\Release\lm_chat.exe"; DestDir: "{app}"; DestName: "{#MyAppExeName}"; Flags: ignoreversion
Source: "..\build\windows\x64\runner\Release\*"; Excludes: "lm_chat.exe"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[InstallDelete]
; The previous installer shipped this executable name.
Type: files; Name: "{app}\LM Chat.exe"

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; Пользовательские данные (история и токены) лежат вне папки приложения
; и при удалении намеренно не затрагиваются.
Type: filesandordirs; Name: "{app}\data"
