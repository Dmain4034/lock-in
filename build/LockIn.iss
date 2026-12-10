; Lock In installer (Inno Setup). Build with build\Build-Package.ps1.
#define AppVersion "1.0.0"

[Setup]
AppId={{6C1F4E2A-9B7D-4C3E-A5F1-2D8E7B4C9A10}
AppName=Lock In
AppVersion={#AppVersion}
AppVerName=Lock In {#AppVersion}
AppPublisher=Dmain4034
AppPublisherURL=https://github.com/Dmain4034/lock-in
DefaultDirName={localappdata}\Programs\LockIn
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
OutputDir=..\dist
OutputBaseFilename=LockIn-Setup
SetupIconFile=lockin.ico
UninstallDisplayIcon={app}\Lock In.exe
UninstallDisplayName=Lock In
WizardStyle=modern dark
WizardImageFile=wizard-side.bmp
WizardSmallImageFile=wizard-small.bmp
WizardImageStretch=no
WizardImageBackColor=$000000
Compression=lzma2
SolidCompression=yes
CloseApplications=yes

[Tasks]
Name: "desktopicon"; Description: "Put Lock In on my desktop"; GroupDescription: "Shortcuts:"

[Files]
Source: "Lock In.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "Lock In.exe"; DestDir: "{app}"; DestName: "Emergency Unlock.exe"; Flags: ignoreversion
Source: "..\README.txt"; DestDir: "{app}"; Flags: ignoreversion isreadme

[InstallDelete]
; Lock In 1.0 ran PowerShell scripts from {app}\app. Remove them, but keep app\data:
; the new Lock In moves your apps and stats from there to %LOCALAPPDATA%\LockIn the first time it runs.
Type: files; Name: "{app}\app\*.ps1"
Type: files; Name: "{app}\app\lockin.ico"

[Icons]
Name: "{userprograms}\Lock In"; Filename: "{app}\Lock In.exe"
Name: "{userprograms}\Lock In - Music widget"; Filename: "{app}\Lock In.exe"; Parameters: "--now-playing"
Name: "{userprograms}\Lock In - Emergency Unlock"; Filename: "{app}\Emergency Unlock.exe"
Name: "{userdesktop}\Lock In"; Filename: "{app}\Lock In.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Lock In.exe"; Description: "Open Lock In now"; Flags: nowait postinstall skipifsilent
; In-app updates run this installer silently: reopen Lock In when they finish.
Filename: "{app}\Lock In.exe"; Flags: nowait; Check: WizardSilent

[UninstallRun]
; Unlock and put the taskbar / wallpaper back before removing anything.
Filename: "{app}\Emergency Unlock.exe"; Flags: waituntilterminated; RunOnceId: "LockInEmergency"

[UninstallDelete]
Type: filesandordirs; Name: "{app}\app"
Type: filesandordirs; Name: "{localappdata}\LockIn"

[Code]
function InitializeSetup(): Boolean;
begin
  Result := True;
  if FileExists(ExpandConstant('{localappdata}\LockIn\state.json')) or FileExists(ExpandConstant('{localappdata}\Programs\LockIn\app\data\state.json')) then
  begin
    MsgBox('Lock In is locked in right now. Unlock first, then run setup again.', mbError, MB_OK);
    Result := False;
  end;
end;
