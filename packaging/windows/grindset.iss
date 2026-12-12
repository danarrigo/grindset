#ifndef BuildDir
  #error BuildDir must point to the complete Flutter Windows release directory.
#endif
#ifndef OutputDir
  #error OutputDir is required.
#endif
#ifndef AppVersion
  #define AppVersion "1.3.0"
#endif

[Setup]
AppId=app.grindset
AppName=Grindset
AppVersion={#AppVersion}
AppPublisher=Grindset
DefaultDirName={localappdata}\Programs\Grindset
DefaultGroupName=Grindset
UsePreviousGroup=no
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
DisableProgramGroupPage=yes
DisableDirPage=auto
CloseApplications=force
RestartApplications=no
SetupMutex=Grindset.Installer
UninstallDisplayName=Grindset
UninstallDisplayIcon={app}\grindset.exe
SetupIconFile={#BuildDir}\data\flutter_assets\assets\tray.ico
OutputDir={#OutputDir}
OutputBaseFilename=grindset-{#AppVersion}-windows-x64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[InstallDelete]
Type: files; Name: "{userprograms}\Lockin\Lockin.lnk"
Type: dirifempty; Name: "{userprograms}\Lockin"
Type: files; Name: "{autodesktop}\Lockin.lnk"
Type: files; Name: "{app}\lockin.exe"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Icons]
Name: "{group}\Grindset"; Filename: "{app}\grindset.exe"; AppUserModelID: "app.grindset"
Name: "{autodesktop}\Grindset"; Filename: "{app}\grindset.exe"; Tasks: desktopicon; AppUserModelID: "app.grindset"

[Run]
Filename: "{app}\grindset.exe"; Description: "Open Grindset"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{sys}\schtasks.exe"; Parameters: "/delete /tn ""Grindset strict mode"" /f"; Flags: runhidden; RunOnceId: "StrictModeTask"

[Code]
const
  RunKey = 'Software\Microsoft\Windows\CurrentVersion\Run';
  ApprovedKey = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run';
  LegacyUninstallKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\app.lockin.lockin_is1';

{ Grindset was installed as Lockin. Keep its start-with-Windows choice under the new name. }
procedure MoveLegacyStartup;
var
  Startup: String;
  Approved: AnsiString;
begin
  if not RegQueryStringValue(HKCU, RunKey, 'Lockin', Startup) then
    Exit;
  if not (RegQueryBinaryValue(HKCU, ApprovedKey, 'Lockin', Approved) and
          (Length(Approved) > 0) and (Ord(Approved[1]) mod 2 = 1)) then
    RegWriteStringValue(HKCU, RunKey, 'Grindset', ExpandConstant('{app}\grindset.exe') + ' --background');
  RegDeleteValue(HKCU, RunKey, 'Lockin');
  RegDeleteValue(HKCU, ApprovedKey, 'Lockin');
end;

{ Removes the Lockin install so it does not stay listed beside Grindset. Data stays. }
procedure UninstallLegacy;
var
  Command: String;
  ResultCode: Integer;
  Waited: Integer;
begin
  if not RegQueryStringValue(HKCU, LegacyUninstallKey, 'UninstallString', Command) then
    Exit;
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/f /im lockin.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec(RemoveQuotes(Command), '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  { The uninstaller hands off to a copy of itself and returns at once. }
  Waited := 0;
  while RegKeyExists(HKCU, LegacyUninstallKey) and (Waited < 120) do
  begin
    Sleep(250);
    Waited := Waited + 1;
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssInstall then
  begin
    MoveLegacyStartup;
    UninstallLegacy;
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Startup: String;
  Executable: String;
begin
  if CurUninstallStep = usUninstall then
    if RegQueryStringValue(HKCU, RunKey, 'Grindset', Startup) then
    begin
      Executable := Lowercase(ExpandConstant('{app}\grindset.exe'));
      Startup := Lowercase(Startup);
      if (Startup = Executable) or (Pos(Executable + ' ', Startup) = 1) or
         (Pos('"' + Executable + '"', Startup) = 1) then
      begin
        RegDeleteValue(HKCU, RunKey, 'Grindset');
        RegDeleteValue(HKCU, ApprovedKey, 'Grindset');
      end;
    end;
  // History and authentication live outside the installation directory.
  // Uninstall preserves them. Reset this device in Settings to clear data.
end;
