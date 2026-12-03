#define BundleDir AddBackslash(SourcePath) + "..\build\windows\x64\runner\Release"
#define AppExe "agent_sync_desktop.exe"

[Setup]
AppId=com.agentsync.agentSyncDesktop
AppName=Agent Sync Desktop
AppVersion={#GetVersionNumbersString(AddBackslash(BundleDir) + AppExe)}
DefaultDirName={localappdata}\Programs\Agent Sync Desktop
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
OutputDir=..\build\installers
OutputBaseFilename=Agent-Sync-Windows-x64
UninstallDisplayIcon={app}\{#AppExe}
Compression=lzma2
SolidCompression=yes

[Files]
Source: "{#BundleDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#CrtDir}\*.dll"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\Agent Sync Desktop"; Filename: "{app}\{#AppExe}"
