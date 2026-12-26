#ifndef AppVersion
  #error AppVersion must be supplied by build-release.ps1
#endif
#ifndef StageDir
  #error StageDir must be supplied by build-release.ps1
#endif
#ifndef OutputDir
  #error OutputDir must be supplied by build-release.ps1
#endif

[Setup]
AppId={{EA6356B0-10D1-45C0-B167-35C5CBEA0BB7}
AppName=Luma
AppVersion={#AppVersion}
AppVerName=Luma {#AppVersion}
AppPublisher=Luma
AppPublisherURL=https://github.com/ch3rusha/luma-macos
AppSupportURL=https://github.com/ch3rusha/luma-macos/issues
AppUpdatesURL=https://github.com/ch3rusha/luma-macos/releases
DefaultDirName={localappdata}\Programs\Luma
DefaultGroupName=Luma
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.19041
AppMutex=Local\LumaWindows
CloseApplications=no
RestartApplications=no
OutputDir={#OutputDir}
OutputBaseFilename=Luma-{#AppVersion}-Windows-x64-Setup
SetupIconFile=..\resources\luma.ico
UninstallDisplayIcon={app}\Luma.exe
UninstallDisplayName=Luma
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
Name: "{autoprograms}\Luma"; Filename: "{app}\Luma.exe"
Name: "{autodesktop}\Luma"; Filename: "{app}\Luma.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Luma.exe"; Description: "{cm:LaunchProgram,Luma}"; Flags: postinstall nowait skipifsilent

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
