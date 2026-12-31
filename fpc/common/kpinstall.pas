unit kpinstall;

{$mode objfpc}{$H+}

{ Native / user-local installs for missing KP substrate (issue #138).
  Operator decisions 2026-09-15:
  1. TTY: prompt s/N. CI / non-TTY: fail with instructions (never silent).
     --yes / KP_INSTALL_CONFIRM=1 is explicit opt-in (incl. CI).
  2. Prefer user-local, no sudo/doas, on every OS. Native pkg mgr
     (apt/dnf/pacman/choco/winget machine-wide) only if no unprivileged path.
  3. No known path → loud fail + SETUP.md. No curl|sh pipe.
  4. Platform matrix: see PLAN_KP_RETIRE_BASH_CROSSPLATFORM.md. }

interface

uses
  Classes, SysUtils, kprecords;

const
  ExitInstallNeedConfirm = 2;
  ExitInstallNoManager = 1;
  ZeroReleaseVersion = '0.8.0';
  DefaultSCAPContentDir = '/usr/share/xml/scap/ssg/content';

type
  TInstallKind = (ikOllama, ikZero, ikGrype, ikLynis, ikOscap, ikScapContent);

function DetectPackageManager: string;
function IsCiEnv: Boolean;
function StdinIsTTY: Boolean;
function PrivilegeEscalator: string;
function PickInstallTag(Kind: TInstallKind): string;
function InstallConfirmed(YesFlag: Boolean): Boolean;
function ConfirmInstall(YesFlag: Boolean; const Display: string;
  out TextErr: string): Boolean;
function InstallCommandLine(const Kind: TInstallKind; const Mgr: string): string;
function PosturePackage(const Kind: TInstallKind; const Mgr: string): string;
function TryInstallDep(Kind: TInstallKind; YesFlag, DryRun: Boolean;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
function ScapContentResolved: string;
function ScapPackageInstallWanted: Boolean;
procedure AppendHostPosture(var Sub: TKpCheckList; Enforce: Boolean);

{ the same file, also through a symlink: a system package links its commands into the installed tree }
function KpSameFile(const A, B: string): Boolean;

implementation

uses
{$IFDEF UNIX}
  BaseUnix,
{$ENDIF}
{$IFDEF WINDOWS}
  Windows,
{$ENDIF}
  kpcommon, kpsecuretemp;

{$IFDEF UNIX}
function libc_isatty(fd: LongInt): LongInt; cdecl; external 'c' name 'isatty';
{$ENDIF}

function IsCiEnv: Boolean;
var
  V: string;
begin
  V := LowerCase(Trim(KpGetenv('CI')));
  Result := (V = 'true') or (V = '1') or (V = 'yes') or
    (KpGetenv('GITHUB_ACTIONS') <> '') or
    (KpGetenv('GITLAB_CI') <> '') or
    (KpGetenv('TF_BUILD') <> '');
end;

function StdinIsTTY: Boolean;
{$IFDEF WINDOWS}
var
  H: THandle;
{$ENDIF}
begin
{$IFDEF UNIX}
  Result := libc_isatty(0) <> 0;
{$ELSE}
{$IFDEF WINDOWS}
  H := GetStdHandle(STD_INPUT_HANDLE);
  Result := (H <> INVALID_HANDLE_VALUE) and (GetFileType(H) = FILE_TYPE_CHAR);
{$ELSE}
  Result := False;
{$ENDIF}
{$ENDIF}
end;

function PrivilegeEscalator: string;
begin
  if CommandExists('sudo') then
    Exit('sudo');
  if CommandExists('doas') then
    Exit('doas');
  Result := '';
end;

function PosturePackage(const Kind: TInstallKind; const Mgr: string): string;
begin
  Result := '';
  case Kind of
    ikGrype:
      if Mgr = 'brew' then
        Result := 'grype';
    ikLynis:
      if (Mgr = 'brew') or (Mgr = 'apt') or (Mgr = 'dnf') or (Mgr = 'pacman') then
        Result := 'lynis';
    ikOscap:
      if Mgr = 'brew' then
        Result := 'openscap'
      else if (Mgr = 'apt') or (Mgr = 'dnf') then
        Result := 'openscap-scanner';
    ikScapContent:
      if Mgr = 'apt' then
        Result := 'ssg-base'
      else if Mgr = 'dnf' then
        Result := 'scap-security-guide';
  end;
end;

function PostureTagPrefix(const Kind: TInstallKind): string;
begin
  case Kind of
    ikGrype: Result := 'grype';
    ikLynis: Result := 'lynis';
    ikOscap: Result := 'oscap';
    ikScapContent: Result := 'scap';
  else
    Result := '';
  end;
end;

function PickPostureTag(const Kind: TInstallKind): string;
const
  Mgrs: array[0..3] of string = ('brew', 'apt', 'dnf', 'pacman');
  Bins: array[0..3] of string = ('brew', 'apt-get', 'dnf', 'pacman');
var
  i: Integer;
  Prefix: string;
begin
  Result := '';
  Prefix := PostureTagPrefix(Kind);
  if Prefix = '' then
    Exit;
  for i := 0 to High(Mgrs) do
  begin
    if PosturePackage(Kind, Mgrs[i]) = '' then
      Continue;
    if Mgrs[i] = 'brew' then
    begin
      if CommandExists('brew') then
        Exit(Prefix + '-brew');
    end
    else if CommandExists(Bins[i]) and (PrivilegeEscalator <> '') then
      Exit(Prefix + '-' + Mgrs[i]);
  end;
end;

function UserLocalBin: string;
var
  Home: string;
begin
  Home := KpGetenv('HOME');
  if Home = '' then
    Home := KpGetenv('USERPROFILE');
  Result := IncludeTrailingPathDelimiter(Home) + '.local' + DirectorySeparator + 'bin';
end;

function UserLocalPrefix: string;
var
  Home: string;
begin
  Home := KpGetenv('HOME');
  if Home = '' then
    Home := KpGetenv('USERPROFILE');
  Result := IncludeTrailingPathDelimiter(Home) + '.local';
end;

function DetectPackageManager: string;
begin
{$IFDEF WINDOWS}
  if CommandExists('winget') then
    Exit('winget');
  if CommandExists('choco') then
    Exit('choco');
{$ENDIF}
  if CommandExists('brew') then
    Exit('brew');
  if CommandExists('apt-get') then
    Exit('apt');
  if CommandExists('dnf') then
    Exit('dnf');
  if CommandExists('pacman') then
    Exit('pacman');
  Result := '';
end;

function InstallConfirmed(YesFlag: Boolean): Boolean;
begin
  Result := YesFlag or (KpGetenv('KP_INSTALL_CONFIRM') = '1');
end;

function PromptTTY(const Display: string): Boolean;
var
  Line: string;
begin
  Write(StdErr, 'kp-install: instalar com o comando abaixo? [s/N]' + LineEnding);
  Write(StdErr, '  ' + Display + LineEnding);
  Write(StdErr, '> ');
  ReadLn(Line);
  Line := LowerCase(Trim(Line));
  Result := (Line = 's') or (Line = 'y') or (Line = 'sim') or (Line = 'yes');
end;

function ConfirmInstall(YesFlag: Boolean; const Display: string;
  out TextErr: string): Boolean;
begin
  TextErr := '';
  if InstallConfirmed(YesFlag) then
    Exit(True);
  if IsCiEnv or (not StdinIsTTY) then
  begin
    TextErr :=
      'kp-install: recusa instalar sem confirmação (CI ou stdin não é TTY — nunca instala em silêncio). ' +
      'Rode no terminal e responda s/N, ou passe --yes / KP_INSTALL_CONFIRM=1. Comando: ' +
      Display + LineEnding;
    Exit(False);
  end;
  Result := PromptTTY(Display);
  if not Result then
    TextErr := 'kp-install: operador recusou (N). Comando era: ' + Display + LineEnding;
end;

function InstallCommandLine(const Kind: TInstallKind; const Mgr: string): string;
begin
  Result := '';
  if Mgr = '' then
    Exit;
  case Kind of
    ikOllama:
      if Mgr = 'brew' then
      begin
{$IFDEF DARWIN}
        Result := 'brew install --cask ollama';
{$ELSE}
        Result := 'brew install ollama';
{$ENDIF}
      end
      else if Mgr = 'winget' then
        Result := 'winget install --id Ollama.Ollama --exact --scope user --accept-package-agreements --accept-source-agreements'
      else if Mgr = 'choco' then
        Result := 'choco install ollama -y'
      else if Mgr = 'apt' then
        Result := 'apt-get install -y ollama'
      else if Mgr = 'dnf' then
        Result := 'dnf install -y ollama'
      else if Mgr = 'pacman' then
        Result := 'pacman -S --noconfirm ollama';
    ikZero:
      if Mgr = 'brew' then
        Result := 'brew install Gitlawb/homebrew-tap/zero'
      else if (Mgr = 'winget') or (Mgr = 'choco') or (Mgr = 'npm') then
        Result := 'npm install --global --prefix ' + UserLocalPrefix + ' @gitlawb/zero@' + ZeroReleaseVersion
      else if Mgr = 'user-script' then
        Result := 'Gitlawb install.sh --version ' + ZeroReleaseVersion + ' --install-dir ' + UserLocalBin;
    ikGrype, ikLynis, ikOscap, ikScapContent:
      if PosturePackage(Kind, Mgr) <> '' then
      begin
        if Mgr = 'brew' then
          Result := 'brew install ' + PosturePackage(Kind, Mgr)
        else if Mgr = 'apt' then
          Result := 'apt-get install -y ' + PosturePackage(Kind, Mgr)
        else if Mgr = 'dnf' then
          Result := 'dnf install -y ' + PosturePackage(Kind, Mgr)
        else if Mgr = 'pacman' then
          Result := 'pacman -S --noconfirm ' + PosturePackage(Kind, Mgr);
      end;
  end;
end;

function PickInstallTag(Kind: TInstallKind): string;
begin
  Result := '';
  case Kind of
    ikZero:
      begin
        if CommandExists('curl') then
          Exit('zero-user-script');
        if CommandExists('npm') then
          Exit('zero-npm-prefix');
        if CommandExists('brew') then
          Exit('zero-brew');
      end;
    ikOllama:
      begin
{$IFDEF WINDOWS}
        if CommandExists('winget') then
          Exit('ollama-winget-user');
{$ENDIF}
        if CommandExists('brew') then
          Exit('ollama-brew');
{$IFDEF WINDOWS}
        if CommandExists('choco') then
          Exit('ollama-choco');
{$ENDIF}
        if CommandExists('apt-get') and (PrivilegeEscalator <> '') then
          Exit('ollama-apt');
        if CommandExists('dnf') and (PrivilegeEscalator <> '') then
          Exit('ollama-dnf');
        if CommandExists('pacman') and (PrivilegeEscalator <> '') then
          Exit('ollama-pacman');
        if CommandExists('curl') and (PrivilegeEscalator <> '') then
          Exit('ollama-official-script');
      end;
    ikGrype, ikLynis, ikOscap, ikScapContent:
      Exit(PickPostureTag(Kind));
  end;
end;

function KindOfPostureTag(const Tag: string): TInstallKind;
var
  Prefix: string;
  Dash: Integer;
begin
  Result := ikOllama;
  Dash := Pos('-', Tag);
  if Dash < 2 then
    Exit;
  Prefix := Copy(Tag, 1, Dash - 1);
  if Prefix = 'grype' then
    Result := ikGrype
  else if Prefix = 'lynis' then
    Result := ikLynis
  else if Prefix = 'oscap' then
    Result := ikOscap
  else if Prefix = 'scap' then
    Result := ikScapContent;
end;

function DisplayForTag(const Tag: string): string;
begin
  if Tag = 'zero-user-script' then
    Result := 'curl Gitlawb/zero install.sh → --install-dir ' + UserLocalBin +
      ' (v' + ZeroReleaseVersion + ', sem sudo)'
  else if Tag = 'zero-npm-prefix' then
    Result := 'npm install --global --prefix ' + UserLocalPrefix + ' @gitlawb/zero@' +
      ZeroReleaseVersion
  else if Tag = 'zero-brew' then
    Result := InstallCommandLine(ikZero, 'brew')
  else if Tag = 'ollama-winget-user' then
    Result := InstallCommandLine(ikOllama, 'winget')
  else if Tag = 'ollama-brew' then
    Result := InstallCommandLine(ikOllama, 'brew')
  else if Tag = 'ollama-choco' then
    Result := 'sudo/admin: ' + InstallCommandLine(ikOllama, 'choco')
  else if Tag = 'ollama-apt' then
    Result := PrivilegeEscalator + ' apt-get install -y ollama'
  else if Tag = 'ollama-dnf' then
    Result := PrivilegeEscalator + ' dnf install -y ollama'
  else if Tag = 'ollama-pacman' then
    Result := PrivilegeEscalator + ' pacman -S --noconfirm ollama'
  else if Tag = 'ollama-official-script' then
    Result := 'curl ollama.com/install.sh (arquivo local; o script pode pedir ' +
      PrivilegeEscalator + ')'
  else if Copy(Tag, Length(Tag) - 3, 4) = '-apt' then
    Result := PrivilegeEscalator + ' ' + InstallCommandLine(KindOfPostureTag(Tag), 'apt')
  else if Copy(Tag, Length(Tag) - 3, 4) = '-dnf' then
    Result := PrivilegeEscalator + ' ' + InstallCommandLine(KindOfPostureTag(Tag), 'dnf')
  else if Copy(Tag, Length(Tag) - 6, 7) = '-pacman' then
    Result := PrivilegeEscalator + ' ' + InstallCommandLine(KindOfPostureTag(Tag), 'pacman')
  else if Copy(Tag, Length(Tag) - 4, 5) = '-brew' then
    Result := InstallCommandLine(KindOfPostureTag(Tag), 'brew')
  else
    Result := Tag;
end;

function ManualHint(Kind: TInstallKind): string;
begin
  case Kind of
    ikZero:
      Result :=
        'kp-install: nenhum caminho viável para zero (curl→~/.local/bin, npm --prefix ~/.local, brew). ' +
        'Instale à mão conforme SETUP.md §1 e rode de novo.' + LineEnding;
    ikGrype:
      Result :=
        'kp-install: este gerenciador não tem pacote grype. Instale o binário da Anchore à mão, sem curl|sh.' +
        LineEnding;
    ikOscap:
      Result :=
        'kp-install: sem pacote openscap neste gerenciador (apt/dnf: openscap-scanner; brew: openscap). ' +
        'Instale à mão, sem curl|sh.' + LineEnding;
    ikScapContent:
      Result :=
        'kp-install: sem pacote de conteúdo SCAP neste gerenciador (apt: ssg-base, derivada Debian: ssg-debderived; ' +
        'dnf: scap-security-guide; brew não tem). Instale à mão, sem curl|sh.' + LineEnding;
    ikLynis:
      Result :=
        'kp-install: sem pacote lynis neste gerenciador (brew, apt, dnf, pacman). Instale à mão, sem curl|sh.' +
        LineEnding;
  else
    Result :=
      'kp-install: nenhum caminho viável para ollama (winget --scope user, brew, apt/dnf/pacman, script oficial). ' +
      'Instale à mão conforme SETUP.md §2 e rode de novo.' + LineEnding;
  end;
end;

function RunArgs(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; out Combined: string; out Code: Integer): Boolean;
var
  Bin: string;
begin
  Bin := Which(Exe);
  if Bin = '' then
    Bin := Exe;
  Result := RunCapture(Bin, Args, TimeoutMs, Combined, Code);
end;

function RunPrivileged(const Exe: string; const Args: array of string;
  out Combined: string; out Code: Integer): Boolean;
var
  Esc: string;
  All: array of string;
  i, Off: Integer;
begin
  Esc := PrivilegeEscalator;
  if Esc = '' then
  begin
    Combined := 'sem sudo/doas no PATH';
    Code := 127;
    Exit(False);
  end;
  if IsCiEnv or (not StdinIsTTY) then
  begin
    SetLength(All, Length(Args) + 2);
    All[0] := '-n';
    All[1] := Exe;
    Off := 2;
  end
  else
  begin
    SetLength(All, Length(Args) + 1);
    All[0] := Exe;
    Off := 1;
  end;
  for i := 0 to High(Args) do
    All[Off + i] := Args[i];
  Result := RunArgs(Esc, All, 600000, Combined, Code);
end;

function RunPostureInstall(const Tag: string; out Combined: string; out Code: Integer): Boolean;
var
  Kind: TInstallKind;
  Mgr, Pkg: string;
begin
  Result := False;
  Code := 127;
  Combined := '';
  Kind := KindOfPostureTag(Tag);
  if Pos('-brew', Tag) > 0 then
    Mgr := 'brew'
  else if Pos('-apt', Tag) > 0 then
    Mgr := 'apt'
  else if Pos('-dnf', Tag) > 0 then
    Mgr := 'dnf'
  else if Pos('-pacman', Tag) > 0 then
    Mgr := 'pacman'
  else
    Exit;
  Pkg := PosturePackage(Kind, Mgr);
  if Pkg = '' then
  begin
    Combined := 'sem pacote';
    Exit(False);
  end;
  if Mgr = 'brew' then
    Result := RunArgs('brew', ['install', Pkg], 600000, Combined, Code)
  else if Mgr = 'apt' then
    Result := RunPrivileged('apt-get', ['install', '-y', Pkg], Combined, Code)
  else if Mgr = 'dnf' then
    Result := RunPrivileged('dnf', ['install', '-y', Pkg], Combined, Code)
  else
    Result := RunPrivileged('pacman', ['-S', '--noconfirm', Pkg], Combined, Code);
end;

function RunTag(const Tag: string; out Combined: string; out Code: Integer): Boolean;
var
  TempDir, Script, Url, ErrMsg: string;
begin
  Combined := '';
  Code := 127;
  Result := False;
  if Tag = 'zero-user-script' then
  begin
    ForceDirectories(UserLocalBin);
    TempDir := '';
    if not MakePrivateTempDir('kp-install', TempDir, ErrMsg) then
    begin
      Combined := 'kp-install: private temp dir: ' + ErrMsg;
      Code := 1;
      Exit(False);
    end;
    try
      Script := IncludeTrailingPathDelimiter(TempDir) + 'install.sh';
      Url := 'https://raw.githubusercontent.com/Gitlawb/zero/v' + ZeroReleaseVersion +
        '/scripts/install.sh';
      if not RunArgs('curl', ['--fail', '--location', '--silent', '--show-error',
        Url, '--output', Script], 120000, Combined, Code) then
        Exit(False);
{$IFDEF UNIX}
      FpChmod(Script, &700);
{$ENDIF}
      Result := RunCapture(Script, ['--version', ZeroReleaseVersion, '--install-dir', UserLocalBin],
        300000, Combined, Code);
    finally
      RemovePrivateTempDir(TempDir);
    end;
  end
  else if Tag = 'zero-npm-prefix' then
    Result := RunArgs('npm', ['install', '--global', '--prefix', UserLocalPrefix,
      '@gitlawb/zero@' + ZeroReleaseVersion], 300000, Combined, Code)
  else if Tag = 'zero-brew' then
    Result := RunArgs('brew', ['install', 'Gitlawb/homebrew-tap/zero'], 600000, Combined, Code)
  else if Tag = 'ollama-winget-user' then
    Result := RunArgs('winget', ['install', '--id', 'Ollama.Ollama', '--exact', '--scope', 'user',
      '--accept-package-agreements', '--accept-source-agreements'], 600000, Combined, Code)
  else if Tag = 'ollama-brew' then
  begin
{$IFDEF DARWIN}
    Result := RunArgs('brew', ['install', '--cask', 'ollama'], 600000, Combined, Code);
{$ELSE}
    Result := RunArgs('brew', ['install', 'ollama'], 600000, Combined, Code);
{$ENDIF}
  end
  else if Tag = 'ollama-choco' then
    Result := RunArgs('choco', ['install', 'ollama', '-y'], 600000, Combined, Code)
  else if Tag = 'ollama-apt' then
    Result := RunPrivileged('apt-get', ['install', '-y', 'ollama'], Combined, Code)
  else if Tag = 'ollama-dnf' then
    Result := RunPrivileged('dnf', ['install', '-y', 'ollama'], Combined, Code)
  else if Tag = 'ollama-pacman' then
    Result := RunPrivileged('pacman', ['-S', '--noconfirm', 'ollama'], Combined, Code)
  else if Tag = 'ollama-official-script' then
  begin
    TempDir := '';
    if not MakePrivateTempDir('kp-install', TempDir, ErrMsg) then
    begin
      Combined := 'kp-install: private temp dir: ' + ErrMsg;
      Code := 1;
      Exit(False);
    end;
    try
      Script := IncludeTrailingPathDelimiter(TempDir) + 'install.sh';
      if not RunArgs('curl', ['--fail', '--location', '--silent', '--show-error',
        'https://ollama.com/install.sh', '--output', Script], 120000, Combined, Code) then
        Exit(False);
{$IFDEF UNIX}
      FpChmod(Script, &700);
{$ENDIF}
      Result := RunPrivileged('sh', [Script], Combined, Code);
    finally
      RemovePrivateTempDir(TempDir);
    end;
  end
  else if (Copy(Tag, 1, 6) = 'grype-') or (Copy(Tag, 1, 6) = 'lynis-') or
    (Copy(Tag, 1, 6) = 'oscap-') or (Copy(Tag, 1, 5) = 'scap-') then
    Result := RunPostureInstall(Tag, Combined, Code);
end;

function TryInstallDep(Kind: TInstallKind; YesFlag, DryRun: Boolean;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  Tag, Display, Combined, Label_: string;
  Code: Integer;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  if Kind = ikOllama then
    Label_ := 'ollama'
  else if Kind = ikGrype then
    Label_ := 'grype'
  else if Kind = ikLynis then
    Label_ := 'lynis'
  else if Kind = ikOscap then
    Label_ := 'oscap'
  else if Kind = ikScapContent then
    Label_ := 'scap-content'
  else
    Label_ := 'zero';
  Tag := PickInstallTag(Kind);
  if Tag = '' then
  begin
    TextErr := ManualHint(Kind);
    ExitCode := ExitInstallNoManager;
    Exit(False);
  end;
  Display := DisplayForTag(Tag);
  if DryRun then
  begin
    TextOut := 'kp-install: dry-run [' + Tag + '] — ' + Display + LineEnding;
    Exit(True);
  end;
  if not ConfirmInstall(YesFlag, Display, TextErr) then
  begin
    ExitCode := ExitInstallNeedConfirm;
    Exit(False);
  end;
  if not RunTag(Tag, Combined, Code) then
  begin
    TextErr := 'kp-install: falhou [' + Tag + ']: ' + Combined + LineEnding +
      'Instale à mão conforme SETUP.md.' + LineEnding;
    ExitCode := ExitInstallNoManager;
    Exit(False);
  end;
  TextOut := 'kp-install: ok ' + Label_ + ' via ' + Tag + LineEnding +
    'Se o binário ficou em ' + UserLocalBin + ', coloque esse dir no PATH.' + LineEnding;
end;

function FirstPackageMgr: string;
begin
  if CommandExists('brew') then
    Exit('brew');
  if CommandExists('apt-get') then
    Exit('apt');
  if CommandExists('dnf') then
    Exit('dnf');
  if CommandExists('pacman') then
    Exit('pacman');
  Result := '';
end;

function ScapContentResolved: string;
var
  P, Best: string;
  SR: TSearchRec;
begin
  Result := '';
  P := Trim(KpGetenv('KP_OSCAP_CONTENT'));
  if P = '' then
    P := DefaultSCAPContentDir;
  if DirectoryExists(P) then
  begin
    Best := '';
    if FindFirst(IncludeTrailingPathDelimiter(P) + '*-ds.xml', faAnyFile, SR) = 0 then
    begin
      repeat
        if (Best = '') or (SR.Name < Best) then
          Best := SR.Name;
      until FindNext(SR) <> 0;
      FindClose(SR);
    end;
    if Best <> '' then
      Result := IncludeTrailingPathDelimiter(P) + Best;
    Exit;
  end;
  if FileExists(P) then
    Result := P;
end;

function ScapPackageInstallWanted: Boolean;
begin
  Result := (Trim(KpGetenv('KP_OSCAP_CONTENT')) = '') and (ScapContentResolved = '');
end;

function AbsentPostureDetail(const Kind: TInstallKind; const BinName: string): string;
var
  Mgr: string;
begin
  Mgr := FirstPackageMgr;
  if Kind = ikGrype then
  begin
    if PosturePackage(ikGrype, Mgr) <> '' then
      Exit('ausente');
    if Mgr = '' then
      Exit('ausente; nenhum gerenciador; instale o binário da Anchore à mão, sem curl|sh');
    Exit('ausente; ' + Mgr + ' não tem pacote grype; instale o binário da Anchore à mão, sem curl|sh');
  end;
  if Kind = ikScapContent then
  begin
    if Mgr = 'apt' then
      Exit('conteúdo ausente; apt: ssg-base (derivada Debian: ssg-debderived)')
    else if Mgr = 'dnf' then
      Exit('conteúdo ausente; dnf: scap-security-guide')
    else if Mgr = 'brew' then
      Exit('conteúdo ausente; brew não tem conteúdo SCAP; instale à mão, sem curl|sh')
    else
      Exit('conteúdo ausente; instale à mão, sem curl|sh');
  end;
  if PosturePackage(Kind, Mgr) <> '' then
    Exit('ausente');
  Exit(BinName + ' ausente; ' + Mgr + ' não tem pacote; instale à mão, sem curl|sh');
end;

function ToolVersionLine(const Name: string): string;
var
  Exe, Combined: string;
  Code: Integer;
begin
  Result := '';
  Exe := Which(Name);
  if Exe = '' then
    Exit;
  if RunCapture(Exe, ['--version'], 4000, Combined, Code) and (Code = 0) then
    Result := Trim(FirstLine(Combined))
  else
    Result := Exe;
end;

procedure AppendHostPosture(var Sub: TKpCheckList; Enforce: Boolean);
var
  OscapVer, Content, Profile, DeclaredGap, GrypeVer, LynisVer: string;
  Declared: Boolean;
begin
  GrypeVer := ToolVersionLine('grype');
  if GrypeVer <> '' then
    AppendCheck(Sub, 'ok', 'grype', GrypeVer)
  else
    AppendCheck(Sub, 'info', 'grype', AbsentPostureDetail(ikGrype, 'grype'));
  if KpGetenv('KP_HOST_POSTURE') <> '1' then
  begin
    AppendCheck(Sub, 'info', 'host-posture',
      'oscap e lynis auditam este host, nao o repositorio; KP_HOST_POSTURE=1 liga o plano e o --install-missing');
    Exit;
  end;
  OscapVer := ToolVersionLine('oscap');
  Content := ScapContentResolved;
  Profile := Trim(KpGetenv('KP_OSCAP_PROFILE'));
  Declared := (Profile <> '') or (Trim(KpGetenv('KP_OSCAP_CONTENT')) <> '');
  if OscapVer <> '' then
    AppendCheck(Sub, 'ok', 'oscap', OscapVer)
  else
    AppendCheck(Sub, 'info', 'oscap', AbsentPostureDetail(ikOscap, 'oscap'));
  if Content <> '' then
    AppendCheck(Sub, 'ok', 'oscap-content', Content)
  else
    AppendCheck(Sub, 'info', 'oscap-content', AbsentPostureDetail(ikScapContent, 'oscap'));
  LynisVer := ToolVersionLine('lynis');
  if LynisVer <> '' then
    AppendCheck(Sub, 'ok', 'lynis', LynisVer)
  else
    AppendCheck(Sub, 'info', 'lynis', AbsentPostureDetail(ikLynis, 'lynis'));
  if not Declared then
    Exit;
  DeclaredGap := '';
  if OscapVer = '' then
    DeclaredGap := 'binário oscap ausente';
  if Content = '' then
  begin
    if DeclaredGap <> '' then
      DeclaredGap := DeclaredGap + '; ';
    DeclaredGap := DeclaredGap + 'conteúdo SCAP ausente';
  end;
  if Profile = '' then
  begin
    if DeclaredGap <> '' then
      DeclaredGap := DeclaredGap + '; ';
    DeclaredGap := DeclaredGap + 'KP_OSCAP_PROFILE ausente';
  end;
  if DeclaredGap = '' then
    Exit;
  if Enforce then
    AppendCheck(Sub, 'fail', 'oscap-declared', 'declarado e incompleto: ' + DeclaredGap)
  else
    AppendCheck(Sub, 'info', 'oscap-declared', 'declarado e incompleto: ' + DeclaredGap);
end;

function KpSameFile(const A, B: string): Boolean;
{$IFDEF UNIX}
var
  SA, SB: stat;
{$ENDIF}
begin
  Result := ExpandFileName(A) = ExpandFileName(B);
{$IFDEF UNIX}
  if not Result then
    Result := (FpStat(A, SA) = 0) and (FpStat(B, SB) = 0) and (SA.st_dev = SB.st_dev) and
      (SA.st_ino = SB.st_ino);
{$ENDIF}
end;

end.
