#ifndef AppVersion
  #error AppVersion must be supplied by build-release.ps1
#endif
#ifndef StageDir
  #error StageDir must be supplied by build-release.ps1
#endif
#ifndef OutputDir
  #error OutputDir must be supplied by build-release.ps1
#endif

#ifdef VerificationInstall
  #define LumaAppId "{{BEC8B954-1377-45A3-AD20-1D334BA4FD55}"
  #define LumaAppName "Luma Verification"
  #define LumaMutex "Local\LumaWindowsVerification"
#else
  #define LumaAppId "{{EA6356B0-10D1-45C0-B167-35C5CBEA0BB7}"
  #define LumaAppName "Luma"
  #define LumaMutex "Local\LumaWindows"
#endif

[Setup]
AppId={#LumaAppId}
AppName={#LumaAppName}
AppVersion={#AppVersion}
AppVerName={#LumaAppName} {#AppVersion}
AppPublisher=Luma
AppPublisherURL=https://github.com/ch3rusha/luma
AppSupportURL=https://github.com/ch3rusha/luma/issues
AppUpdatesURL=https://github.com/ch3rusha/luma/releases
DefaultDirName={localappdata}\Programs\{#LumaAppName}
DefaultGroupName={#LumaAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.19041
AppMutex={#LumaMutex}
CloseApplications=no
RestartApplications=no
OutputDir={#OutputDir}
OutputBaseFilename=Luma-{#AppVersion}-Windows-x64-Setup
SetupIconFile=..\resources\luma.ico
UninstallDisplayIcon={app}\Luma.exe
UninstallDisplayName={#LumaAppName}
VersionInfoVersion={#AppVersion}
VersionInfoProductName=Luma
VersionInfoProductVersion={#AppVersion}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
Uninstallable=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#StageDir}\Luma.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#StageDir}\THIRD-PARTY-NOTICES.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#StageDir}\README.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#LumaAppName}"; Filename: "{app}\Luma.exe"
Name: "{autodesktop}\{#LumaAppName}"; Filename: "{app}\Luma.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Luma.exe"; Description: "{cm:LaunchProgram,{#LumaAppName}}"; Flags: postinstall nowait skipifsilent

[Code]
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  StartupCommand: String;
  InstalledCommand: String;
begin
  if CurUninstallStep = usUninstall then begin
    { Remove only the startup registration for this installed executable.
      The local SQLite database and preferences are outside the install directory. }
    InstalledCommand := '"' + ExpandConstant('{app}\Luma.exe') + '" --autostart';
    if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run',
      'Luma.Windows', StartupCommand) then begin
      if CompareText(StartupCommand, InstalledCommand) = 0 then
        RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', 'Luma.Windows');
    end;
  end;
end;
