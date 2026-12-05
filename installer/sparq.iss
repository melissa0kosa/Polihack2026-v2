; Sparq Windows installer (issue #217). Built by .github/workflows/release.yml, or by hand:
;   iscc /DAppVersion=0.1.0 /DSourceDir=..\app\build\windows\x64\runner\Release installer\sparq.iss
; SourceDir must already contain the Microsoft C++ runtime DLLs (installer/package.sh copies them).

#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\app\build\windows\x64\runner\Release"
#endif
#define AppName "Sparq"
#define AppExe "study_app.exe"

[Setup]
; Never change AppId: Windows uses it to find the installed app for updates and uninstall.
AppId={{8B2E6C1D-4F7A-4E3B-9C55-5A7D2F1E9B40}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Sparq team (Polihack 2026)
AppPublisherURL=https://github.com/melissa0kosa/Polihack2026-v2
; Per-user install: no administrator rights needed, installs to %LOCALAPPDATA%\Programs\Sparq.
PrivilegesRequired=lowest
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=Output
OutputBaseFilename=Sparq-Setup-{#AppVersion}
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{group}\Uninstall {#AppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
