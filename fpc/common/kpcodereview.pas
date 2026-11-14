unit kpcodereview;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  ExitCRFail = 1;
  ExitCRUsage = 2;

type
  TCodeReviewOptions = record
    Help, UsageError: Boolean;
    UsageMsg, IssueNumber, IssueRepo, Target: string;
  end;
  TCodeReviewArgv = array of string;

function ParseCodeReviewArgs(const Args: array of string): TCodeReviewOptions;
procedure CollectCodeReviewFiles(const Target: string;
  PythonFiles, ShellFiles, Unassigned: TStringList);
{ Regular files the stage-1 walk would see. Skips the same directory names,
  and does not follow symlinks. Appends absolute paths. }
procedure CollectReviewTargetFiles(const Target: string; Files: TStringList);
{ Parses review-skip-dirs.json text into Dirs. Unreadable JSON clears Dirs,
  leaves the built-in names, and sets Warning for one stderr line. }
procedure LoadReviewSkipDirNames(const JsonText: string; Dirs: TStringList; out Warning: string);
function FormatCodeReviewFileList(const Files: TStringList): string;
function CodeReviewRuffArgs(const Target: string; const PythonFiles: TStringList): TCodeReviewArgv;
{ Copies ruff.toml, .ruff.toml, or a pyproject.toml whose table starts with
  [tool.ruff (not [tool.ruffish]) from a hex commit into a private temp dir.
  The working tree is not read. A symbolic ref is refused. False and an empty
  TempDir means the base has no ruff config. }
function PyprojectHasRuffTable(const Text: string): Boolean;
function MaterializeTrustedRuffConfig(const Repo, Ref: string;
  out ConfigPath, TempDir: string): Boolean;
function MaterializeTrustedReviewConfig(const Repo, Ref: string;
  out BanditIni, ShellcheckRC, TempDir: string): Boolean;
{ Empty bandit ini when trust is on and there is no base ref. }
function MaterializeEmptyReviewConfig(out BanditIni, TempDir: string): Boolean;
{ Gitleaks -c/-i and semgrep excludes from a hex commit. SemgrepExcludes is
  one pattern per line. SemgrepNegation is true when the base ignore has a
  '!' line. False leaves the out paths empty. }
function MaterializeTrustedSecretConfig(const Repo, Ref: string;
  out GitleaksConfig, GitleaksIgnore, SemgrepExcludes, TempDir: string;
  out SemgrepNegation: Boolean): Boolean;
{ Copies Base and, when secret trust is on, inserts the semgrep isolation
  flag and one --exclude per base pattern before the last argument. }
function SemgrepArgsWithTrust(const Base: array of string): TCodeReviewArgv;
function ShellcheckTrustFlags: TCodeReviewArgv;
function FindShellcheckArgv(const Target: string): TCodeReviewArgv;
function BanditTrustFlags: TCodeReviewArgv;
procedure PrependArgv(var Args: TCodeReviewArgv; const Prefix: TCodeReviewArgv);
function CodeReviewBanditExtraArgs(const PythonFiles: TStringList): TCodeReviewArgv;
function CodeReviewShellShebangArgs(const ShellFiles: TStringList): TCodeReviewArgv;
function ArgSafePath(const Target: string): string;
function FindNearestCargoManifest(const Target: string): string;
function HasExt(const Target, Ext: string): Boolean;
function SemgrepReportedError(const Combined: string): Boolean;
function RunCodeReview(const Args: array of string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;

implementation

uses
  fpjson, jsonparser, kpcommon, kpsecuretemp, RegExpr
  {$IFDEF UNIX}, BaseUnix{$ENDIF};

var
  SkipDirs: TStringList;
  SkipDirsLoaded: Boolean;

function PathBaseNameHasControlChar(const Path: string): Boolean;
var
  Name: string;
  i: Integer;
  C: Char;
begin
  Name := ExtractFileName(Path);
  for i := 1 to Length(Name) do
  begin
    C := Name[i];
    if (Ord(C) < 32) or (Ord(C) = 127) then
      Exit(True);
  end;
  Result := False;
end;

function EnvInt(const Name: string; DefaultV: Integer): Integer;
var
  S: string;
begin
  S := KpGetenv(Name);
  if S = '' then
    Exit(DefaultV);
  Result := StrToIntDef(S, DefaultV);
end;

function ParseCodeReviewArgs(const Args: array of string): TCodeReviewOptions;
var
  i: Integer;
  A: string;
begin
  Result.Help := False;
  Result.UsageError := False;
  Result.UsageMsg := '';
  Result.IssueNumber := '';
  Result.IssueRepo := '';
  Result.Target := '';
  i := 0;
  while i <= High(Args) do
  begin
    A := Args[i];
    if (A = '--help') or (A = '-h') then
    begin
      Result.Help := True;
      Exit;
    end
    else if A = '--issue' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.UsageMsg := 'kp-code-review: --issue exige um número' + LineEnding;
        Exit;
      end;
      Result.IssueNumber := Args[i + 1];
      Inc(i, 2);
    end
    else if A = '--repo' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.UsageMsg := 'kp-code-review: --repo exige OWNER/REPO' + LineEnding;
        Exit;
      end;
      Result.IssueRepo := Args[i + 1];
      Inc(i, 2);
    end
    else if A = '--' then
    begin
      Inc(i);
      if (i <> High(Args)) or (Result.Target <> '') then
      begin
        Result.UsageError := True;
        Result.UsageMsg := 'kp-code-review: informe exatamente um alvo' + LineEnding;
        Exit;
      end;
      Result.Target := Args[i];
      Inc(i);
    end
    else if (Length(A) > 0) and (A[1] = '-') then
    begin
      Result.UsageError := True;
      Result.UsageMsg := 'kp-code-review: opção desconhecida: ' + A + LineEnding;
      Exit;
    end
    else
    begin
      if Result.Target <> '' then
      begin
        Result.UsageError := True;
        Result.UsageMsg := 'kp-code-review: informe exatamente um alvo' + LineEnding;
        Exit;
      end;
      Result.Target := A;
      Inc(i);
    end;
  end;
end;

function ArgSafePath(const Target: string): string;
begin
  { Absolute paths never start with '-', so find/ruff/bandit argv cannot
    mis-read a dash-prefixed relative target as an option (issue #276). }
  Result := ExpandFileName(Target);
end;

function HasExt(const Target, Ext: string): Boolean;
var
  Combined: string;
  Code: Integer;
begin
  if FileExists(Target) and not DirectoryExists(Target) then
    Exit(LowerCase(ExtractFileExt(Target)) = '.' + LowerCase(Ext));
  Result := RunCaptureWhich('find', [ArgSafePath(Target), '-type', 'f', '-name', '*.' + Ext,
    '-print', '-quit'], 15000, Combined, Code) and (Trim(Combined) <> '');
end;

function FirstLineOf(const Path: string): string;
var
  SL: TStringList;
begin
  Result := '';
  SL := TStringList.Create;
  try
    try
      SL.LoadFromFile(Path);
      if SL.Count > 0 then
        Result := SL[0];
    except
    end;
  finally
    SL.Free;
  end;
end;

function HasShebang(const Target, Pattern: string): Boolean;
var
  Re: TRegExpr;
  Combined: string;
  Code: Integer;
begin
  Re := TRegExpr.Create;
  try
    Re.Expression := Pattern;
    if FileExists(Target) and not DirectoryExists(Target) then
      Exit(Re.Exec(FirstLineOf(Target)));
    if not RunCaptureWhich('find', [ArgSafePath(Target), '-maxdepth', '5', '-type', 'f', '-perm', '-u+x',
      '-exec', 'sh', '-c', 'for file do head -n1 "$file" 2>/dev/null; done', 'sh', '{}', '+'],
      20000, Combined, Code) then
      Exit(False);
    Result := Re.Exec(Combined);
  finally
    Re.Free;
  end;
end;

{ First line only, and only the first 256 bytes. A NUL means the file is not a
  script. This reads the file; it does not spawn it. }
function ReadShebangLine(const Path: string): string;
const
  MaxBytes = 256;
var
  F: TFileStream;
  Buf: array[0..MaxBytes - 1] of Byte;
  N, i: Integer;
begin
  Result := '';
  try
    F := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  except
    Exit;
  end;
  try
    N := F.Read(Buf, MaxBytes);
  finally
    F.Free;
  end;
  for i := 0 to N - 1 do
  begin
    if Buf[i] = 0 then
    begin
      Result := '';
      Exit;
    end;
    if (Buf[i] = 10) or (Buf[i] = 13) then
      Break;
    Result := Result + Chr(Buf[i]);
  end;
end;

function NextShebangTok(var Rest: string): string;
begin
  while (Rest <> '') and (Rest[1] <= ' ') do
    Delete(Rest, 1, 1);
  Result := '';
  while (Rest <> '') and (Rest[1] > ' ') do
  begin
    Result := Result + Rest[1];
    Delete(Rest, 1, 1);
  end;
end;

{ Interpreter basename of a shebang: bash/sh/dash or python/python2/python3,
  including `/usr/bin/env [-S] name`. Anything else is empty. }
function ShebangLang(const Line: string): string;
var
  Rest, Tok: string;
begin
  Result := '';
  Rest := Trim(Line);
  if Copy(Rest, 1, 2) <> '#!' then
    Exit;
  Delete(Rest, 1, 2);
  Tok := NextShebangTok(Rest);
  if Tok = '' then
    Exit;
  if ExtractFileName(Tok) = 'env' then
  begin
    repeat
      Tok := NextShebangTok(Rest);
    until (Tok = '') or (Copy(Tok, 1, 1) <> '-');
  end;
  Tok := ExtractFileName(Tok);
  if (Tok = 'bash') or (Tok = 'sh') or (Tok = 'dash') then
    Exit('shell');
  if (Tok = 'python') or (Tok = 'python2') or (Tok = 'python3') then
    Exit('python');
end;

function UnixExecutable(const Path: string): Boolean;
{$IFDEF UNIX}
var
  Info: Stat;
{$ENDIF}
begin
  Result := False;
  {$IFDEF UNIX}
  if fpLstat(PChar(Path), Info) <> 0 then
    Exit;
  if fpS_ISLNK(Info.st_mode) or not fpS_ISREG(Info.st_mode) then
    Exit;
  Result := (Info.st_mode and (S_IXUSR or S_IXGRP or S_IXOTH)) <> 0;
  {$ENDIF}
end;

function UnixIsSymlink(const Path: string): Boolean;
{$IFDEF UNIX}
var
  Info: Stat;
{$ENDIF}
begin
  Result := False;
  {$IFDEF UNIX}
  if fpLstat(PChar(Path), Info) <> 0 then
    Exit;
  Result := fpS_ISLNK(Info.st_mode);
  {$ENDIF}
end;

function ReportPath(const S: string): string;
var
  i: Integer;
  C: Char;
begin
  Result := '';
  for i := 1 to Length(S) do
  begin
    C := S[i];
    if (C < ' ') or (C = #127) or (C = '`') then
      Result := Result + '?'
    else
      Result := Result + C;
  end;
end;

function FormatCodeReviewFileList(const Files: TStringList): string;
var
  i: Integer;
begin
  Result := 'arquivos:' + LineEnding;
  if (Files = nil) or (Files.Count = 0) then
    Exit;
  for i := 0 to Files.Count - 1 do
    Result := Result + '- ' + ReportPath(Files[i]) + LineEnding;
end;

procedure ConsiderReviewFile(const Path: string; Explicit: Boolean;
  PythonFiles, ShellFiles, Unassigned: TStringList);
var
  Ext, Lang: string;
begin
  Ext := LowerCase(ExtractFileExt(Path));
  if Ext = '.py' then
    PythonFiles.Add(Path)
  else if (Ext = '.sh') or (Ext = '.bash') then
    ShellFiles.Add(Path)
  else if Ext = '' then
  begin
    if not Explicit and not UnixExecutable(Path) then
      Exit;
    Lang := ShebangLang(ReadShebangLine(Path));
    if Lang = 'python' then
      PythonFiles.Add(Path)
    else if Lang = 'shell' then
      ShellFiles.Add(Path)
    else if Explicit or UnixExecutable(Path) then
      Unassigned.Add(Path);
  end;
end;

procedure LoadReviewSkipDirNames(const JsonText: string; Dirs: TStringList; out Warning: string);
var
  Data: TJSONData;
  Arr: TJSONArray;
  i: Integer;
begin
  Warning := '';
  Dirs.Clear;
  try
    Data := GetJSON(JsonText);
    try
      if (Data is TJSONObject) and (TJSONObject(Data).Find('dirs') is TJSONArray) then
      begin
        Arr := TJSONArray(TJSONObject(Data).Find('dirs'));
        for i := 0 to Arr.Count - 1 do
          Dirs.Add(Arr.Items[i].AsString);
      end;
    finally
      Data.Free;
    end;
  except
    on Exception do
    begin
      Dirs.Clear;
      Dirs.Add('.git');
      Dirs.Add('node_modules');
      Warning := 'kp-code-review: review-skip-dirs.json ilegível; usando .git e node_modules';
    end;
  end;
end;

function ReviewDirSkipped(const Name: string): Boolean;
var
  Root, Path, Warning: string;
  SL: TStringList;
begin
  if (Name = '.') or (Name = '..') then
    Exit(True);
  if not SkipDirsLoaded then
  begin
    SkipDirsLoaded := True;
    SkipDirs := TStringList.Create;
    SkipDirs.Sorted := True;
    SkipDirs.Duplicates := dupIgnore;
    Root := ResolveRepoRoot(ParamStr(0));
    Path := IncludeTrailingPathDelimiter(Root) + 'templates' + DirectorySeparator +
      'kp-review-tier0' + DirectorySeparator + 'review-skip-dirs.json';
    if FileExists(Path) then
    begin
      SL := TStringList.Create;
      try
        SL.LoadFromFile(Path);
        LoadReviewSkipDirNames(SL.Text, SkipDirs, Warning);
        if Warning <> '' then
          WriteLn(ErrOutput, Warning);
      finally
        SL.Free;
      end;
    end;
    if SkipDirs.IndexOf('.git') < 0 then
      SkipDirs.Add('.git');
  end;
  Result := SkipDirs.IndexOf(Name) >= 0;
end;

procedure WalkReviewDir(const Dir: string; PythonFiles, ShellFiles, Unassigned, AllFiles: TStringList);

  procedure Scan(const Pattern: string);
  var
    Info: TSearchRec;
    Full: string;
  begin
    if FindFirst(IncludeTrailingPathDelimiter(Dir) + Pattern, faAnyFile, Info) <> 0 then
      Exit;
    try
      repeat
        if ReviewDirSkipped(Info.Name) then
          Continue;
        Full := IncludeTrailingPathDelimiter(Dir) + Info.Name;
        if UnixIsSymlink(Full) then
          Continue;
        if (Info.Attr and faDirectory) <> 0 then
          WalkReviewDir(Full, PythonFiles, ShellFiles, Unassigned, AllFiles)
        else
        begin
          if AllFiles <> nil then
            AllFiles.Add(Full);
          ConsiderReviewFile(Full, False, PythonFiles, ShellFiles, Unassigned);
        end;
      until FindNext(Info) <> 0;
    finally
      FindClose(Info);
    end;
  end;

begin
  { On Unix, FindFirst('*') already returns dot entries. A second Scan('.*')
    walks .github and .cursor twice and lists their scripts twice. }
  Scan('*');
end;

procedure CollectCodeReviewFiles(const Target: string;
  PythonFiles, ShellFiles, Unassigned: TStringList);
begin
  if UnixIsSymlink(Target) then
    Exit;
  if DirectoryExists(Target) then
    WalkReviewDir(Target, PythonFiles, ShellFiles, Unassigned, nil)
  else if FileExists(Target) then
    ConsiderReviewFile(Target, True, PythonFiles, ShellFiles, Unassigned);
  PythonFiles.Sort;
  ShellFiles.Sort;
  Unassigned.Sort;
end;

procedure CollectReviewTargetFiles(const Target: string; Files: TStringList);
var
  PythonFiles, ShellFiles, Unassigned: TStringList;
begin
  if (Files = nil) or (Target = '') or UnixIsSymlink(Target) then
    Exit;
  if DirectoryExists(Target) then
  begin
    PythonFiles := TStringList.Create;
    ShellFiles := TStringList.Create;
    Unassigned := TStringList.Create;
    try
      WalkReviewDir(Target, PythonFiles, ShellFiles, Unassigned, Files);
    finally
      PythonFiles.Free;
      ShellFiles.Free;
      Unassigned.Free;
    end;
  end
  else if FileExists(Target) then
    Files.Add(Target);
end;

function FilterNoExt(const Files: TStringList): TStringList;
var
  i: Integer;
begin
  Result := TStringList.Create;
  if Files = nil then
    Exit;
  for i := 0 to Files.Count - 1 do
    if ExtractFileExt(Files[i]) = '' then
      Result.Add(Files[i]);
end;

procedure WriteConfigFile(const Path, Body: string);
var
  F: TextFile;
begin
  AssignFile(F, Path);
  Rewrite(F);
  try
    Write(F, Body);
  finally
    CloseFile(F);
  end;
end;

function IsHexCommit(const Ref: string): Boolean;
var
  i: Integer;
  c: Char;
begin
  Result := (Length(Ref) = 40) or (Length(Ref) = 64);
  if not Result then
    Exit;
  for i := 1 to Length(Ref) do
  begin
    c := Ref[i];
    if not (c in ['0'..'9', 'a'..'f', 'A'..'F']) then
      Exit(False);
  end;
end;

function PyprojectHasRuffTable(const Text: string): Boolean;
var
  Lines: TStringList;
  i: Integer;
  Line: string;
begin
  Result := False;
  Lines := TStringList.Create;
  try
    Lines.Text := Text;
    for i := 0 to Lines.Count - 1 do
    begin
      Line := Trim(Lines[i]);
      if Copy(Line, 1, Length('[tool.ruffish')) = '[tool.ruffish' then
        Continue;
      if Copy(Line, 1, Length('[tool.ruff')) = '[tool.ruff' then
        Exit(True);
    end;
  finally
    Lines.Free;
  end;
end;

function MaterializeTrustedRuffConfig(const Repo, Ref: string;
  out ConfigPath, TempDir: string): Boolean;
const
  Names: array[0..2] of string = ('ruff.toml', '.ruff.toml', 'pyproject.toml');
var
  i, Code: Integer;
  Err, Out, DestName, Spec, Sha: string;
begin
  ConfigPath := '';
  TempDir := '';
  Result := False;
  Sha := Trim(Ref);
  if (Trim(Repo) = '') or (Sha = '') or (not IsHexCommit(Sha)) then
    Exit;
  if not MakePrivateTempDir('kp-ruff-config-', TempDir, Err) then
  begin
    TempDir := '';
    Exit;
  end;
  for i := 0 to High(Names) do
  begin
    Spec := Sha + ':' + Names[i];
    if not RunCapture('git', ['-C', Repo, 'show', Spec], 20000, Out, Code) or
      (Code <> 0) or (Trim(Out) = '') then
      Continue;
    if (Names[i] = 'pyproject.toml') and (not PyprojectHasRuffTable(Out)) then
      Continue;
    if Names[i] = 'pyproject.toml' then
      DestName := 'pyproject.toml'
    else
      DestName := 'ruff.toml';
    ConfigPath := IncludeTrailingPathDelimiter(TempDir) + DestName;
    WriteConfigFile(ConfigPath, Out);
    Result := True;
    Exit;
  end;
  RemovePrivateTempDir(TempDir);
  TempDir := '';
end;

function MaterializeTrustedReviewConfig(const Repo, Ref: string;
  out BanditIni, ShellcheckRC, TempDir: string): Boolean;
var
  Code: Integer;
  Err, Out, Sha, IniPath, RCPath: string;
begin
  BanditIni := '';
  ShellcheckRC := '';
  TempDir := '';
  Result := False;
  Sha := Trim(Ref);
  if (Trim(Repo) = '') or (not IsHexCommit(Sha)) then
    Exit;
  if not MakePrivateTempDir('kp-review-config-', TempDir, Err) then
    Exit;
  IniPath := IncludeTrailingPathDelimiter(TempDir) + 'bandit.ini';
  if RunCapture('git', ['-C', Repo, 'show', Sha + ':.bandit'], 20000, Out, Code) and
    (Code = 0) and (Out <> '') then
    WriteConfigFile(IniPath, Out)
  else
    WriteConfigFile(IniPath, '[bandit]' + LineEnding);
  BanditIni := IniPath;
  if RunCapture('git', ['-C', Repo, 'show', Sha + ':.shellcheckrc'], 20000, Out, Code) and
    (Code = 0) and (Out <> '') then
  begin
    RCPath := IncludeTrailingPathDelimiter(TempDir) + '.shellcheckrc';
    WriteConfigFile(RCPath, Out);
    ShellcheckRC := RCPath;
  end;
  Result := True;
end;

function MaterializeEmptyReviewConfig(out BanditIni, TempDir: string): Boolean;
var
  Err, IniPath: string;
begin
  BanditIni := '';
  TempDir := '';
  Result := False;
  if not MakePrivateTempDir('kp-review-config-', TempDir, Err) then
    Exit;
  IniPath := IncludeTrailingPathDelimiter(TempDir) + 'bandit.ini';
  WriteConfigFile(IniPath, '[bandit]' + LineEnding);
  BanditIni := IniPath;
  Result := True;
end;

function SemgrepExcludeText(const Text: string; out Negation: Boolean): string;
var
  Lines: TStringList;
  i: Integer;
  Line, Kept: string;
begin
  Negation := False;
  Kept := '';
  Lines := TStringList.Create;
  try
    Lines.Text := Text;
    for i := 0 to Lines.Count - 1 do
    begin
      Line := Trim(Lines[i]);
      if (Line = '') or (Copy(Line, 1, 1) = '#') or
        (Copy(Line, 1, 8) = ':include') then
        Continue;
      if Copy(Line, 1, 1) = '!' then
      begin
        Negation := True;
        Continue;
      end;
      if Kept <> '' then
        Kept := Kept + LineEnding;
      Kept := Kept + Line;
    end;
  finally
    Lines.Free;
  end;
  Result := Kept;
end;

procedure SaveClearEnv(const Names: array of string; Saved: TStringList);
var
  i: Integer;
begin
  Saved.Clear;
  for i := 0 to High(Names) do
  begin
    Saved.Add(Names[i] + '=' + KpGetenv(Names[i]));
    KpSetEnv(Names[i], '');
  end;
end;

procedure RestoreEnv(Saved: TStringList);
var
  i: Integer;
begin
  for i := 0 to Saved.Count - 1 do
    KpSetEnv(Saved.Names[i], Saved.ValueFromIndex[i]);
end;

function GitShowAtRef(const Repo, Sha, Rel: string; out Body: string;
  out Missing: Boolean): Boolean;
var
  Code: Integer;
  Saved: TStringList;
begin
  Body := '';
  Missing := False;
  Result := False;
  Saved := TStringList.Create;
  try
    SaveClearEnv(['GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_COMMON_DIR',
      'GIT_OBJECT_DIRECTORY'], Saved);
    RunCapture('git', ['-C', Repo, 'show', Sha + ':' + Rel], 20000, Body, Code);
  finally
    RestoreEnv(Saved);
    Saved.Free;
  end;
  if Code = 0 then
    Exit(True);
  { git show exits 128 when the path is not in that commit. }
  if Code = 128 then
  begin
    Body := '';
    Missing := True;
    Exit(True);
  end;
end;

function MaterializeTrustedSecretConfig(const Repo, Ref: string;
  out GitleaksConfig, GitleaksIgnore, SemgrepExcludes, TempDir: string;
  out SemgrepNegation: Boolean): Boolean;
const
  ExtendDefault = 'title = "kp-base"' + LineEnding + '[extend]' + LineEnding +
    'useDefault = true' + LineEnding;
var
  Err, Out, Sha, CfgPath, IgnPath, Body: string;
  Missing: Boolean;
begin
  GitleaksConfig := '';
  GitleaksIgnore := '';
  SemgrepExcludes := '';
  TempDir := '';
  SemgrepNegation := False;
  Result := False;
  Sha := Trim(Ref);
  if (Trim(Repo) = '') or (not IsHexCommit(Sha)) then
    Exit;
  if not MakePrivateTempDir('kp-secret-config-', TempDir, Err) then
    Exit;
  if not GitShowAtRef(Repo, Sha, '.gitleaks.toml', Out, Missing) then
  begin
    RemovePrivateTempDir(TempDir);
    TempDir := '';
    Exit;
  end;
  if (not Missing) and (Trim(Out) <> '') then
    Body := Out
  else
    Body := ExtendDefault;
  CfgPath := IncludeTrailingPathDelimiter(TempDir) + 'gitleaks.toml';
  if not WritePrivateFileExclusive(CfgPath, Body, Err) then
  begin
    RemovePrivateTempDir(TempDir);
    TempDir := '';
    Exit;
  end;
  GitleaksConfig := CfgPath;
  if not GitShowAtRef(Repo, Sha, '.gitleaksignore', Out, Missing) then
  begin
    RemovePrivateTempDir(TempDir);
    TempDir := '';
    GitleaksConfig := '';
    Exit;
  end;
  if Missing then
    Body := ''
  else
    Body := Out;
  IgnPath := IncludeTrailingPathDelimiter(TempDir) + 'gitleaksignore';
  if not WritePrivateFileExclusive(IgnPath, Body, Err) then
  begin
    RemovePrivateTempDir(TempDir);
    TempDir := '';
    GitleaksConfig := '';
    Exit;
  end;
  GitleaksIgnore := IgnPath;
  if not GitShowAtRef(Repo, Sha, '.semgrepignore', Out, Missing) then
  begin
    RemovePrivateTempDir(TempDir);
    TempDir := '';
    GitleaksConfig := '';
    GitleaksIgnore := '';
    Exit;
  end;
  if not Missing then
    SemgrepExcludes := SemgrepExcludeText(Out, SemgrepNegation);
  Result := True;
end;

function ShellcheckTrustFlags: TCodeReviewArgv;
var
  RC: string;
begin
  Result := nil;
  if KpGetenv('KP_CODE_REVIEW_SHELLCHECK_TRUST') <> '1' then
    Exit;
  RC := Trim(KpGetenv('KP_CODE_REVIEW_SHELLCHECK_RC'));
  SetLength(Result, 1);
  if RC <> '' then
    Result[0] := '--rcfile=' + RC
  else
    Result[0] := '--norc';
end;

function FindShellcheckArgv(const Target: string): TCodeReviewArgv;
var
  Flags: TCodeReviewArgv;
  i: Integer;
begin
  Flags := ShellcheckTrustFlags;
  SetLength(Result, 14 + Length(Flags));
  Result[0] := Target;
  Result[1] := '(';
  Result[2] := '-name';
  Result[3] := '*.sh';
  Result[4] := '-o';
  Result[5] := '-name';
  Result[6] := '*.bash';
  Result[7] := ')';
  Result[8] := '-type';
  Result[9] := 'f';
  Result[10] := '-exec';
  Result[11] := 'shellcheck';
  for i := 0 to High(Flags) do
    Result[12 + i] := Flags[i];
  Result[12 + Length(Flags)] := '{}';
  Result[13 + Length(Flags)] := '+';
end;

function BanditTrustFlags: TCodeReviewArgv;
var
  Ini: string;
begin
  Result := nil;
  if KpGetenv('KP_CODE_REVIEW_BANDIT_TRUST') <> '1' then
    Exit;
  Ini := Trim(KpGetenv('KP_CODE_REVIEW_BANDIT_INI'));
  { Empty with trust on is not "run bandit and let it read the tree".
    RunCodeReview skips the tool in that case. }
  if Ini = '' then
    Exit;
  SetLength(Result, 2);
  Result[0] := '--ini';
  Result[1] := Ini;
end;

procedure PrependArgv(var Args: TCodeReviewArgv; const Prefix: TCodeReviewArgv);
var
  n, i: Integer;
  Saved: TCodeReviewArgv;
begin
  if Length(Prefix) = 0 then
    Exit;
  n := Length(Args);
  SetLength(Saved, n);
  for i := 0 to n - 1 do
    Saved[i] := Args[i];
  SetLength(Args, n + Length(Prefix));
  for i := 0 to High(Prefix) do
    Args[i] := Prefix[i];
  for i := 0 to n - 1 do
    Args[Length(Prefix) + i] := Saved[i];
end;

function CodeReviewRuffArgs(const Target: string; const PythonFiles: TStringList): TCodeReviewArgv;
var
  Extra: TStringList;
  i, n, At: Integer;
  Trusted: string;
  Isolate: Boolean;
begin
  Result := nil;
  Trusted := Trim(KpGetenv('KP_CODE_REVIEW_RUFF_CONFIG'));
  { Set by kp-review-phased when a base ref is known. A local scan leaves it
    unset and ruff may still discover the working tree. }
  Isolate := (KpGetenv('KP_CODE_REVIEW_RUFF_TRUST') = '1') or (Trusted <> '');
  Extra := FilterNoExt(PythonFiles);
  try
    n := 2;
    { ruff 0.16.10 exits 2 if --isolated and --config appear together.
      A trusted file replaces discovery. --isolated is only the fallback
      when the base ref has no ruff config. }
    if Trusted <> '' then
      Inc(n, 2)
    else if Isolate then
      Inc(n);
    if DirectoryExists(Target) then
      n := n + Extra.Count;
    SetLength(Result, n);
    At := 0;
    Result[At] := 'check';
    Inc(At);
    if Trusted <> '' then
    begin
      Result[At] := '--config';
      Inc(At);
      Result[At] := Trusted;
      Inc(At);
    end
    else if Isolate then
    begin
      Result[At] := '--isolated';
      Inc(At);
    end;
    Result[At] := Target;
    Inc(At);
    if DirectoryExists(Target) then
      for i := 0 to Extra.Count - 1 do
      begin
        Result[At] := Extra[i];
        Inc(At);
      end;
  finally
    Extra.Free;
  end;
end;

function CodeReviewBanditExtraArgs(const PythonFiles: TStringList): TCodeReviewArgv;
var
  Extra: TStringList;
  i: Integer;
begin
  Result := nil;
  Extra := FilterNoExt(PythonFiles);
  try
    if Extra.Count = 0 then
    begin
      SetLength(Result, 0);
      Exit;
    end;
    SetLength(Result, 1 + Extra.Count);
    Result[0] := '-q';
    for i := 0 to Extra.Count - 1 do
      Result[1 + i] := Extra[i];
  finally
    Extra.Free;
  end;
end;

function CodeReviewShellShebangArgs(const ShellFiles: TStringList): TCodeReviewArgv;
var
  Extra: TStringList;
  i: Integer;
begin
  Result := nil;
  Extra := FilterNoExt(ShellFiles);
  try
    SetLength(Result, Extra.Count);
    for i := 0 to Extra.Count - 1 do
      Result[i] := Extra[i];
  finally
    Extra.Free;
  end;
end;

function ListHasExt(const Files: TStringList): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to Files.Count - 1 do
    if ExtractFileExt(Files[i]) <> '' then
      Exit(True);
end;

function IsPython(const Target: string): Boolean;
begin
  if FileExists(Target) and not DirectoryExists(Target) then
    Exit((LowerCase(ExtractFileExt(Target)) = '.py') or
      ((ExtractFileExt(Target) = '') and (ShebangLang(ReadShebangLine(Target)) = 'python')));
  Result := HasExt(Target, 'py');
end;

function IsPwsh(const Target: string): Boolean;
begin
  Result := HasExt(Target, 'ps1') or HasExt(Target, 'psm1') or HasExt(Target, 'psd1') or
    HasShebang(Target, '^#!.*pwsh');
end;

function IsRust(const Target: string): Boolean;
begin
  Result := HasExt(Target, 'rs');
end;

function FindNearestCargoManifest(const Target: string): string;
var
  Dir: string;
begin
  Result := '';
  if FileExists(Target) and not DirectoryExists(Target) then
    Dir := ExpandFileName(ExtractFileDir(Target))
  else
    Dir := ExpandFileName(Target);
  while Dir <> '/' do
  begin
    if FileExists(IncludeTrailingPathDelimiter(Dir) + 'Cargo.toml') then
      Exit(IncludeTrailingPathDelimiter(Dir) + 'Cargo.toml');
    Dir := ExpandFileName(IncludeTrailingPathDelimiter(Dir) + '..');
    if Length(Dir) <= 1 then
      Break;
  end;
end;

procedure AppendNL(var S: string);
begin
  S := S + LineEnding;
end;

{ Second invocation. Stdout is the JSON document for the manifest. It is not
  appended to the human report. }
procedure SaveScannerJsonStdout(const Exe: string; const Args: array of string;
  TimeoutS: Integer; const Dest: string);
var
  StdOut, StdErr: string;
  Code: Integer;
  SL: TStringList;
begin
  if (Dest = '') or (Exe = '') then
    Exit;
  RunCaptureStreams(Exe, Args, TimeoutS * 1000, StdOut, StdErr, Code);
  if Trim(StdOut) = '' then
    Exit;
  SL := TStringList.Create;
  try
    SL.Text := StdOut;
    SL.SaveToFile(Dest);
  finally
    SL.Free;
  end;
end;

const
  SemgrepErrorPrefix = '[ERROR]';
  SemgrepTracebackPrefix = 'Traceback (most recent call last):';

function SemgrepExecErrorLineAnchored(const Combined: string): Boolean;
begin
  if Combined = '' then
    Exit(False);
  if Copy(Combined, 1, Length(SemgrepErrorPrefix)) = SemgrepErrorPrefix then
    Exit(True);
  if Copy(Combined, 1, Length(SemgrepTracebackPrefix)) = SemgrepTracebackPrefix then
    Exit(True);
  Result :=
    (Pos(#10 + SemgrepErrorPrefix, Combined) > 0) or
    (Pos(#13 + SemgrepErrorPrefix, Combined) > 0) or
    (Pos(#10 + SemgrepTracebackPrefix, Combined) > 0) or
    (Pos(#13 + SemgrepTracebackPrefix, Combined) > 0);
end;

{ #216/#279: semgrep config errors start with [ERROR]; Python crashes start a line with
  Traceback (most recent call last):. A finding may quote those substrings mid-line. }
function SemgrepReportedError(const Combined: string): Boolean;
begin
  Result := SemgrepExecErrorLineAnchored(Combined);
end;

procedure RunSemgrepSection(var TextOut: string; const Label_: string;
  TimeoutS: Integer; const Args: array of string);
var
  Combined, JsonOut: string;
  Code, ArgN: Integer;
  Exe: string;
  ExecFailed: Boolean;
  PrivDir, Err, PrevSettings, PrevLog, PrevVerCheck: string;
  HadSettings, HadLog, HadVerCheck, NeedPriv: Boolean;
  JsonArgs: TCodeReviewArgv;

  procedure RestoreSemgrepEnv;
  begin
    KpSetEnv('SEMGREP_SETTINGS_FILE', PrevSettings);
    KpSetEnv('SEMGREP_LOG_FILE', PrevLog);
    KpSetEnv('SEMGREP_ENABLE_VERSION_CHECK', PrevVerCheck);
  end;

begin
  { #216/#279: exit >= 2, a line-anchored [ERROR], or a Python traceback are
    scanner failures — not lint findings. }
  TextOut := TextOut + '--- ' + Label_ + ' ---' + LineEnding;
  Exe := Which('semgrep');
  if Exe = '' then
  begin
    TextOut := TextOut + '[!] semgrep não instalado — pulando' + LineEnding + LineEnding;
    Exit;
  end;
  PrevSettings := KpGetenv('SEMGREP_SETTINGS_FILE');
  PrevLog := KpGetenv('SEMGREP_LOG_FILE');
  PrevVerCheck := KpGetenv('SEMGREP_ENABLE_VERSION_CHECK');
  HadSettings := PrevSettings <> '';
  HadLog := PrevLog <> '';
  HadVerCheck := PrevVerCheck <> '';
  if not HadVerCheck then
    KpSetEnv('SEMGREP_ENABLE_VERSION_CHECK', '0');
  NeedPriv := (not HadSettings) or (not HadLog);
  PrivDir := '';
  if NeedPriv then
  begin
    if not MakePrivateTempDir('kp-semgrep-', PrivDir, Err) then
      TextOut := TextOut + '[i] kp-code-review: estado privado do semgrep indisponível: ' +
        Err + LineEnding
    else
    begin
      if not HadSettings then
        KpSetEnv('SEMGREP_SETTINGS_FILE',
          IncludeTrailingPathDelimiter(PrivDir) + 'settings.yml');
      if not HadLog then
        KpSetEnv('SEMGREP_LOG_FILE', IncludeTrailingPathDelimiter(PrivDir) + 'semgrep.log');
    end;
  end;
  try
    JsonOut := KpGetenv('KP_CODE_REVIEW_SEMGREP_JSON');
    if JsonOut <> '' then
    begin
      SetLength(JsonArgs, Length(Args) + 1);
      for ArgN := 0 to High(Args) do
        JsonArgs[ArgN] := Args[ArgN];
      JsonArgs[High(JsonArgs)] := '--json-output=' + JsonOut;
      RunCapture(Exe, JsonArgs, TimeoutS * 1000, Combined, Code);
    end
    else
      RunCapture(Exe, Args, TimeoutS * 1000, Combined, Code);
  finally
    RestoreSemgrepEnv;
    if PrivDir <> '' then
      RemovePrivateTempDir(PrivDir);
  end;
  ExecFailed := (Code >= 2) or SemgrepReportedError(Combined);
  TextOut := TextOut + Combined;
  if (Combined <> '') and (Combined[Length(Combined)] <> #10) then
    AppendNL(TextOut);
  if ExecFailed then
    TextOut := TextOut + '[!] semgrep: falhou — erro de execução (exit ' +
      IntToStr(Code) + '), não é achado de lint' + LineEnding
  else if Code <> 0 then
    TextOut := TextOut + '[!] ' + Label_ +
      ': exit != 0 (achado real de lint, ou timeout ' + IntToStr(TimeoutS) +
      's — ver saída acima)' + LineEnding;
  AppendNL(TextOut);
end;

procedure RunSection(var TextOut: string; const Label_, Bin: string;
  TimeoutS: Integer; const Args: array of string; Files: TStringList = nil);
var
  Combined: string;
  Code: Integer;
  Exe: string;
begin
  TextOut := TextOut + '--- ' + Label_ + ' ---' + LineEnding;
  if Files <> nil then
    TextOut := TextOut + FormatCodeReviewFileList(Files);
  Exe := Which(Bin);
  if Exe = '' then
  begin
    TextOut := TextOut + '[!] ' + Bin + ' não instalado — pulando' + LineEnding + LineEnding;
    Exit;
  end;
  if not RunCapture(Exe, Args, TimeoutS * 1000, Combined, Code) or (Code <> 0) then
  begin
    TextOut := TextOut + Combined;
    if (Combined <> '') and (Combined[Length(Combined)] <> #10) then
      AppendNL(TextOut);
    TextOut := TextOut + '[!] ' + Label_ +
      ': exit != 0 (achado real de lint, ou timeout ' + IntToStr(TimeoutS) +
      's — ver saída acima)' + LineEnding;
  end
  else
    TextOut := TextOut + Combined;
  AppendNL(TextOut);
end;

function SemgrepArgsWithTrust(const Base: array of string): TCodeReviewArgv;
var
  i, n, Extra, At: Integer;
  Lines, Flags: TStringList;
  Line: string;
begin
  n := Length(Base);
  SetLength(Result, n);
  for i := 0 to n - 1 do
    Result[i] := Base[i];
  if (KpGetenv('KP_CODE_REVIEW_SECRET_TRUST') <> '1') or (n < 1) then
    Exit;
  Flags := TStringList.Create;
  Lines := TStringList.Create;
  try
    Flags.Add('--x-ignore-semgrepignore-files');
    Lines.Text := KpGetenv('KP_CODE_REVIEW_SEMGREP_EXCLUDES');
    for i := 0 to Lines.Count - 1 do
    begin
      Line := Trim(Lines[i]);
      if Line <> '' then
        Flags.Add('--exclude=' + Line);
    end;
    Extra := Flags.Count;
    SetLength(Result, n + Extra);
    for i := 0 to n - 2 do
      Result[i] := Base[i];
    At := n - 1;
    for i := 0 to Extra - 1 do
    begin
      Result[At] := Flags[i];
      Inc(At);
    end;
    Result[At] := Base[n - 1];
  finally
    Flags.Free;
    Lines.Free;
  end;
end;

function GitleaksHelpListsGit(const Help: string): Boolean;
var
  Lines: TStringList;
  i: Integer;
  Line, First: string;
begin
  Result := False;
  Lines := TStringList.Create;
  try
    Lines.Text := Help;
    for i := 0 to Lines.Count - 1 do
    begin
      Line := Trim(Lines[i]);
      if Line = '' then
        Continue;
      First := Line;
      if Pos(' ', First) > 0 then
        First := Copy(First, 1, Pos(' ', First) - 1);
      if First = 'git' then
        Exit(True);
    end;
  finally
    Lines.Free;
  end;
end;

procedure RunTrustedGitleaks(const ArgTarget, JsonDest: string;
  var TextOut: string; var ExitCode: Integer);
var
  Bin, Top, BareParent, Bare, Err, Combined, Cfg, Ign: string;
  Code: Integer;
  Saved: TStringList;
begin
  if KpGetenv('KP_CODE_REVIEW_SECRET_READY') <> '1' then
  begin
    TextOut := TextOut + '[!] gitleaks: config da base indisponivel, pulando' + LineEnding;
    ExitCode := ExitCRFail;
    Exit;
  end;
  Bin := Trim(KpGetenv('KP_CODE_REVIEW_GITLEAKS_BIN'));
  if Bin = '' then
    Bin := Which('gitleaks');
  if Bin = '' then
  begin
    TextOut := TextOut + '[!] gitleaks não instalado — pulando' + LineEnding;
    ExitCode := ExitCRFail;
    Exit;
  end;
  if not RunCapture(Bin, ['--help'], 10000, Combined, Code) or (Code <> 0) or
    (not GitleaksHelpListsGit(Combined)) then
  begin
    TextOut := TextOut + '[!] gitleaks: comando git ausente, pulando' + LineEnding;
    ExitCode := ExitCRFail;
    Exit;
  end;
  if DirectoryExists(ArgTarget) then
    Top := ArgTarget
  else
    Top := ExtractFileDir(ArgTarget);
  BareParent := '';
  Saved := TStringList.Create;
  try
    { A git hook sets GIT_DIR and its siblings. They redirect clone and
      gitleaks git away from the scan target. Clear them for every git
      call and for the scan, then restore. }
    SaveClearEnv(['GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_COMMON_DIR',
      'GIT_OBJECT_DIRECTORY', 'GITLEAKS_CONFIG', 'GITLEAKS_CONFIG_TOML'], Saved);
    if not RunCapture('git', ['-C', Top, 'rev-parse', '--show-toplevel'], 10000,
      Combined, Code) or (Code <> 0) then
    begin
      TextOut := TextOut + '[!] gitleaks: clone bare falhou, pulando' + LineEnding;
      ExitCode := ExitCRFail;
      Exit;
    end;
    Top := Trim(Combined);
    if not MakePrivateTempDir('kp-gl-bare-', BareParent, Err) then
    begin
      TextOut := TextOut + '[!] gitleaks: clone bare falhou, pulando' + LineEnding;
      ExitCode := ExitCRFail;
      Exit;
    end;
    Bare := IncludeTrailingPathDelimiter(BareParent) + 'repo.git';
    { A local source hardlinks pack files. The private temp dir is often
      another device, and the link fails. --no-hardlinks copies instead. }
    if not RunCapture('git', ['clone', '--bare', '--no-hardlinks', '--', Top, Bare],
      120000, Combined, Code) or (Code <> 0) then
    begin
      TextOut := TextOut + '[!] gitleaks: clone bare falhou, pulando' + LineEnding;
      ExitCode := ExitCRFail;
      Exit;
    end;
    Cfg := KpGetenv('KP_CODE_REVIEW_GITLEAKS_CONFIG');
    Ign := KpGetenv('KP_CODE_REVIEW_GITLEAKS_IGNORE');
    RunCaptureExDir(Bin, ['git', '.', '-c', Cfg, '-i', Ign, '--no-banner',
      '--redact', '--exit-code', '1', '--report-format', 'json',
      '--report-path', JsonDest], 30000, '', Bare, Combined, Code);
    if (Code <> 0) and (Code <> 1) then
    begin
      if FileExists(JsonDest) then
        DeleteFile(JsonDest);
      TextOut := TextOut + 'gitleaks: exit ' + IntToStr(Code) + LineEnding;
      ExitCode := ExitCRFail;
    end;
  finally
    RestoreEnv(Saved);
    Saved.Free;
    if BareParent <> '' then
      RemovePrivateTempDir(BareParent);
  end;
end;

function RunCodeReview(const Args: array of string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  Opt: TCodeReviewOptions;
  ArgTarget, Combined, Wf, Cmd, PrevPSSA: string;
  Code, RuffT, BanditT, ShellT, PssaT, SemgrepT, ZizT: Integer;
  Gh: string;
  HadPSSA, ShellBad: Boolean;
  PythonFiles, ShellFiles, Unassigned: TStringList;
  RuffArgs, BanditExtra, BanditText, ShebangArgs, JsonArgs, FindArgs, SgArgs: TCodeReviewArgv;
  JsonDest, JsonExe: string;
  JsonI: Integer;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  Opt := ParseCodeReviewArgs(Args);
  if Opt.Help then
  begin
    TextOut :=
      'uso: kp-code-review [--issue NUMERO --repo OWNER/REPO] <arquivo-ou-diretório>' +
      LineEnding + LineEnding +
      'Modo 1: escaneia diretamente o arquivo ou diretório informado.' + LineEnding +
      'Modo 2: inclui título/corpo de uma issue GitHub triada como contexto adicional;' +
      LineEnding +
      '        o arquivo ou diretório continua obrigatório e é o alvo do scan.' + LineEnding +
      'Alvos Rust: semgrep p/rust+p/secrets apenas — cargo clippy não roda (#187).' +
      LineEnding;
    Exit;
  end;
  if Opt.UsageError then
  begin
    TextErr := Opt.UsageMsg;
    ExitCode := ExitCRUsage;
    Exit(False);
  end;
  if Opt.Target = '' then
  begin
    TextErr := 'kp-code-review: alvo obrigatório' + LineEnding;
    ExitCode := ExitCRUsage;
    Exit(False);
  end;
  ArgTarget := ArgSafePath(Opt.Target);
  if (Opt.IssueNumber <> '') or (Opt.IssueRepo <> '') then
  begin
    if (Opt.IssueNumber = '') or (Opt.IssueRepo = '') then
    begin
      TextErr := 'kp-code-review: --issue e --repo devem ser usados juntos' + LineEnding;
      ExitCode := ExitCRUsage;
      Exit(False);
    end;
    if Which('gh') = '' then
    begin
      TextErr := 'kp-code-review: modo issue requer gh instalado e autenticado' + LineEnding;
      ExitCode := ExitCRFail;
      Exit(False);
    end;
  end;
  if not (FileExists(ArgTarget) or DirectoryExists(ArgTarget)) then
  begin
    TextErr := 'kp-code-review: "' + Opt.Target + '" não existe' + LineEnding;
    ExitCode := ExitCRFail;
    Exit(False);
  end;
  RuffT := EnvInt('KP_ZERO_CODE_REVIEW_RUFF_TIMEOUT', 30);
  BanditT := EnvInt('KP_ZERO_CODE_REVIEW_BANDIT_TIMEOUT', 30);
  ShellT := EnvInt('KP_ZERO_CODE_REVIEW_SHELLCHECK_TIMEOUT', 20);
  PssaT := EnvInt('KP_ZERO_CODE_REVIEW_PSSA_TIMEOUT', 30);
  ZizT := EnvInt('KP_ZERO_CODE_REVIEW_ZIZMOR_TIMEOUT', 30);
  SemgrepT := EnvInt('KP_ZERO_CODE_REVIEW_SEMGREP_TIMEOUT', 60);

  TextOut := '=== kp-code-review: ' + Opt.Target + ' ===' + LineEnding + LineEnding;
  if Opt.IssueNumber <> '' then
  begin
    TextOut := TextOut + '=== contexto da issue #' + Opt.IssueNumber + ' (' +
      Opt.IssueRepo + ') ===' + LineEnding;
    Gh := Which('gh');
    RunCapture(Gh, ['issue', 'view', Opt.IssueNumber, '--repo', Opt.IssueRepo, '--json',
      'title,body', '--template', 'Título: {{.title}}\n\n{{.body}}'], 60000, Combined, Code);
    TextOut := TextOut + Combined + LineEnding + '=== fim do contexto da issue ===' +
      LineEnding + LineEnding;
  end;
  PythonFiles := TStringList.Create;
  ShellFiles := TStringList.Create;
  Unassigned := TStringList.Create;
  try
  CollectCodeReviewFiles(ArgTarget, PythonFiles, ShellFiles, Unassigned);
  if PythonFiles.Count > 0 then
  begin
    TextErr := TextErr + 'kp-code-review: Python detectado' + LineEnding;
    RuffArgs := CodeReviewRuffArgs(ArgTarget, PythonFiles);
    RunSection(TextOut, 'ruff check', 'ruff', RuffT, RuffArgs, PythonFiles);
    JsonDest := KpGetenv('KP_CODE_REVIEW_RUFF_JSON');
    JsonExe := Which('ruff');
    if (JsonDest <> '') and (JsonExe <> '') then
    begin
      SetLength(JsonArgs, Length(RuffArgs) + 2);
      for JsonI := 0 to High(RuffArgs) do
        JsonArgs[JsonI] := RuffArgs[JsonI];
      JsonArgs[Length(RuffArgs)] := '--output-format';
      JsonArgs[Length(RuffArgs) + 1] := 'json';
      SaveScannerJsonStdout(JsonExe, JsonArgs, RuffT, JsonDest);
    end;
    if (KpGetenv('KP_CODE_REVIEW_BANDIT_TRUST') = '1') and
      (Trim(KpGetenv('KP_CODE_REVIEW_BANDIT_INI')) = '') then
    begin
      TextOut := TextOut + '[!] bandit: config da base indisponivel, pulando' + LineEnding;
      AppendNL(TextOut);
      ExitCode := ExitCRFail;
    end
    else
    begin
    SetLength(BanditText, 3);
    BanditText[0] := '-r';
    BanditText[1] := '-q';
    BanditText[2] := ArgTarget;
    PrependArgv(BanditText, BanditTrustFlags);
    RunSection(TextOut, 'bandit', 'bandit', BanditT, BanditText, PythonFiles);
    JsonDest := KpGetenv('KP_CODE_REVIEW_BANDIT_JSON');
    JsonExe := Which('bandit');
    if (JsonDest <> '') and (JsonExe <> '') then
    begin
      if DirectoryExists(ArgTarget) then
      begin
        SetLength(JsonArgs, 5);
        JsonArgs[0] := '-f';
        JsonArgs[1] := 'json';
        JsonArgs[2] := '-r';
        JsonArgs[3] := '-q';
        JsonArgs[4] := ArgTarget;
        { -r on a directory skips extensionless shebang scripts. Pass those
          files on the same JSON argv the text pass already uses. }
        BanditExtra := CodeReviewBanditExtraArgs(PythonFiles);
        if Length(BanditExtra) > 1 then
        begin
          SetLength(JsonArgs, 4 + Length(BanditExtra));
          for JsonI := 1 to High(BanditExtra) do
            JsonArgs[4 + JsonI] := BanditExtra[JsonI];
        end;
      end
      else
      begin
        SetLength(JsonArgs, 4);
        JsonArgs[0] := '-f';
        JsonArgs[1] := 'json';
        JsonArgs[2] := '-q';
        JsonArgs[3] := ArgTarget;
      end;
      PrependArgv(JsonArgs, BanditTrustFlags);
      SaveScannerJsonStdout(JsonExe, JsonArgs, BanditT, JsonDest);
    end;
    BanditExtra := CodeReviewBanditExtraArgs(PythonFiles);
    if (Length(BanditExtra) > 0) and (Which('bandit') <> '') then
    begin
      PrependArgv(BanditExtra, BanditTrustFlags);
      if not RunCapture(Which('bandit'), BanditExtra, BanditT * 1000, Combined, Code) or
        (Code <> 0) then
        TextOut := TextOut + Combined + '[!] bandit: achado(s) acima, ou timeout (' +
          IntToStr(BanditT) + 's)' + LineEnding
      else
        TextOut := TextOut + Combined;
      AppendNL(TextOut);
    end;
    end;
  end;
  if ShellFiles.Count > 0 then
  begin
    TextErr := TextErr + 'kp-code-review: Shell/Bash detectado' + LineEnding;
    TextOut := TextOut + '--- shellcheck ---' + LineEnding +
      FormatCodeReviewFileList(ShellFiles);
    if Which('shellcheck') = '' then
      TextOut := TextOut + '[!] shellcheck não instalado — pulando' + LineEnding
    else if FileExists(ArgTarget) and not DirectoryExists(ArgTarget) then
    begin
      SetLength(FindArgs, 1);
      FindArgs[0] := ArgTarget;
      PrependArgv(FindArgs, ShellcheckTrustFlags);
      if not RunCapture(Which('shellcheck'), FindArgs, ShellT * 1000, Combined, Code) or
        (Code <> 0) then
        TextOut := TextOut + Combined + '[!] shellcheck: achado(s) acima, ou timeout (' +
          IntToStr(ShellT) + 's)' + LineEnding
      else
        TextOut := TextOut + Combined;
    end
    else
    begin
      ShellBad := False;
      if ListHasExt(ShellFiles) then
      begin
        Cmd := Which('find');
        { *.sh and *.bash stay on find -exec. Extensionless scripts are a
          separate shellcheck argv so a shebang file is not dropped. }
        RunCapture(Cmd, FindShellcheckArgv(ArgTarget), ShellT * 1000, Combined, Code);
        TextOut := TextOut + Combined;
        if Code <> 0 then
          ShellBad := True;
      end;
      ShebangArgs := CodeReviewShellShebangArgs(ShellFiles);
      if Length(ShebangArgs) > 0 then
      begin
        PrependArgv(ShebangArgs, ShellcheckTrustFlags);
        if not RunCapture(Which('shellcheck'), ShebangArgs, ShellT * 1000, Combined, Code) or
          (Code <> 0) then
          ShellBad := True;
        TextOut := TextOut + Combined;
      end;
      if ShellBad then
        TextOut := TextOut + '[!] shellcheck: achado(s) acima, ou timeout (' +
          IntToStr(ShellT) + 's)' + LineEnding;
    end;
    AppendNL(TextOut);
    JsonDest := KpGetenv('KP_CODE_REVIEW_SHELLCHECK_JSON');
    JsonExe := Which('shellcheck');
    if (JsonDest <> '') and (JsonExe <> '') and (ShellFiles.Count > 0) then
    begin
      SetLength(JsonArgs, ShellFiles.Count + 2);
      JsonArgs[0] := '-f';
      JsonArgs[1] := 'json';
      for JsonI := 0 to ShellFiles.Count - 1 do
        JsonArgs[JsonI + 2] := ShellFiles[JsonI];
      PrependArgv(JsonArgs, ShellcheckTrustFlags);
      SaveScannerJsonStdout(JsonExe, JsonArgs, ShellT, JsonDest);
    end;
  end;
  if IsPwsh(ArgTarget) then
  begin
    TextErr := TextErr + 'kp-code-review: PowerShell detectado' + LineEnding;
    TextOut := TextOut + '--- PSScriptAnalyzer ---' + LineEnding;
    if Which('pwsh') = '' then
      TextOut := TextOut + '[!] pwsh não instalado — pulando PSScriptAnalyzer' + LineEnding
    else if PathBaseNameHasControlChar(ArgTarget) then
      TextOut := TextOut +
        '[!] PSScriptAnalyzer: alvo com caractere de controle no nome — pulando' + LineEnding
    else
    begin
      PrevPSSA := KpGetenv('KP_PSSA_TARGET');
      HadPSSA := PrevPSSA <> '';
      KpSetEnv('KP_PSSA_TARGET', ArgTarget);
      try
        if not RunCapture(Which('pwsh'), ['-NoProfile', '-Command',
          'Invoke-ScriptAnalyzer -Path $env:KP_PSSA_TARGET -Recurse -Severity Warning,Error | ' +
          'Format-Table -AutoSize | Out-String -Width 200'],
          PssaT * 1000, Combined, Code) or (Code <> 0) then
          TextOut := TextOut + Combined + '[!] PSScriptAnalyzer: achado(s) acima, ou timeout/erro (' +
            IntToStr(PssaT) + 's)' + LineEnding
        else
          TextOut := TextOut + Combined;
      finally
        if HadPSSA then
          KpSetEnv('KP_PSSA_TARGET', PrevPSSA)
        else
          KpSetEnv('KP_PSSA_TARGET', '');
      end;
    end;
    AppendNL(TextOut);
  end;
  if IsRust(ArgTarget) then
  begin
    { #187: never cargo clippy / cargo build on the review target. clippy
      compiles the crate, so a third-party build.rs or proc-macro runs as
      the operator. Semgrep p/rust+p/secrets below is the Rust coverage.
      First-party crates still get clippy in scripts/check-all.sh. }
    TextErr := TextErr + 'kp-code-review: Rust detectado' + LineEnding;
    TextOut := TextOut + '--- cargo clippy ---' + LineEnding +
      '[!] cargo clippy não roda neste wrapper (keen-platypus#187): compilaria ' +
      'build.rs/proc-macro do alvo. Cobertura Rust = semgrep p/rust + p/secrets.' +
      LineEnding;
    AppendNL(TextOut);
  end;
  Wf := '';
  if DirectoryExists(IncludeTrailingPathDelimiter(ArgTarget) + '.github/workflows') then
    Wf := IncludeTrailingPathDelimiter(ArgTarget) + '.github/workflows'
  else if FileExists(ArgTarget) and (Pos('/.github/workflows/', ArgTarget) > 0) and
    ((LowerCase(ExtractFileExt(ArgTarget)) = '.yml') or
    (LowerCase(ExtractFileExt(ArgTarget)) = '.yaml')) then
    Wf := ArgTarget;
  if Wf <> '' then
  begin
    TextErr := TextErr + 'kp-code-review: GitHub Actions workflow detectado' + LineEnding;
    RunSection(TextOut, 'zizmor', 'zizmor', ZizT, [Wf]);
  end;
  JsonDest := KpGetenv('KP_CODE_REVIEW_GITLEAKS_JSON');
  if JsonDest <> '' then
  begin
    TextOut := TextOut + '--- gitleaks ---' + LineEnding;
    if KpGetenv('KP_CODE_REVIEW_SECRET_TRUST') = '1' then
      RunTrustedGitleaks(ArgTarget, JsonDest, TextOut, ExitCode)
    else
    begin
      JsonExe := Which('gitleaks');
      if JsonExe = '' then
        TextOut := TextOut + '[!] gitleaks não instalado — pulando' + LineEnding
      else
      begin
        RunCapture(JsonExe, ['detect', '--no-git', '--redact', '-s', ArgTarget,
          '--report-format', 'json', '--report-path', JsonDest], 30000, Combined, Code);
        { Exit 0 is a clean scan. Exit 1 means leaks were found. Every other
          code, including a timeout or a spawn failure, drops the report. }
        if (Code <> 0) and (Code <> 1) then
        begin
          if FileExists(JsonDest) then
            DeleteFile(JsonDest);
          TextOut := TextOut + 'gitleaks: exit ' + IntToStr(Code) + LineEnding;
        end;
      end;
    end;
    AppendNL(TextOut);
  end;
  { #216: registry packs stay. When secret trust is on, the base
    .semgrepignore is the only ignore: the internal flag stops the tree
    file, and --exclude repeats the base's positive lines. A '!' line in
    the base ignore skips the scan. }
  if (KpGetenv('KP_CODE_REVIEW_SECRET_TRUST') = '1') and
    (KpGetenv('KP_CODE_REVIEW_SECRET_READY') <> '1') then
  begin
    TextOut := TextOut + '[!] semgrep: config da base indisponivel, pulando' + LineEnding;
    AppendNL(TextOut);
    ExitCode := ExitCRFail;
  end
  else if (KpGetenv('KP_CODE_REVIEW_SECRET_TRUST') = '1') and
    (KpGetenv('KP_CODE_REVIEW_SEMGREP_NEGATION') = '1') then
  begin
    TextOut := TextOut + '[!] semgrep: .semgrepignore da base tem negacao, pulando' + LineEnding;
    AppendNL(TextOut);
    ExitCode := ExitCRFail;
  end
  else
  begin
    if IsRust(ArgTarget) then
      SgArgs := SemgrepArgsWithTrust(['--metrics=off', '--config=p/rust',
        '--config=p/secrets', '--quiet', ArgTarget])
    else if (not DirectoryExists(ArgTarget)) and IsPython(ArgTarget) then
      SgArgs := SemgrepArgsWithTrust(['--metrics=off', '--config=p/python',
        '--config=p/secrets', '--quiet', ArgTarget])
    else
      SgArgs := SemgrepArgsWithTrust(['--metrics=off', '--config=p/default',
        '--config=p/secrets', '--quiet', ArgTarget]);
    if IsRust(ArgTarget) then
      RunSemgrepSection(TextOut, 'semgrep p/rust + p/secrets (Rust)', SemgrepT, SgArgs)
    else if (not DirectoryExists(ArgTarget)) and IsPython(ArgTarget) then
      RunSemgrepSection(TextOut, 'semgrep p/python + p/secrets', SemgrepT, SgArgs)
    else
      RunSemgrepSection(TextOut, 'semgrep p/default + p/secrets', SemgrepT, SgArgs);
    if (KpGetenv('KP_CODE_REVIEW_SECRET_TRUST') = '1') and
      (Pos('[!] semgrep: falhou', TextOut) > 0) then
      ExitCode := ExitCRFail;
  end;
  if Unassigned.Count > 0 then
  begin
    TextOut := TextOut + '--- sem ferramenta ---' + LineEnding +
      FormatCodeReviewFileList(Unassigned) + LineEnding;
  end;
  TextOut := TextOut + '=== kp-code-review: fim (' + Opt.Target + ') ===' + LineEnding;
  finally
    PythonFiles.Free;
    ShellFiles.Free;
    Unassigned.Free;
  end;
end;

end.
