; War Cabinet Desktop — Windows 11 installer
;
; Compiled by Inno Setup 6 in CI:  ISCC.exe /DAppVersion=1.0.0 WarCabinetDesktop.iss
; The output is an unsigned installer; Windows shows a SmartScreen notice on
; the first run ("More info", then "Run anyway"). Per-user install needs no
; administrator rights, and Windows 11 already includes the WebView2 Runtime
; the app uses, so no browser engine is bundled.

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

#define AppName "War Cabinet Desktop"
#define AppPublisher "War Cabinet"
#define AppExe "WarCabinetDesktop.exe"

[Setup]
AppId={{C3D7E8A1-6B4F-4F2E-9E77-5B2F1C9D7A11}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
DefaultDirName={localappdata}\Programs\{#AppName}
DefaultGroupName={#AppName}
PrivilegesRequired=lowest
DisableProgramGroupPage=yes
OutputDir=Output
OutputBaseFilename=WarCabinetDesktopSetup-{#AppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{#AppExe}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"
Name: "quicklaunchicon"; Description: "Create a Start Menu shortcut"; GroupDescription: "Shortcuts:"

[Files]
Source: "..\..\publish-desktop\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\..\README.md"; DestDir: "{app}"; Flags: ignoreversion isreadme

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{group}\Uninstall {#AppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon
Name: "{userprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: quicklaunchicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "Run {#AppName}"; Flags: nowait postinstall
; Runs again after a silent in-app update, so the app reopens by itself.

; Data in %LOCALAPPDATA%\WarCabinet\Desktop (the WebView2 profile and the
; backups) is deliberately left in place on uninstall: removing the app must
; not destroy the player's campaign record or backups.
