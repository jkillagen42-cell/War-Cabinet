; War Cabinet — Windows 11 installer
;
; Compiled by Inno Setup 6 in CI:  ISCC.exe /DAppVersion=1.0.0 WarCabinet.iss
; The output is an unsigned installer; Windows shows a SmartScreen notice on the
; first run ("More info", then "Run anyway"). Per-user install needs no admin.

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

#define AppName "War Cabinet"
#define AppPublisher "War Cabinet"
#define AppExe "WarCabinet.exe"

[Setup]
AppId={{8E1B5C2A-4E77-4C3D-9B76-3C1A0B2D5E44}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
DefaultDirName={localappdata}\Programs\{#AppName}
DefaultGroupName={#AppName}
PrivilegesRequired=lowest
DisableProgramGroupPage=yes
OutputDir=Output
OutputBaseFilename=WarCabinetSetup-{#AppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{#AppExe}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"
Name: "quicklaunchicon"; Description: "Create a Start Menu shortcut"; GroupDescription: "Shortcuts:"

[Files]
Source: "..\..\publish\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\..\shared\unit-catalogue.txt"; DestDir: "{app}\Resources"; Flags: ignoreversion
Source: "..\..\README.md"; DestDir: "{app}"; Flags: ignoreversion isreadme

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{group}\Uninstall {#AppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon
Name: "{userprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: quicklaunchicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "Run {#AppName}"; Flags: nowait postinstall skipifsilent

; Campaign data in %LOCALAPPDATA%\WarCabinet is deliberately left in place on
; uninstall: removing the app must not destroy the player's campaign record.
