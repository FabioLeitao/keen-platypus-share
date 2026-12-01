unit kpdoctor;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, kprecords, kpversion;

const
  ExitDoctorFail = 1;
  ExitDoctorUsage = 2;
  { Minimum supported harness release: kept here for the existing public API;
    the rule itself lives in kpversion (keen-platypus#472). }
  ZeroMinVersionMajor = HarnessMinMajor;
  ZeroMinVersionMinor = HarnessMinMinor;
  ZeroMinVersionPatch = HarnessMinPatch;

type
  TDoctorOptions = record
    JsonOut: Boolean;
    Help: Boolean;
    UsageError: Boolean;
    UsageMsg: string;
  end;

function ParseDoctorArgs(const Args: array of string): TDoctorOptions;
function RunDoctor(const RepoRoot: string; const Opt: TDoctorOptions;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
function RunStatus(const RepoRoot: string; const Opt: TDoctorOptions;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
{ X.Y.Z from the token after the harness name in the first --version line
  ("zero 0.13.0+up.9..."). A leading "v" is accepted. }
function ParseHarnessSemver(const VersionLine: string; out Major, Minor, Patch: Integer): Boolean;
{ Version rule of the known-harness table. Status is ok, fail or info (unknown harness). }
procedure JudgeHarnessVersion(const HarnessName, VersionLine: string; out Status, Detail: string);
{ Recommended release rule: ok, warn (below recommendation) or info (unknown harness). }
procedure JudgeHarnessRecommendation(const HarnessName, VersionLine: string;
  out Status, Detail: string);
{ True when HelpText is the help of "<HarnessName> <Sub>", not the root help. }
function HelpConfirmsSubcommand(const HarnessName, Sub, HelpText: string): Boolean;

implementation

uses
  {$IFDEF UNIX}BaseUnix, {$ENDIF}
  StrUtils, fpjson, jsonparser, kpcommon, kpharnessinvoke, kphealth, kpinstall;

function ReadAll(const Path: string): string;
var
  SL: TStringList;
begin
  Result := '';
  if not FileExists(Path) then
    Exit;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Result := SL.Text;
  finally
    SL.Free;
  end;
end;

function ParseDoctorArgs(const Args: array of string): TDoctorOptions;
var
  i: Integer;
begin
  Result.JsonOut := False;
  Result.Help := False;
  Result.UsageError := False;
  Result.UsageMsg := '';
  for i := 0 to High(Args) do
  begin
    if Args[i] = '--json' then
      Result.JsonOut := True
    else if (Args[i] = '--help') or (Args[i] = '-h') then
      Result.Help := True
    else
    begin
      Result.UsageError := True;
      Result.UsageMsg := 'flag desconhecida: ' + Args[i];
    end;
  end;
end;

function SamePath(const A, B: string): Boolean;
begin
  Result := ExpandFileName(A) = ExpandFileName(B);
end;

procedure ProbePathShadow(const RepoRoot: string; var Sub: TKpCheckList);
var
  BinDir, Tool, TName, Resolved: string;
  Info: TSearchRec;
  Names: TStringList;
  i: Integer;
begin
  BinDir := IncludeTrailingPathDelimiter(RepoRoot) + 'bin';
  Names := TStringList.Create;
  try
    Names.Sorted := True;
    Names.Duplicates := dupIgnore;
    if FindFirst(IncludeTrailingPathDelimiter(BinDir) + '*', faAnyFile, Info) = 0 then
    begin
      try
        repeat
          if (Info.Name = '.') or (Info.Name = '..') then
            Continue;
          if (Info.Attr and faDirectory) <> 0 then
            Continue;
          Tool := IncludeTrailingPathDelimiter(BinDir) + Info.Name;
{$IFDEF UNIX}
          if fpAccess(PChar(Tool), X_OK) <> 0 then
            Continue;
{$ELSE}
          if not FileExists(Tool) then
            Continue;
{$ENDIF}
          Names.Add(Info.Name);
        until FindNext(Info) <> 0;
      finally
        FindClose(Info);
      end;
    end;
    for i := 0 to Names.Count - 1 do
    begin
      TName := Names[i];
      Tool := IncludeTrailingPathDelimiter(BinDir) + TName;
      Resolved := Which(TName);
      if Resolved = '' then
        AppendCheck(Sub, 'info', 'path ' + TName, 'executável no repo, fora do PATH')
      else if SamePath(Resolved, Tool) then
        AppendCheck(Sub, 'ok', 'path ' + TName, Resolved)
      else
        AppendCheck(Sub, 'fail', 'path ' + TName,
          'PATH resolve ' + Resolved + ' e o repo tem ' + Tool);
    end;
  finally
    Names.Free;
  end;
end;

function HostIsLoopback(const URL: string): Boolean;
var
  H: string;
begin
  H := LowerCase(URL);
  Result := (Pos('127.0.0.1', H) > 0) or (Pos('localhost', H) > 0) or (Pos('[::1]', H) > 0);
end;

procedure ProbeLocalTags(var Sub: TKpCheckList);
var
  ConfigPath, Listing, Model, Name: string;
  Data: TJSONData;
  Arr: TJSONArray;
  Item: TJSONObject;
  Have, Listed, Seen: TStringList;
  i: Integer;
  Code: Integer;
begin
  ConfigPath := KpGetenv('KP_DOCTOR_ZERO_CONFIG');
  if ConfigPath = '' then
    ConfigPath := IncludeTrailingPathDelimiter(KpGetenv('HOME')) + '.config/zero/config.json';
  if not FileExists(ConfigPath) then
  begin
    AppendCheck(Sub, 'info', 'zero-config', 'ausente: ' + ConfigPath);
    Exit;
  end;
  Data := nil;
  try
    try
      Data := GetJSON(ReadAll(ConfigPath));
    except
      AppendCheck(Sub, 'fail', 'zero-config', 'JSON ilegível');
      Exit;
    end;
    if not (Data is TJSONObject) or not (TJSONObject(Data).Find('providers') is TJSONArray) then
    begin
      AppendCheck(Sub, 'info', 'zero-config', 'sem providers');
      Exit;
    end;
    if not RunCaptureWhich('ollama', ['list'], 15000, Listing, Code) then
    begin
      AppendCheck(Sub, 'info', 'ollama-list',
        'indisponível; tags de loopback não foram confrontadas');
      Exit;
    end;
    Listed := TStringList.Create;
    Have := TStringList.Create;
    Seen := TStringList.Create;
    try
      Seen.Sorted := True;
      Seen.Duplicates := dupIgnore;
      Listed.Text := Listing;
      for i := 0 to Listed.Count - 1 do
      begin
        Name := Trim(Listed[i]);
        if Name = '' then
          Continue;
        if Pos(' ', Name) > 0 then
          Name := Copy(Name, 1, Pos(' ', Name) - 1);
        if UpperCase(Name) = 'NAME' then
          Continue;
        Have.Add(Name);
      end;
      Arr := TJSONArray(TJSONObject(Data).Find('providers'));
      for i := 0 to Arr.Count - 1 do
      begin
        if not (Arr.Items[i] is TJSONObject) then
          Continue;
        Item := TJSONObject(Arr.Items[i]);
        Model := Item.Get('model', '');
        if (Model = '') or (Pos('/', Model) > 0) then
          Continue;
        if not HostIsLoopback(Item.Get('baseURL', '')) then
          Continue;
        if Seen.IndexOf(Model) >= 0 then
          Continue;
        Seen.Add(Model);
        if Have.IndexOf(Model) < 0 then
          AppendCheck(Sub, 'fail', 'tag ' + Model, 'citada no perfil local e ausente no ollama list')
        else
          AppendCheck(Sub, 'ok', 'tag ' + Model, 'presente no ollama list');
      end;
    finally
      Listed.Free;
      Have.Free;
      Seen.Free;
    end;
  finally
    Data.Free;
  end;
end;

procedure ProbePipelock(var Sub: TKpCheckList);
var
  Bin, Combined, VersionLine: string;
  Code: Integer;
  Required: Boolean;
begin
  Required := KpGetenv('KP_PIPELOCK_REQUIRED') = '1';
  Bin := Which('pipelock');
  if Bin = '' then
  begin
    if Required then
      AppendCheck(Sub, 'fail', 'pipelock', 'ausente no PATH e KP_PIPELOCK_REQUIRED=1')
    else
      AppendCheck(Sub, 'info', 'pipelock', 'ausente no PATH');
    Exit;
  end;
  if not RunCapture(Bin, ['version'], 8000, Combined, Code) or (Code <> 0) then
  begin
    AppendCheck(Sub, 'fail', 'pipelock', 'version falhou');
    Exit;
  end;
  VersionLine := Trim(FirstLine(Combined));
  if not RunCapture(Bin, ['doctor', '--json', '--startup'], 20000, Combined, Code) or (Code <> 0) then
    AppendCheck(Sub, 'fail', 'pipelock', 'doctor não confirmou integração imponível (' + VersionLine + ')')
  else
    AppendCheck(Sub, 'ok', 'pipelock', VersionLine);
end;

procedure Emit(const Tool, Title: string; const Opt: TDoctorOptions; const Sub: TKpCheckList;
  out TextOut: string; out ExitCode: Integer; FailOnFail: Boolean);
var
  NFail: Integer;
begin
  if Opt.JsonOut then
    TextOut := FormatChecksJson(Tool, Sub) + LineEnding
  else
    TextOut := '=== ' + Title + ' ===' + LineEnding + FormatSection(Sub) +
      Format('%s: %d ok, %d fail, %d info',
        [Tool, CountStatus(Sub, 'ok'), CountStatus(Sub, 'fail'), CountStatus(Sub, 'info')]) +
      LineEnding;
  NFail := CountStatus(Sub, 'fail');
  if FailOnFail and (NFail > 0) then
    ExitCode := ExitDoctorFail
  else
    ExitCode := 0;
end;

function BeginCommand(const Tool, Usage: string; const Opt: TDoctorOptions;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  if Opt.Help then
  begin
    TextOut := Usage + LineEnding;
    Exit(False);
  end;
  if Opt.UsageError then
  begin
    TextErr := Opt.UsageMsg + LineEnding + Usage + LineEnding;
    ExitCode := ExitDoctorUsage;
    Exit(False);
  end;
end;

{ The whole version rule moved to kpversion (keen-platypus#472). The two functions
  below stay as thin aliases so existing callers and tests keep working while
  doctor and health share exactly one implementation. }

function ParseHarnessSemver(const VersionLine: string; out Major, Minor, Patch: Integer): Boolean;
begin
  Result := kpversion.ParseHarnessSemver(VersionLine, Major, Minor, Patch);
end;

procedure JudgeHarnessVersion(const HarnessName, VersionLine: string; out Status, Detail: string);
begin
  kpversion.JudgeHarnessVersion(HarnessName, VersionLine, Status, Detail);
end;

procedure JudgeHarnessRecommendation(const HarnessName, VersionLine: string;
  out Status, Detail: string);
begin
  kpversion.JudgeHarnessRecommendation(HarnessName, VersionLine, Status, Detail);
end;

function HelpConfirmsSubcommand(const HarnessName, Sub, HelpText: string): Boolean;
var
  Needle: string;
  P: Integer;
begin
  Needle := HarnessBaseName(HarnessName) + ' ' + Sub;
  P := Pos(Needle, HelpText);
  { The match must end at a word boundary: "zero exec" must not match "zero execute". }
  while P > 0 do
  begin
    if (P + Length(Needle) > Length(HelpText)) or
      not (HelpText[P + Length(Needle)] in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_']) then
      Exit(True);
    P := PosEx(Needle, HelpText, P + 1);
  end;
  Result := False;
end;

{ Runs "<Exe> <Sub> --help" and records ok only when the help is the subcommand's own.
  Exit 0 with the root help (opencode answers any unknown subcommand that way) is info:
  the subcommand cannot be confirmed without running it. }
procedure ProbeSubcommandHelp(const Exe, Name, SubCmd, CheckName: string; var Sub: TKpCheckList);
var
  Combined: string;
  Code: Integer;
begin
  if not RunCapture(Exe, [SubCmd, '--help'], 8000, Combined, Code) or (Code <> 0) then
    AppendCheck(Sub, 'fail', CheckName, Name + ' ' + SubCmd + ' --help falhou (exit ' +
      IntToStr(Code) + '): subcomando ausente')
  else if HelpConfirmsSubcommand(Name, SubCmd, Combined) then
    AppendCheck(Sub, 'ok', CheckName, Name + ' ' + SubCmd)
  else
    AppendCheck(Sub, 'info', CheckName, Name + ' ' + SubCmd +
      ' --help saiu 0 sem a ajuda do subcomando: não confirmável');
end;

{ ACP accepts no flags. The tool-list probe asks exec only for the tool list, with no
  model, and does not change the phased transport (keen-platypus#393). It is zero's own
  flag set, so it runs only for a known harness that declares it. }
procedure ProbeHarnessTools(const Exe, Name: string; var Sub: TKpCheckList);
var
  Combined, ExecSub: string;
  Code: Integer;
  Found, SawAsk: Boolean;
begin
  ExecSub := HarnessSubcommand;
  if not RunCapture(Exe, [ExecSub, '--plan', '--list-tools'], 8000, Combined, Code) or (Code <> 0) then
  begin
    AppendCheck(Sub, 'fail', 'harness-tools', Name + ' ' + ExecSub + ' --plan --list-tools falhou');
    Exit;
  end;
  Found := ToolListHasName(Combined, 'skill');
  SawAsk := ToolListHasName(Combined, 'ask_user');
  if not Found then
    AppendCheck(Sub, 'fail', 'harness-tools', 'tool skill ausente em ' + Name + ' ' + ExecSub +
      ' --plan --list-tools')
  else
    AppendCheck(Sub, 'ok', 'harness-tools', 'skill');
  if SawAsk then
    AppendCheck(Sub, 'info', 'harness-tools',
      'ask_user visível na lista padrão; o exec do faseado não a inclui');
end;

{ Every harness probe uses KP_HARNESS_CMD (default zero), never a fixed binary.
  Version rule: known-harness table (zero >= 0.13.0, or the legacy patched-build suffix);
  any other harness is info. Capability probes that need no version and no model:
  "<harness> acp --help" and, when KP_HARNESS_EXEC_SUBCOMMAND is set, "<harness> <sub> --help". }
procedure ProbeHarness(var Sub: TKpCheckList);
var
  Cmd, Exe, Name, ErrMsg, Combined, Line, St, Det: string;
  Code: Integer;
  Known: TKnownHarness;
  IsKnown: Boolean;
begin
  Cmd := HarnessCmd;
  Name := HarnessBaseName(Cmd);
  if not HarnessExecutable(Exe, ErrMsg, Code) then
  begin
    AppendCheck(Sub, 'fail', 'harness-build', Cmd + ' ausente no PATH (KP_HARNESS_CMD)');
    Exit;
  end;
  IsKnown := FindKnownHarness(Cmd, Known);
  if not RunCapture(Exe, ['--version'], 8000, Combined, Code) or (Code <> 0) then
  begin
    if IsKnown then
      AppendCheck(Sub, 'fail', 'harness-build', Name + ' --version falhou')
    else
      AppendCheck(Sub, 'info', 'harness-build', Name + ' --version falhou: ' + UnknownHarnessNote);
  end
  else
  begin
    Line := Trim(FirstLine(Combined));
    JudgeHarnessVersion(Cmd, Line, St, Det);
    AppendCheck(Sub, St, 'harness-build', Det);
    { 5.10 (#472): below the recommended release is a warning, not a support failure.
      The rule is harness-agnostic (KP_HARNESS_CMD), not tied to zero symbols. }
    JudgeHarnessRecommendation(Cmd, Line, St, Det);
    if St = 'warn' then
      AppendCheck(Sub, St, 'harness-recommended', Det);
  end;
  ProbeSubcommandHelp(Exe, Name, HarnessAcpSubcommand, 'harness-acp', Sub);
  if Trim(KpGetenv('KP_HARNESS_EXEC_SUBCOMMAND')) <> '' then
    ProbeSubcommandHelp(Exe, Name, HarnessSubcommand, 'harness-exec', Sub);
  if IsKnown and Known.ListTools then
    ProbeHarnessTools(Exe, Name, Sub)
  else
    AppendCheck(Sub, 'info', 'harness-tools', 'sonda da tool skill sem modelo só existe para ' +
      'harness conhecido; ' + Name + ' não tem');
end;

function RunDoctor(const RepoRoot: string; const Opt: TDoctorOptions;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
const
  Usage = 'uso: kp-doctor [--json]';
var
  Sub: TKpCheckList;
begin
  if not BeginCommand('kp-doctor', Usage, Opt, TextOut, TextErr, ExitCode) then
  begin
    Result := ExitCode = 0;
    Exit;
  end;
  SetLength(Sub, 0);
  ProbePathShadow(RepoRoot, Sub);
  ProbeSkills(RepoRoot, Sub);
  ProbeLocalTags(Sub);
  ProbePipelock(Sub);
  ProbeHarness(Sub);
  AppendHostPosture(Sub, True);
  Emit('kp-doctor', 'kp-doctor', Opt, Sub, TextOut, ExitCode, True);
  Result := ExitCode = 0;
end;

procedure ProbeStatusPhoto(const RepoRoot: string; var Sub: TKpCheckList);
var
  StampPath, ErrMsg, Head, Exe, Combined: string;
  Stamp: TKpBuildStamp;
  Code: Integer;
begin
  StampPath := KpBuildStampPath(RepoRoot);
  if FileExists(StampPath) and ParseKpBuildStamp(ReadAll(StampPath), Stamp, ErrMsg) then
    AppendCheck(Sub, 'info', 'stamp', GitShortRef(Stamp.Commit))
  else
    AppendCheck(Sub, 'info', 'stamp', 'sem carimbo');
  if not HarnessExecutable(Exe, ErrMsg, Code) then
    AppendCheck(Sub, 'info', 'harness', HarnessCmd + ' ausente no PATH (KP_HARNESS_CMD)')
  else if RunCapture(Exe, ['--version'], 8000, Combined, Code) and (Code = 0) then
    AppendCheck(Sub, 'info', 'harness', Exe + ' ' + Trim(FirstLine(Combined)))
  else
    AppendCheck(Sub, 'info', 'harness', Exe);
  Head := KpGetenv('KP_INFERENCE_BACKEND');
  if Head = '' then
    Head := 'auto';
  AppendCheck(Sub, 'info', 'inference-backend', Head + ' (declarado; alcance fica no kp-health)');
  Exe := Which('pipelock');
  if Exe = '' then
    AppendCheck(Sub, 'info', 'pipelock', 'ausente no PATH')
  else if RunCapture(Exe, ['version'], 8000, Combined, Code) and (Code = 0) then
    AppendCheck(Sub, 'info', 'pipelock', Trim(FirstLine(Combined)))
  else
    AppendCheck(Sub, 'info', 'pipelock', Exe);
  Combined := KpGetenv('KP_HEALTH_STATE_DIR');
  if Combined = '' then
    Combined := IncludeTrailingPathDelimiter(KpGetenv('HOME')) + '.local/share/kp-health';
  StampPath := IncludeTrailingPathDelimiter(Combined) + 'last-scan-ok';
  if FileExists(StampPath) then
    AppendCheck(Sub, 'info', 'last-scan-ok', Trim(FirstLine(ReadAll(StampPath))))
  else
    AppendCheck(Sub, 'info', 'last-scan-ok', 'ausente');
end;

function RunStatus(const RepoRoot: string; const Opt: TDoctorOptions;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
const
  Usage = 'uso: kp-status [--json]';
var
  Sub: TKpCheckList;
  i: Integer;
begin
  if not BeginCommand('kp-status', Usage, Opt, TextOut, TextErr, ExitCode) then
  begin
    Result := ExitCode = 0;
    Exit;
  end;
  SetLength(Sub, 0);
  ProbePathShadow(RepoRoot, Sub);
  for i := 0 to High(Sub) do
    if Sub[i].Status = 'fail' then
      Sub[i].Status := 'info';
  ProbeStatusPhoto(RepoRoot, Sub);
  AppendHostPosture(Sub, False);
  Emit('kp-status', 'kp-status', Opt, Sub, TextOut, ExitCode, False);
  Result := True;
end;

end.
