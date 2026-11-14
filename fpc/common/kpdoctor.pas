unit kpdoctor;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, kprecords;

const
  ExitDoctorFail = 1;
  ExitDoctorUsage = 2;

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

implementation

uses
  {$IFDEF UNIX}BaseUnix, {$ENDIF}
  fpjson, jsonparser, kpcommon, kphealth, kpinstall;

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

procedure ProbeHarnessSuffix(var Sub: TKpCheckList); forward;
procedure ProbeHarnessTools(var Sub: TKpCheckList); forward;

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
  ProbeHarnessSuffix(Sub);
  ProbeHarnessTools(Sub);
  AppendHostPosture(Sub, True);
  Emit('kp-doctor', 'kp-doctor', Opt, Sub, TextOut, ExitCode, True);
  Result := ExitCode = 0;
end;

{ The latitude build carries the patches in the version suffix. A bare 0.9.0
  still times out at the upstream 120s and reports tokens=n/d. }
procedure ProbeHarnessSuffix(var Sub: TKpCheckList);
const
  Need: array[0..1] of string = ('hdrtimeout', 'acpusage');
var
  Exe, Combined, Line, Missing: string;
  Code, i: Integer;
begin
  Exe := Which('zero');
  if Exe = '' then
  begin
    AppendCheck(Sub, 'fail', 'harness-build', 'zero ausente no PATH');
    Exit;
  end;
  if not RunCapture(Exe, ['--version'], 8000, Combined, Code) or (Code <> 0) then
  begin
    AppendCheck(Sub, 'fail', 'harness-build', 'zero --version falhou');
    Exit;
  end;
  Line := Trim(FirstLine(Combined));
  Missing := '';
  for i := 0 to High(Need) do
    if Pos(Need[i], Line) = 0 then
    begin
      if Missing <> '' then
        Missing := Missing + ', ';
      Missing := Missing + Need[i];
    end;
  if Missing <> '' then
    AppendCheck(Sub, 'fail', 'harness-build', 'sufixo sem ' + Missing + ' (' + Line + ')')
  else
    AppendCheck(Sub, 'ok', 'harness-build', Line);
end;

{ ACP accepts no flags. This probe asks exec only for the tool list, with no model,
  and does not change the phased transport (keen-platypus#393). }
procedure ProbeHarnessTools(var Sub: TKpCheckList);
var
  Exe, Combined: string;
  Code: Integer;
  Found, SawAsk: Boolean;
begin
  Exe := Which('zero');
  if Exe = '' then
    Exit;
  if not RunCapture(Exe, ['exec', '--plan', '--list-tools'], 8000, Combined, Code) or (Code <> 0) then
  begin
    AppendCheck(Sub, 'fail', 'harness-tools', 'zero exec --plan --list-tools falhou');
    Exit;
  end;
  Found := ToolListHasName(Combined, 'skill');
  SawAsk := ToolListHasName(Combined, 'ask_user');
  if not Found then
    AppendCheck(Sub, 'fail', 'harness-tools', 'tool skill ausente em zero exec --plan --list-tools')
  else
    AppendCheck(Sub, 'ok', 'harness-tools', 'skill');
  if SawAsk then
    AppendCheck(Sub, 'info', 'harness-tools',
      'ask_user visível na lista padrão; o exec do faseado não a inclui');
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
  Exe := Which('zero');
  if Exe = '' then
    AppendCheck(Sub, 'info', 'harness', 'zero ausente no PATH')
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
