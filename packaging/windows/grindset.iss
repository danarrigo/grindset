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
AppMutex=Local\Grindset.SingleInstance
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
  StrictModeTask = 'Grindset strict mode';
  AppMutexName = 'Local\Grindset.SingleInstance';

var
  StrictModeWasEnabled: Boolean;

procedure StopGrindset;
var
  ResultCode: Integer;
  Waited: Integer;
begin
  if Exec(ExpandConstant('{sys}\taskkill.exe'), '/im grindset.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0) then
  begin
    Waited := 0;
    while CheckForMutexes(AppMutexName) and (Waited < 8) do
    begin
      Sleep(250);
      Waited := Waited + 1;
    end;
  end;
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/f /im grindset.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

procedure PauseStrictModeTask;
var
  Service, Folder, Task: Variant;
  ResultCode: Integer;
begin
  StrictModeWasEnabled := False;
  try
    Service := CreateOleObject('Schedule.Service');
    Service.Connect;
    Folder := Service.GetFolder('\');
    Task := Folder.GetTask(StrictModeTask);
    if Task.Enabled then
    begin
      StrictModeWasEnabled := True;
      Task.Enabled := False;
    end;
  except
    if Exec(ExpandConstant('{sys}\schtasks.exe'), '/query /tn "' + StrictModeTask + '"', '', SW_HIDE, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0) then
    begin
      if Exec(ExpandConstant('{sys}\schtasks.exe'), '/change /tn "' + StrictModeTask + '" /disable', '', SW_HIDE, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0) then
        StrictModeWasEnabled := True;
    end;
  end;
end;

procedure ResumeStrictModeTask;
var
  Service, Folder, Task: Variant;
  ResultCode: Integer;
begin
  if not StrictModeWasEnabled then
    Exit;
  try
    Service := CreateOleObject('Schedule.Service');
    Service.Connect;
    Folder := Service.GetFolder('\');
    Task := Folder.GetTask(StrictModeTask);
    Task.Enabled := True;
  except
    Exec(ExpandConstant('{sys}\schtasks.exe'), '/change /tn "' + StrictModeTask + '" /enable', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  end;
  StrictModeWasEnabled := False;
end;

function SplitCommand(const Command: String; var ExePath, ExtraArgs: String): Boolean;
var
  Trimmed, LowerCmd: String;
  QuotePos, ExeEnd, SpacePos: Integer;
begin
  Result := False;
  ExePath := '';
  ExtraArgs := '';
  Trimmed := Trim(Command);
  if Trimmed = '' then
    Exit;
  if Trimmed[1] = '"' then
  begin
    QuotePos := Pos('"', Copy(Trimmed, 2, Length(Trimmed)));
    if QuotePos <= 1 then
      Exit;
    ExePath := Copy(Trimmed, 2, QuotePos - 1);
    ExtraArgs := Trim(Copy(Trimmed, QuotePos + 2, Length(Trimmed)));
    Result := ExePath <> '';
    Exit;
  end;
  LowerCmd := Lowercase(Trimmed);
  ExeEnd := Pos('.exe', LowerCmd);
  if (ExeEnd > 0) and ((ExeEnd + 3 = Length(Trimmed)) or (Trimmed[ExeEnd + 4] = ' ')) then
  begin
    ExePath := Copy(Trimmed, 1, ExeEnd + 3);
    ExtraArgs := Trim(Copy(Trimmed, ExeEnd + 4, Length(Trimmed)));
  end
  else
  begin
    SpacePos := Pos(' ', Trimmed);
    if SpacePos > 0 then
    begin
      ExePath := Copy(Trimmed, 1, SpacePos - 1);
      ExtraArgs := Trim(Copy(Trimmed, SpacePos + 1, Length(Trimmed)));
    end
    else
      ExePath := Trimmed;
  end;
  Result := ExePath <> '';
end;

function IsValidLegacyUninstaller(const ExePath: String; var ResolvedPath: String): Boolean;
var
  LockinDir, AppDir, ResolvedDir, FileName: String;
begin
  Result := False;
  ResolvedPath := ExpandFileName(ExePath);
  if not FileExists(ResolvedPath) then
    Exit;
  LockinDir := Lowercase(AddBackslash(ExpandFileName(ExpandConstant('{localappdata}\Programs\Lockin'))));
  AppDir := Lowercase(AddBackslash(ExpandFileName(ExpandConstant('{app}'))));
  ResolvedDir := Lowercase(AddBackslash(ExtractFileDir(ResolvedPath)));
  if (Pos(LockinDir, ResolvedDir) <> 1) and (Pos(AppDir, ResolvedDir) <> 1) then
    Exit;
  FileName := Lowercase(ExtractFileName(ResolvedPath));
  if (Length(FileName) < 9) or (Pos('unins', FileName) <> 1) or
     (Copy(FileName, Length(FileName) - 3, 4) <> '.exe') then
    Exit;
  Result := True;
end;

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
    RegWriteStringValue(HKCU, RunKey, 'Grindset', '"' + ExpandConstant('{app}\grindset.exe') + '" --background');
  RegDeleteValue(HKCU, RunKey, 'Lockin');
  RegDeleteValue(HKCU, ApprovedKey, 'Lockin');
end;

{ Removes the Lockin install so it does not stay listed beside Grindset. Data stays. }
procedure UninstallLegacy;
var
  Command, ExePath, ExtraArgs, ResolvedPath: String;
  ResultCode: Integer;
  Waited: Integer;
begin
  if not RegQueryStringValue(HKCU, LegacyUninstallKey, 'UninstallString', Command) then
    Exit;
  if (not SplitCommand(Command, ExePath, ExtraArgs)) or
     (not IsValidLegacyUninstaller(ExePath, ResolvedPath)) then
    RaiseException('Could not verify the previous Lockin uninstaller. Uninstall Lockin manually and run Setup again.');
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/f /im lockin.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  if not Exec(ResolvedPath, '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART', '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    RaiseException('Could not start the previous Lockin uninstaller. Close Lockin and run Setup again.');
  { The uninstaller hands off to a copy of itself and returns at once. }
  Waited := 0;
  while RegKeyExists(HKCU, LegacyUninstallKey) and (Waited < 120) do
  begin
    Sleep(250);
    Waited := Waited + 1;
  end;
  if RegKeyExists(HKCU, LegacyUninstallKey) then
    RaiseException('The previous Lockin version did not finish uninstalling. Close Lockin and run Setup again.');
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssInstall then
  begin
    PauseStrictModeTask;
    StopGrindset;
    MoveLegacyStartup;
    UninstallLegacy;
  end
  else if CurStep = ssPostInstall then
  begin
    ResumeStrictModeTask;
  end;
end;

procedure DeinitializeSetup;
begin
  ResumeStrictModeTask;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Startup: String;
  Executable: String;
  ResultCode: Integer;
begin
  if CurUninstallStep = usUninstall then
  begin
    Exec(ExpandConstant('{sys}\schtasks.exe'), '/delete /tn "' + StrictModeTask + '" /f', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
    StopGrindset;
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
  end;
  // History and authentication live outside the installation directory.
  // Uninstall preserves them. Reset this device in Settings to clear data.
end;
