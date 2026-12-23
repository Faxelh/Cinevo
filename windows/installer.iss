; Installateur de Cinevo pour Windows (Inno Setup). Construit par GitHub : .github/workflows/cinevo-windows.yml
#ifndef AppVersion
  #define AppVersion "dev"
#endif

[Setup]
AppId={{6E8C2B4A-5D1F-4C7A-9B8E-CF1E0A7D3C21}
AppName=Cinevo
AppVersion={#AppVersion}
AppPublisher=Faxel Kwadio
AppPublisherURL=https://github.com/Faxelh/Cinevo
DefaultDirName={localappdata}\Programs\Cinevo
DefaultGroupName=Cinevo
DisableProgramGroupPage=yes
; Installation pour l'utilisateur : aucune demande d'administrateur, mises à jour silencieuses.
PrivilegesRequired=lowest
OutputDir=Output
OutputBaseFilename=Cinevo-Setup
SetupIconFile=cinevo.ico
UninstallDisplayIcon={app}\Cinevo.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
; Demande à Windows de relire les icônes (sinon l'ancienne reste affichée après une mise à jour).
ChangesAssociations=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "french"; MessagesFile: "compiler:Languages\French.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "dist\Cinevo\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Cinevo"; Filename: "{app}\Cinevo.exe"
Name: "{autodesktop}\Cinevo"; Filename: "{app}\Cinevo.exe"; Tasks: desktopicon

[Run]
Filename: "{sys}\ie4uinit.exe"; Parameters: "-show"; Flags: runhidden nowait skipifdoesntexist
Filename: "{app}\Cinevo.exe"; Description: "{cm:LaunchProgram,Cinevo}"; Flags: nowait postinstall skipifsilent
; Après une mise à jour silencieuse, Cinevo se relance tout seul.
Filename: "{app}\Cinevo.exe"; Flags: nowait; Check: WizardSilent
