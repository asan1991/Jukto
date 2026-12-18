; Jukto for Windows — installer (Inno Setup 6). Built by windows/scripts/make-release.ps1:
;   iscc /DAppVersion=1.6.0 /DSourceDir=<staged app> /DOutputDir=<dist> Jukto.iss
; Installs per user into %LOCALAPPDATA%\Programs\Jukto (no administrator rights), so Jukto can update itself
; in place with a small patch. Registers jukto:// links for the Chrome extension.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\dist\stage"
#endif
#ifndef OutputDir
  #define OutputDir "..\dist"
#endif

[Setup]
AppId={{608F665E-89E2-4366-9812-FA5DBB302D15}
AppName=Jukto
AppVersion={#AppVersion}
AppVerName=Jukto {#AppVersion}
AppPublisher=@asan_djantaliev
AppPublisherURL=https://github.com/asan1991/Jukto
AppSupportURL=https://t.me/jukto_app
AppUpdatesURL=https://github.com/asan1991/Jukto/releases
VersionInfoVersion={#AppVersion}
DefaultDirName={localappdata}\Programs\Jukto
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
DefaultGroupName=Jukto
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir={#OutputDir}
OutputBaseFilename=Jukto-{#AppVersion}-Windows-Setup
SetupIconFile=..\Jukto\Assets\Jukto.ico
UninstallDisplayIcon={app}\Jukto.exe
UninstallDisplayName=Jukto
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=force
RestartApplications=no
ShowLanguageDialog=auto

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\Jukto"; Filename: "{app}\Jukto.exe"
Name: "{userdesktop}\Jukto"; Filename: "{app}\Jukto.exe"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Classes\jukto"; ValueType: string; ValueName: ""; ValueData: "URL:Jukto"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\jukto"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\jukto\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\Jukto.exe"",0"
Root: HKCU; Subkey: "Software\Classes\jukto\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\Jukto.exe"" ""%1"""

[InstallDelete]
; files left aside by an earlier in-app patch
Type: files; Name: "{app}\*.jukto-old"

[Run]
; also after a silent update started from inside Jukto: the new version opens by itself
Filename: "{app}\Jukto.exe"; Description: "{cm:LaunchProgram,Jukto}"; Flags: nowait postinstall

[UninstallDelete]
Type: files; Name: "{app}\*.jukto-old"
