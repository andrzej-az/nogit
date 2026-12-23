; Inno Setup script for the NoGit Windows installer.
;
; Build the bundle first (build-aux/windows/bundle.sh), then, from an MSYS2 shell:
;   iscc //DVersion=<version> //DBundleDir=<bundle folder> //DOutputDir=<folder> build-aux/windows/nogit.iss
; build-aux/windows/ci.sh does both and passes these values.
;
; Installs per user by default (no admin prompt); "Install for all users" in the first page
; switches to Program Files. Git for Windows is required at run time and is not bundled.

#ifndef Version
  #define Version "0.0.0"
#endif
#ifndef BundleDir
  #define BundleDir "..\..\build-win\bundle"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\build-win"
#endif

[Setup]
; Stable across versions: Windows uses it to find the installed copy to upgrade or remove.
AppId={{1D984686-A557-42C7-BD8D-BDA7A8914A90}
AppName=NoGit
AppVersion={#Version}
AppVerName=NoGit {#Version}
AppPublisher=NoGit
DefaultDirName={autopf}\NoGit
DefaultGroupName=NoGit
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir={#OutputDir}
OutputBaseFilename=nogit-{#Version}-setup
SetupIconFile=..\..\data\windows\nogit.ico
UninstallDisplayIcon={app}\bin\nogit.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; NoGit is single-instance: close it before replacing its files.
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#BundleDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[InstallDelete]
; Files of an older version that this one no longer ships (renamed DLLs, loaders, locales).
; Only over an existing NoGit install, never in a folder that merely has a bin, lib or share.
Type: filesandordirs; Name: "{app}\bin"; Check: IsNoGitInstall
Type: filesandordirs; Name: "{app}\lib"; Check: IsNoGitInstall
Type: filesandordirs; Name: "{app}\share"; Check: IsNoGitInstall

[Icons]
; AppUserModelID matches the GApplication id, so the taskbar groups NoGit's windows together.
Name: "{autoprograms}\NoGit"; Filename: "{app}\bin\nogit.exe"; AppUserModelID: "dev.nogit.NoGit"
Name: "{autodesktop}\NoGit"; Filename: "{app}\bin\nogit.exe"; AppUserModelID: "dev.nogit.NoGit"; Tasks: desktopicon

[Run]
Filename: "{app}\bin\nogit.exe"; Description: "{cm:LaunchProgram,NoGit}"; Flags: nowait postinstall skipifsilent

[Code]
{ Git for Windows puts git.exe on PATH, or in its standard folders when installed without the
  PATH option; NoGit looks in the same places (GitRunner.default_git_command). }
function GitInstalled(): Boolean;
var
  Path: String;
begin
  Result := FileExists(ExpandConstant('{commonpf64}\Git\cmd\git.exe'))
    or FileExists(ExpandConstant('{localappdata}\Programs\Git\cmd\git.exe'));
  if not Result then
  begin
    Path := GetEnv('PATH');
    Result := FileSearch('git.exe', Path) <> '';
  end;
end;

var
  NoGitInstallChecked: Boolean;
  NoGitInstallFound: Boolean;

{ Whether the chosen folder already holds NoGit, so its old files may be cleared. Decided once,
  before the first [InstallDelete] entry: deleting bin removes the very file it looks for. }
function IsNoGitInstall(): Boolean;
begin
  if not NoGitInstallChecked then
  begin
    NoGitInstallFound := FileExists(ExpandConstant('{app}\bin\nogit.exe'));
    NoGitInstallChecked := True;
  end;
  Result := NoGitInstallFound;
end;

function InitializeSetup(): Boolean;
begin
  Result := True;
  if not GitInstalled() then
    Result := SuppressibleMsgBox(
      'NoGit needs Git for Windows, which was not found on this computer.' + #13#10 + #13#10 +
      'Install it from https://git-scm.com/download/win before using NoGit, or set its path ' +
      'later in NoGit''s preferences.' + #13#10 + #13#10 + 'Continue installing NoGit?',
      mbConfirmation, MB_YESNO, IDYES) = IDYES;
end;
