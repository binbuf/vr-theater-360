; Inno Setup installer script for VR Media Player (Windows x64).
;
; Normally invoked by build.ps1, which passes these defines:
;   SourceDir      directory with the exported files (exe, pck, FFmpeg DLLs)
;   OutputDir      directory for the installer executable
;   OutputBaseName installer file name without extension
;   DisplayVersion version shown in the installer (e.g. "v1.2.3" or "c3e00a3-dirty")
;   NumericVersion numeric version for the file metadata (e.g. "1.2.3.0")

#ifndef SourceDir
  #error SourceDir define is required
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif
#ifndef OutputBaseName
  #define OutputBaseName "vr-media-player-windows-x86_64-setup"
#endif
#ifndef DisplayVersion
  #define DisplayVersion "dev"
#endif
#ifndef NumericVersion
  #define NumericVersion "0.0.0.0"
#endif

[Setup]
AppId={{8C1F5B2E-4A77-4E0D-9C3A-6B2D9E7F1A55}
AppName=VR Media Player
AppVerName=VR Media Player {#DisplayVersion}
AppVersion={#DisplayVersion}
AppPublisher=VR Media Player contributors
AppPublisherURL=https://github.com/binbuf/vr-theater-360
AppSupportURL=https://github.com/binbuf/vr-theater-360/issues
DefaultDirName={autopf}\VR Media Player
DefaultGroupName=VR Media Player
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseName}
SetupIconFile=icon.ico
UninstallDisplayIcon={app}\vr-media-player.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
; Per-user install by default; the user can choose "all users" in the dialog.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog commandline
VersionInfoVersion={#NumericVersion}
VersionInfoProductName=VR Media Player
VersionInfoProductVersion={#NumericVersion}
VersionInfoDescription=VR Media Player installer

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\VR Media Player"; Filename: "{app}\vr-media-player.exe"
Name: "{group}\Uninstall VR Media Player"; Filename: "{uninstallexe}"
Name: "{autodesktop}\VR Media Player"; Filename: "{app}\vr-media-player.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\vr-media-player.exe"; Description: "{cm:LaunchProgram,VR Media Player}"; Flags: nowait postinstall skipifsilent
