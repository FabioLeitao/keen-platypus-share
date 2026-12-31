unit kpcodereviewset;

{$mode objfpc}{$H+}

{ 5.36, contract 7 (keen-platypus#515, ADR-0024 item 6): kp-code-review --set <list> runs the set
  scanners once over a list of files: semgrep once per rule group (rust, python, default) and gitleaks
  once. The per-file linters stay in the per-file mode. With KP_CODE_REVIEW_SET_SCANNERS=deferred the
  per-file mode skips semgrep and gitleaks, because the phased review runs the --set job beside it.
  The semgrep and gitleaks routines moved here from kpcodereview, and serve both modes (ADR-0023). }

interface

uses
  Classes, SysUtils, kpcodereview;

const
  CodeReviewSetEnv = 'KP_CODE_REVIEW_SET_SCANNERS';
  CodeReviewSetDeferred = 'deferred';

{ kp-code-review --set <list> [--root <dir>] (also --set [--root <dir>] -- <list>). The list is absolute
  paths separated by NUL; each one a regular file under the root: without --root the one git toplevel of
  the paths, with --root a private directory (absolute, owned by the user, not writable by group or
  others; no git), checked after resolving symlinks. A violation, or an empty list, is a usage refusal
  (exit 2, 'kp-code-review: --set: <reason>') and runs no scanner. }
function RunCodeReviewSet(const Args: array of string; out TextOut, TextErr: string;
  out ExitCode: Integer): Boolean;
{ True when the call is the set mode: --set first, or a --root before any '--' (refused without --set) }
function CodeReviewSetArgs(const Args: array of string): Boolean;
{ True when KP_CODE_REVIEW_SET_SCANNERS is exactly 'deferred' }
function CodeReviewSetDeferredMode: Boolean;
{ the two [i] lines of the deferred per-file mode }
function DeferredSetLines: string;
{ Copies Base and, when secret trust is on, inserts the semgrep isolation
  flag and one --exclude per base pattern before the last argument. }
function SemgrepArgsWithTrust(const Base: array of string): TCodeReviewArgv;
function SemgrepReportedError(const Combined: string): Boolean;
{ one semgrep section; JsonOut <> '' adds --json-output=<JsonOut> }
procedure RunSemgrepSection(var TextOut: string; const Label_: string;
  TimeoutS: Integer; const Args: array of string; const JsonOut: string);
{ the trusted gitleaks: a bare clone of the toplevel of ArgTarget and gitleaks git . }
procedure RunTrustedGitleaks(const ArgTarget, JsonDest: string; TimeoutS: Integer;
  var TextOut: string; var ExitCode: Integer);

implementation

uses
  fpjson, kpcommon, kpjsonutf8, kpsecuretemp
  {$IFDEF UNIX}, BaseUnix{$ENDIF};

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
  TimeoutS: Integer; const Args: array of string; const JsonOut: string);
var
  Combined: string;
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
    TextOut := TextOut + LineEnding;
  if ExecFailed then
    TextOut := TextOut + '[!] semgrep: falhou — erro de execução (exit ' +
      IntToStr(Code) + '), não é achado de lint' + LineEnding
  else if Code <> 0 then
    TextOut := TextOut + '[!] ' + Label_ +
      ': exit != 0 (achado real de lint, ou timeout ' + IntToStr(TimeoutS) +
      's — ver saída acima)' + LineEnding;
  TextOut := TextOut + LineEnding;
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

function GitleaksHelpListsCommand(const Help, Cmd: string): Boolean;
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
      if First = Cmd then
        Exit(True);
    end;
  finally
    Lines.Free;
  end;
end;

