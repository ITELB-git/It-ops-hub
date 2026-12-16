; Inno Setup script — produces IT-Ops-Hub-Setup.exe
; Build after `flutter build windows --release`:
;   ISCC.exe windows\installer\it_ops_hub.iss   (run from the app/ folder)

#define AppName "IT-Ops Hub"
#define AppVersion "1.0.0"
#define AppPublisher "Elbarbary Group - IT"
#define AppExe "it_ops_hub.exe"

[Setup]
AppId={{6C1E7F0A-5B7B-4E44-9C8B-1F2B7E0C9A11}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
DefaultDirName={autopf}\IT-Ops Hub
DefaultGroupName={#AppName}
OutputDir=..\..\build\windows\installer
OutputBaseFilename=IT-Ops-Hub-Setup-{#AppVersion}
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequiredOverridesAllowed=dialog
WizardStyle=modern

[Languages]
Name: "arabic"; MessagesFile: "compiler:Languages\Arabic.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