{ the git that gitleaks runs failed: gitleaks logs '[git] fatal: ...' and error="stderr is not
  empty" (8.30.1), then still exits 0 }
function GitleaksGitFailed(const Log: string): Boolean;
begin
  Result := (Pos('[git] fatal:', Log) > 0) or (Pos('stderr is not empty', Log) > 0);
end;

procedure RunTrustedGitleaks(const ArgTarget, JsonDest: string; TimeoutS: Integer;
  var TextOut: string; var ExitCode: Integer);
var
  Bin, Top, BareParent, Bare, Err, Combined, Cfg, Ign: string;
  Code: Integer;
  Saved, ChildEnv: TStringList;
begin
  ChildEnv := nil;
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
    (not GitleaksHelpListsCommand(Combined, 'git')) then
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
    Code := -1;
    Combined := '';
    if not RunCapture('git', ['-C', Top, 'rev-parse', '--show-toplevel'], 10000,
      Combined, Code) or (Code <> 0) then
    begin
      TextOut := TextOut + '[!] gitleaks: clone bare falhou, pulando (rev-parse exit ' + IntToStr(Code) + ': ' + Trim(Combined) + ')' + LineEnding;
      ExitCode := ExitCRFail;
      Exit;
    end;
    Top := Trim(Combined);
    if not MakePrivateTempDir('kp-gl-bare-', BareParent, Err) then
    begin
      TextOut := TextOut + '[!] gitleaks: clone bare falhou, pulando (tempdir: ' + Err + ')' + LineEnding;
      ExitCode := ExitCRFail;
      Exit;
    end;
    Bare := IncludeTrailingPathDelimiter(BareParent) + 'repo.git';
    { A local source hardlinks pack files. The private temp dir is often
      another device, and the link fails. --no-hardlinks copies instead. }
    if not RunCapture('git', ['clone', '--bare', '--no-hardlinks', '--', Top, Bare],
      120000, Combined, Code) or (Code <> 0) then
    begin
      TextOut := TextOut + '[!] gitleaks: clone bare falhou, pulando (clone exit ' + IntToStr(Code) + ': ' + Trim(Combined) + ')' + LineEnding;
      ExitCode := ExitCRFail;
      Exit;
    end;
    Cfg := KpGetenv('KP_CODE_REVIEW_GITLEAKS_CONFIG');
    Ign := KpGetenv('KP_CODE_REVIEW_GITLEAKS_IGNORE');
    { 5.51 (#543): the git inside gitleaks must not read the host git config.
      safe.bareRepository=explicit there refuses the bare clone. Same forced
      pair as the Go adapter (scannerEnvForced), for this process only. }
    ChildEnv := TStringList.Create;
    ChildEnv.Add('GIT_CONFIG_GLOBAL=/dev/null');
    ChildEnv.Add('GIT_CONFIG_NOSYSTEM=1');
    RunCaptureExDirEnv(Bin, ['git', '.', '-c', Cfg, '-i', Ign, '--no-banner',
      '--redact', '--exit-code', '1', '--report-format', 'json',
      '--report-path', JsonDest], TimeoutS * 1000, '', Bare, ChildEnv, Combined, Code);
    if (Code <> 0) and (Code <> 1) then
    begin
      if FileExists(JsonDest) then
        DeleteFile(JsonDest);
      TextOut := TextOut + 'gitleaks: exit ' + IntToStr(Code) + LineEnding;
      ExitCode := ExitCRFail;
    end
    else if GitleaksGitFailed(Combined) then
    begin
      { gitleaks 8.30.1 exits 0 with an empty report when its git fails: that
        scan never read the history, so it is a failure, not a clean scan }
      if FileExists(JsonDest) then
        DeleteFile(JsonDest);
      TextOut := TextOut + '[!] gitleaks: o git falhou durante a varredura, cobertura incompleta' +
        LineEnding;
      ExitCode := ExitCRFail;
    end;
  finally
    ChildEnv.Free;
    RestoreEnv(Saved);
    Saved.Free;
    if BareParent <> '' then
      RemovePrivateTempDir(BareParent);
  end;
end;

{ the trusted gitleaks over a private root without git (--diff-only): one gitleaks dir <root>, no history }
procedure RunTrustedGitleaksDir(const Root, JsonDest: string; TimeoutS: Integer;
  var TextOut: string; var ExitCode: Integer);
var
  Bin, Combined: string;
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
    (not GitleaksHelpListsCommand(Combined, 'dir')) then
  begin
    TextOut := TextOut + '[!] gitleaks: comando dir ausente, pulando' + LineEnding;
    ExitCode := ExitCRFail;
    Exit;
  end;
  Saved := TStringList.Create;
  try
    SaveClearEnv(['GITLEAKS_CONFIG', 'GITLEAKS_CONFIG_TOML'], Saved);
    RunCapture(Bin, ['dir', Root, '-c', KpGetenv('KP_CODE_REVIEW_GITLEAKS_CONFIG'), '-i',
      KpGetenv('KP_CODE_REVIEW_GITLEAKS_IGNORE'), '--no-banner', '--redact', '--exit-code', '1',
      '--report-format', 'json', '--report-path', JsonDest], TimeoutS * 1000, Combined, Code);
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
  end;
end;

function CodeReviewSetArgs(const Args: array of string): Boolean;
var
  i: Integer;
begin
  if (Length(Args) >= 1) and (Args[0] = '--set') then
    Exit(True);
  for i := 0 to High(Args) do
  begin
    if Args[i] = '--' then
      Exit(False);
    if Args[i] = '--root' then
      Exit(True);
  end;
  Result := False;
end;

function CodeReviewSetDeferredMode: Boolean;
begin
  Result := KpGetenv(CodeReviewSetEnv) = CodeReviewSetDeferred;
end;

function DeferredSetLines: string;
begin
  Result := '[i] semgrep: roda uma vez sobre o conjunto (kp-code-review --set)' + LineEnding +
    '[i] gitleaks: roda uma vez sobre o conjunto (kp-code-review --set)' + LineEnding + LineEnding;
end;

function SetEnvInt(const Name: string; DefaultV: Integer): Integer;
begin
  Result := StrToIntDef(KpGetenv(Name), DefaultV);
  if Result <= 0 then
    Result := DefaultV;
end;

function ReadListFile(const Path: string; out Body: string): Boolean;
var
  F: TFileStream;
begin
  Body := '';
  Result := False;
  if (Path = '') or not FileExists(Path) then
    Exit;
  try
    F := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
    try
      SetLength(Body, F.Size);
      if F.Size > 0 then
        F.ReadBuffer(Body[1], F.Size);
    finally
      F.Free;
    end;
    Result := True;
  except
    Result := False;
  end;
end;

{ the NUL-separated list; a trailing NUL ends the last entry, an empty entry inside is refused }
function SplitNulList(const Body: string; Files: TStringList; out Why: string): Boolean;
var
  i, Start: Integer;
  Entry: string;
begin
  Why := '';
  Start := 1;
  for i := 1 to Length(Body) + 1 do
    if (i > Length(Body)) or (Body[i] = #0) then
    begin
      Entry := Copy(Body, Start, i - Start);
      Start := i + 1;
      if Entry = '' then
      begin
        if i >= Length(Body) then
          Continue;
        Why := 'caminho vazio na lista';
        Exit(False);
      end;
      Files.Add(Entry);
    end;
  Result := True;
end;

function RegularFile(const Path: string): Boolean;
{$IFDEF UNIX}
var
  St: stat;
begin
  Result := (FpLstat(Path, St) = 0) and fpS_ISREG(St.st_mode);
end;
{$ELSE}
begin
  Result := FileExists(Path) and not DirectoryExists(Path);
end;
{$ENDIF}

function GitToplevel(const Dir: string; out Top: string): Boolean;
var
  Saved: TStringList;
  Code: Integer;
begin
  Saved := TStringList.Create;
  try
    SaveClearEnv(['GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_COMMON_DIR',
      'GIT_OBJECT_DIRECTORY'], Saved);
    Result := RunCapture('git', ['-C', Dir, 'rev-parse', '--show-toplevel'], 10000, Top, Code) and
      (Code = 0);
    Top := Trim(Top);
    Result := Result and (Top <> '');
  finally
    RestoreEnv(Saved);
    Saved.Free;
  end;
end;

{$IFDEF UNIX}
function libc_realpath(Path, Resolved: PChar): PChar; cdecl; external 'c' name 'realpath';
{$ENDIF}

{ the path with every symlink resolved; '' when it cannot be resolved }
function ResolvedPath(const Path: string): string;
{$IFDEF UNIX}
var
  Buf: array[0..4095] of Char;
begin
  if libc_realpath(PChar(Path), @Buf[0]) = nil then
    Exit('');
  Result := StrPas(PChar(@Buf[0]));
end;
{$ELSE}
begin
  Result := ExpandFileName(Path);
end;
{$ENDIF}

{ --root: absolute, a directory, owned by the user, not writable by group or others }
function ValidateSetRoot(const Root: string; out Real, Why: string): Boolean;
{$IFDEF UNIX}
var
  St: stat;
{$ENDIF}
begin
  Result := False;
  Real := '';
  if Copy(Root, 1, 1) <> '/' then
  begin
    Why := '--root relativo';
    Exit;
  end;
  {$IFDEF UNIX}
  if (FpStat(Root, St) <> 0) or not fpS_ISDIR(St.st_mode) then
  begin
    Why := '--root inexistente ou não é diretório';
    Exit;
  end;
  if St.st_uid <> FpGetEUid then
  begin
    Why := '--root de outro usuário';
    Exit;
  end;
  if (St.st_mode and (S_IWGRP or S_IWOTH)) <> 0 then
  begin
    Why := '--root com escrita para o grupo ou outros';
    Exit;
  end;
  {$ELSE}
  if not DirectoryExists(Root) then
  begin
    Why := '--root inexistente ou não é diretório';
    Exit;
  end;
  {$ENDIF}
  Real := ResolvedPath(Root);
  if Real = '' then
  begin
    Why := '--root inexistente ou não é diretório';
    Exit;
  end;
  Result := True;
end;

function ValidateSetList(Files: TStringList; const Root: string; out Why: string): Boolean;
var
  i: Integer;
  Top, T, Dir, LastDir, RealRoot, R: string;
begin
  Result := False;
  if Files.Count = 0 then
  begin
    Why := 'lista vazia';
    Exit;
  end;
  RealRoot := '';
  if (Root <> '') and not ValidateSetRoot(Root, RealRoot, Why) then
    Exit;
  for i := 0 to Files.Count - 1 do
  begin
    if Copy(Files[i], 1, 1) <> '/' then
    begin
      Why := 'caminho relativo na lista (item ' + IntToStr(i + 1) + ')';
      Exit;
    end;
    if not RegularFile(Files[i]) then
    begin
      Why := 'não é um arquivo comum (item ' + IntToStr(i + 1) + ')';
      Exit;
    end;
    if RealRoot <> '' then
    begin
      R := ResolvedPath(Files[i]);
      if (R = '') or (Copy(R, 1, Length(RealRoot) + 1) <> IncludeTrailingPathDelimiter(RealRoot)) then
      begin
        Why := 'fora do --root (item ' + IntToStr(i + 1) + ')';
        Exit;
      end;
    end;
  end;
  { with --root no git is required: no rev-parse }
  if RealRoot <> '' then
    Exit(True);
  Top := '';
  LastDir := '';
  for i := 0 to Files.Count - 1 do
  begin
    Dir := ExtractFileDir(Files[i]);
    if Dir = LastDir then
      Continue;
    LastDir := Dir;
    if not GitToplevel(Dir, T) then
    begin
      Why := 'fora de um repositório git (item ' + IntToStr(i + 1) + ')';
      Exit;
    end;
    if Top = '' then
      Top := T
    else if T <> Top then
    begin
      Why := 'caminhos sob toplevels diferentes (item ' + IntToStr(i + 1) + ')';
      Exit;
    end;
  end;
  Result := True;
end;

function ParseJsonFile(const Path: string): TJSONData;
var
  Body: string;
begin
  Result := nil;
  if not ReadListFile(Path, Body) or (Trim(Body) = '') then
    Exit;
  try
    Result := KpJsonParseUtf8(Body);
  except
    Result := nil;
  end;
end;

procedure SaveText(const Path, Body: string);
var
  F: TFileStream;
begin
  F := TFileStream.Create(Path, fmCreate);
  try
    if Body <> '' then
      F.WriteBuffer(Body[1], Length(Body));
  finally
    F.Free;
  end;
end;

{ one semgrep document from the group documents: results by the index of the file in the list,
  and inside a file in the order of semgrep; a result whose path is not in the list goes last }
procedure MergeSemgrepJson(const Parts: TStringList; Files: TStringList; const Dest: string);
var
  Docs: array of TJSONData;
  Results, Errors: TJSONArray;
  Doc: TJSONObject;
  Taken: array of array of Boolean;
  i, d, r: Integer;
  Arr: TJSONArray;
  Any: Boolean;

  function ResArr(k: Integer): TJSONArray;
  begin
    Result := nil;
    if (Docs[k] is TJSONObject) and (TJSONObject(Docs[k]).Find('results') is TJSONArray) then
      Result := TJSONArray(TJSONObject(Docs[k]).Find('results'));
  end;

begin
  SetLength(Docs, Parts.Count);
  SetLength(Taken, Parts.Count);
  Any := False;
  Doc := TJSONObject.Create;
  try
    for d := 0 to Parts.Count - 1 do
    begin
      Docs[d] := ParseJsonFile(Parts[d]);
      Any := Any or (Docs[d] <> nil);
      Arr := ResArr(d);
      if Arr <> nil then
        SetLength(Taken[d], Arr.Count);
    end;
    if not Any then
      Exit;
    Results := TJSONArray.Create;
    Errors := TJSONArray.Create;
    Doc.Add('results', Results);
    Doc.Add('errors', Errors);
    for i := 0 to Files.Count - 1 do
      for d := 0 to Parts.Count - 1 do
      begin
        Arr := ResArr(d);
        if Arr <> nil then
          for r := 0 to Arr.Count - 1 do
            if (not Taken[d][r]) and (Arr.Items[r] is TJSONObject) and
              (KpJsonGetUtf8(TJSONObject(Arr.Items[r]), 'path') = Files[i]) then
            begin
              Results.Add(Arr.Items[r].Clone);
              Taken[d][r] := True;
            end;
      end;
    for d := 0 to Parts.Count - 1 do
    begin
      Arr := ResArr(d);
      if Arr <> nil then
        for r := 0 to Arr.Count - 1 do
          if not Taken[d][r] then
            Results.Add(Arr.Items[r].Clone);
      if (Docs[d] is TJSONObject) and (TJSONObject(Docs[d]).Find('errors') is TJSONArray) then
      begin
        Arr := TJSONArray(TJSONObject(Docs[d]).Find('errors'));
        for r := 0 to Arr.Count - 1 do
          Errors.Add(Arr.Items[r].Clone);
      end;
    end;
    SaveText(Dest, KpJsonAsciiText(Doc) + LineEnding);
  finally
    Doc.Free;
    for d := 0 to High(Docs) do
      Docs[d].Free;
  end;
end;

{ untrusted: detect --no-git per file, in list order, each in its own report; one array at Dest }
procedure RunUntrustedGitleaksSet(Files: TStringList; const Dest, Dir: string; TimeoutS: Integer;
  var TextOut: string);
var
  Exe, Combined, Part: string;
  i, r, Code: Integer;
  All: TJSONArray;
  D: TJSONData;
begin
  Exe := Which('gitleaks');
  if Exe = '' then
  begin
    TextOut := TextOut + '[!] gitleaks não instalado — pulando' + LineEnding;
    Exit;
  end;
  All := TJSONArray.Create;
  try
    for i := 0 to Files.Count - 1 do
    begin
      Part := IncludeTrailingPathDelimiter(Dir) + 'gl-' + IntToStr(i) + '.json';
      RunCapture(Exe, ['detect', '--no-git', '--redact', '-s', Files[i],
        '--report-format', 'json', '--report-path', Part], TimeoutS * 1000, Combined, Code);
      if (Code <> 0) and (Code <> 1) then
      begin
        TextOut := TextOut + 'gitleaks: exit ' + IntToStr(Code) + LineEnding;
        Continue;
      end;
      D := ParseJsonFile(Part);
      try
        if D is TJSONArray then
          for r := 0 to TJSONArray(D).Count - 1 do
            All.Add(TJSONArray(D).Items[r].Clone);
      finally
        D.Free;
      end;
    end;
    SaveText(Dest, KpJsonAsciiText(All) + LineEnding);
  finally
    All.Free;
  end;
end;

function RunCodeReviewSet(const Args: array of string; out TextOut, TextErr: string;
  out ExitCode: Integer): Boolean;
const
  Packs: array[0..2] of string = ('rust', 'python', 'default');
  Labels: array[0..2] of string = ('semgrep p/rust + p/secrets (Rust)', 'semgrep p/python + p/secrets',
    'semgrep p/default + p/secrets');
var
  ListPath, Body, Why, Priv, Err, SemDest, GlDest, Part, Root: string;
  HasRoot: Boolean;
  Files, Parts: TStringList;
  Groups: array[0..2] of TStringList;
  g, i, SemT, GlT: Integer;
  Trusted: Boolean;
  SgArgs: TCodeReviewArgv;

  function Refuse(const Reason: string): Boolean;
  begin
    TextErr := 'kp-code-review: --set: ' + Reason + LineEnding;
    ExitCode := ExitCRUsage;
    Result := False;
  end;

begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  ListPath := '';
  Root := '';
  HasRoot := False;
  if (Length(Args) = 0) or (Args[0] <> '--set') then
    Exit(Refuse('--root sem --set'));
  i := 1;
  while i <= High(Args) do
  begin
    if Args[i] = '--root' then
    begin
      if HasRoot or (i + 1 > High(Args)) or (Args[i + 1] = '--') then
        Exit(Refuse('uso: kp-code-review --set <lista> [--root <dir>]'));
      Root := Args[i + 1];
      HasRoot := True;
      Inc(i, 2);
    end
    else if Args[i] = '--' then
    begin
      if (ListPath <> '') or (i <> High(Args) - 1) then
        Exit(Refuse('uso: kp-code-review --set <lista> [--root <dir>]'));
      ListPath := Args[i + 1];
      Inc(i, 2);
    end
    else if ListPath = '' then
    begin
      ListPath := Args[i];
      Inc(i);
    end
    else
      Exit(Refuse('uso: kp-code-review --set <lista> [--root <dir>]'));
  end;
  if ListPath = '' then
    Exit(Refuse('uso: kp-code-review --set <lista> [--root <dir>]'));
  if HasRoot and (Root = '') then
    Exit(Refuse('--root relativo'));
  if not ReadListFile(ListPath, Body) then
    Exit(Refuse('lista ilegível'));
  Files := TStringList.Create;
  Parts := TStringList.Create;
  for g := 0 to 2 do
    Groups[g] := TStringList.Create;
  Priv := '';
  try
    if not SplitNulList(Body, Files, Why) then
      Exit(Refuse(Why));
    if not ValidateSetList(Files, Root, Why) then
      Exit(Refuse(Why));
    for i := 0 to Files.Count - 1 do
      if IsRust(Files[i]) then
        Groups[0].Add(Files[i])
      else if IsPython(Files[i]) then
        Groups[1].Add(Files[i])
      else
        Groups[2].Add(Files[i]);
    if not MakePrivateTempDir('kp-crset-', Priv, Err) then
    begin
      TextErr := 'kp-code-review: --set: diretório privado indisponível: ' + Err + LineEnding;
      ExitCode := ExitCRFail;
      Exit(False);
    end;
    Trusted := KpGetenv('KP_CODE_REVIEW_SECRET_TRUST') = '1';
    SemT := SetEnvInt('KP_CODE_REVIEW_SET_SEMGREP_TIMEOUT', 180);
    GlT := SetEnvInt('KP_CODE_REVIEW_SET_GITLEAKS_TIMEOUT', 120);
    SemDest := KpGetenv('KP_CODE_REVIEW_SEMGREP_JSON');
    GlDest := KpGetenv('KP_CODE_REVIEW_GITLEAKS_JSON');
    TextOut := '=== kp-code-review: --set (' + IntToStr(Files.Count) + ' arquivos) ===' + LineEnding;
    if Trusted and (KpGetenv('KP_CODE_REVIEW_SECRET_READY') <> '1') then
    begin
      TextOut := TextOut + '[!] semgrep: config da base indisponivel, pulando' + LineEnding + LineEnding;
      ExitCode := ExitCRFail;
    end
    else if Trusted and (KpGetenv('KP_CODE_REVIEW_SEMGREP_NEGATION') = '1') then
    begin
      TextOut := TextOut + '[!] semgrep: .semgrepignore da base tem negacao, pulando' + LineEnding + LineEnding;
      ExitCode := ExitCRFail;
    end
    else
    begin
      for g := 0 to 2 do
      begin
        if Groups[g].Count = 0 then
          Continue;
        SgArgs := SemgrepArgsWithTrust(['--metrics=off', '--config=p/' + Packs[g], '--config=p/secrets',
          '--quiet', Groups[g][0]]);
        i := Length(SgArgs);
        SetLength(SgArgs, i + Groups[g].Count - 1);
        for i := 1 to Groups[g].Count - 1 do
          SgArgs[Length(SgArgs) - Groups[g].Count + i] := Groups[g][i];
        Part := '';
        if SemDest <> '' then
        begin
          Part := IncludeTrailingPathDelimiter(Priv) + 'sem-' + Packs[g] + '.json';
          Parts.Add(Part);
        end;
        RunSemgrepSection(TextOut, Labels[g], SemT, SgArgs, Part);
      end;
      if SemDest <> '' then
        MergeSemgrepJson(Parts, Files, SemDest);
      if Trusted and (Pos('[!] semgrep: falhou', TextOut) > 0) then
        ExitCode := ExitCRFail;
    end;
    if GlDest <> '' then
    begin
      if Trusted and HasRoot then
      begin
        TextOut := TextOut + '--- gitleaks (diretório, sem histórico: --diff-only) ---' + LineEnding;
        RunTrustedGitleaksDir(Root, GlDest, GlT, TextOut, ExitCode);
      end
      else if Trusted then
      begin
        TextOut := TextOut + '--- gitleaks ---' + LineEnding;
        RunTrustedGitleaks(Files[0], GlDest, GlT, TextOut, ExitCode);
      end
      else
      begin
        TextOut := TextOut + '--- gitleaks ---' + LineEnding;
        RunUntrustedGitleaksSet(Files, GlDest, Priv, GlT, TextOut);
      end;
      TextOut := TextOut + LineEnding;
    end;
    TextOut := TextOut + '=== kp-code-review: fim (--set) ===' + LineEnding;
    Result := True;
  finally
    for g := 0 to 2 do
      Groups[g].Free;
    Files.Free;
    Parts.Free;
    if Priv <> '' then
      RemovePrivateTempDir(Priv);
  end;
end;

end.
