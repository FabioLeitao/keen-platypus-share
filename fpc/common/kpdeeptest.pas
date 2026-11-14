unit kpdeeptest;

{$mode objfpc}{$H+}

{ kp-deep-test — local strix wrapper + SARIF 2.1.0 normalize (issue #140 / #169 / #185). }

interface

uses
  Classes, SysUtils;

const
  ExitDeepFail = 1;
  ExitDeepUsage = 2;

type
  TDeepTestOptions = record
    Target: string;
    Scope: string;
    Budget: string;
    Turns: string;
    Instruction: string;
    Help: Boolean;
    UsageError: Boolean;
    MissingFlag: string;
    Unknown: string;
  end;

  TDeepTargetKind = (dtkHost, dtkLocalPath, dtkMissingPath);

function ParseDeepTestArgs(const Args: array of string): TDeepTestOptions;
function ClassifyDeepTarget(const Target: string): TDeepTargetKind;
function FindLatestStrixRun(const Home: string): string;
function NormalizeSarif(const RunDir: string; out Status, TextErr: string;
  out Ok: Boolean): string;
function RunDeepTest(const Opt: TDeepTestOptions; const Home, BinPath: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;

implementation

uses
  fpjson, jsonparser, kpcommon;

const
  UsageLine =
    'uso: kp-deep-test --target ALVO --scope diff|full --budget-usd USD --max-turns N [--instruction TEXTO]';

function NeedVal(const Flag: string; i: Integer; const Args: array of string;
  var UsageError: Boolean; var Unknown: string; out Value: string): Boolean;
begin
  Value := '';
  Result := False;
  if i + 1 > High(Args) then
  begin
    UsageError := True;
    Unknown := Flag;
    Exit;
  end;
  Value := Args[i + 1];
  Result := True;
end;

function ParseDeepTestArgs(const Args: array of string): TDeepTestOptions;
var
  i: Integer;
  V: string;
begin
  Result.Target := '';
  Result.Scope := '';
  Result.Budget := '';
  Result.Turns := '';
  Result.Instruction := '';
  Result.Help := False;
  Result.UsageError := False;
  Result.MissingFlag := '';
  Result.Unknown := '';
  i := 0;
  while i <= High(Args) do
  begin
    if (Args[i] = '-h') or (Args[i] = '--help') then
    begin
      Result.Help := True;
      Exit;
    end
    else if Args[i] = '--target' then
    begin
      if not NeedVal('--target', i, Args, Result.UsageError, Result.Unknown, V) then
        Exit;
      Result.Target := V;
      Inc(i);
    end
    else if Args[i] = '--scope' then
    begin
      if not NeedVal('--scope', i, Args, Result.UsageError, Result.Unknown, V) then
        Exit;
      Result.Scope := V;
      Inc(i);
    end
    else if Args[i] = '--budget-usd' then
    begin
      if not NeedVal('--budget-usd', i, Args, Result.UsageError, Result.Unknown, V) then
        Exit;
      Result.Budget := V;
      Inc(i);
    end
    else if Args[i] = '--max-turns' then
    begin
      if not NeedVal('--max-turns', i, Args, Result.UsageError, Result.Unknown, V) then
        Exit;
      Result.Turns := V;
      Inc(i);
    end
    else if Args[i] = '--instruction' then
    begin
      if not NeedVal('--instruction', i, Args, Result.UsageError, Result.Unknown, V) then
        Exit;
      Result.Instruction := V;
      Inc(i);
    end
    else
    begin
      Result.UsageError := True;
      Result.Unknown := Args[i];
      Exit;
    end;
    Inc(i);
  end;
  if Result.Help then
    Exit;
  if Result.Target = '' then
    Result.MissingFlag := 'target'
  else if Result.Scope = '' then
    Result.MissingFlag := 'scope'
  else if Result.Budget = '' then
    Result.MissingFlag := 'budget-usd'
  else if Result.Turns = '' then
    Result.MissingFlag := 'max-turns';
  if Result.MissingFlag <> '' then
    Result.UsageError := True
  else if (Result.Scope <> 'diff') and (Result.Scope <> 'full') then
  begin
    Result.UsageError := True;
    Result.Unknown := Result.Scope;
    Result.MissingFlag := 'scope-value';
  end;
end;

function LooksLikeFilesystemPath(const T: string): Boolean;
var
  First: Char;
begin
  Result := False;
  if T = '' then
    Exit;
  First := T[1];
  if (First = '/') or (First = '\') then
    Exit(True);
  if (T = '.') or (T = '..') then
    Exit(True);
  if Copy(T, 1, 2) = './' then
    Exit(True);
  if Copy(T, 1, 3) = '../' then
    Exit(True);
  if Copy(T, 1, 2) = '.\' then
    Exit(True);
  if (Length(T) >= 2) and (T[2] = ':') and (UpCase(First) in ['A'..'Z']) then
    Exit(True);
  if Pos('/', T) > 0 then
    Exit(True);
  if Pos('\', T) > 0 then
    Exit(True);
end;

function ClassifyDeepTarget(const Target: string): TDeepTargetKind;
var
  T: string;
begin
  T := Trim(Target);
  if Pos('://', T) > 0 then
    Exit(dtkHost);
  if DirectoryExists(T) or FileExists(T) then
    Exit(dtkLocalPath);
  if LooksLikeFilesystemPath(T) then
    Exit(dtkMissingPath);
  Result := dtkHost;
end;

procedure WalkStrix(const Dir: string; Depth: Integer; var Best: string;
  var BestAge: LongInt);
var
  Info: TSearchRec;
  Child: string;
  Age: LongInt;
  UnderRuns: Boolean;
begin
  if Depth > 7 then
    Exit;
  UnderRuns := CompareText(ExtractFileName(ExcludeTrailingPathDelimiter(Dir)),
    'strix_runs') = 0;
  if FindFirst(IncludeTrailingPathDelimiter(Dir) + '*', faAnyFile, Info) <> 0 then
    Exit;
  try
    repeat
      if (Info.Name = '.') or (Info.Name = '..') then
        Continue;
      if (Info.Attr and faDirectory) = 0 then
        Continue;
      Child := IncludeTrailingPathDelimiter(Dir) + Info.Name;
      if UnderRuns then
      begin
        Age := FileAge(Child);
        if (Best = '') or (Age > BestAge) then
        begin
          Best := ExcludeTrailingPathDelimiter(Child);
          BestAge := Age;
        end;
      end
      else if Depth < 7 then
        WalkStrix(Child, Depth + 1, Best, BestAge);
    until FindNext(Info) <> 0;
  finally
    FindClose(Info);
  end;
end;

function FindLatestStrixRun(const Home: string): string;
var
  BestAge: LongInt;
begin
  Result := '';
  BestAge := -1;
  if (Home = '') or (not DirectoryExists(Home)) then
    Exit;
  WalkStrix(ExcludeTrailingPathDelimiter(Home), 0, Result, BestAge);
end;

function LoadJsonFile(const Path: string; out Data: TJSONData): Boolean;
var
  SL: TStringList;
begin
  Data := nil;
  Result := False;
  if not FileExists(Path) then
    Exit;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    try
      Data := GetJSON(SL.Text);
      Result := Assigned(Data);
    except
      Data := nil;
    end;
  finally
    SL.Free;
  end;
end;

function CopyResultItem(Item: TJSONObject): TJSONObject;
var
  Msg, Piece, Loc: TJSONData;
  MsgObj: TJSONObject;
begin
  Result := TJSONObject.Create;
  if Item.IndexOfName('ruleId') >= 0 then
    Result.Add('ruleId', Item.Find('ruleId').Clone);
  if Item.IndexOfName('level') >= 0 then
    Result.Add('level', Item.Find('level').Clone);
  if Item.IndexOfName('message') >= 0 then
  begin
    Msg := Item.Find('message');
    if Msg is TJSONObject then
    begin
      MsgObj := TJSONObject(Msg);
      if MsgObj.IndexOfName('text') >= 0 then
      begin
        Piece := TJSONObject.Create;
        TJSONObject(Piece).Add('text', MsgObj.Find('text').Clone);
        Result.Add('message', Piece);
      end;
    end
    else
      Result.Add('message', Msg.Clone);
  end;
  if Item.IndexOfName('locations') >= 0 then
  begin
    Loc := Item.Find('locations');
    Result.Add('locations', Loc.Clone);
  end;
end;

function NormalizeSarif(const RunDir: string; out Status, TextErr: string;
  out Ok: Boolean): string;
var
  RunPath, FindingsPath: string;
  RunData, Src, Item: TJSONData;
  RunObj, Root, Tool, Driver, RunWrap: TJSONObject;
  Runs, Results, OutResults: TJSONArray;
  i: Integer;
  StatusVal: TJSONData;
begin
  Result := '';
  Status := '';
  TextErr := '';
  Ok := False;
  RunPath := IncludeTrailingPathDelimiter(RunDir) + 'run.json';
  if not FileExists(RunPath) then
  begin
    TextErr := 'kp-deep-test: run.json ausente em ' + RunDir + LineEnding;
    Exit;
  end;
  if not LoadJsonFile(RunPath, RunData) then
  begin
    TextErr := 'kp-deep-test: run.json ausente em ' + RunDir + LineEnding;
    Exit;
  end;
  try
    if not (RunData is TJSONObject) then
      Exit;
    RunObj := TJSONObject(RunData);
    StatusVal := RunObj.Find('status');
    if Assigned(StatusVal) and not (StatusVal is TJSONNull) then
      Status := StatusVal.AsString;
    if Status = 'completed' then
      TextErr := 'kp-deep-test: run status=completed' + LineEnding
    else if StatusVal = nil then
      TextErr := 'kp-deep-test: run.json sem campo status' + LineEnding
    else
      TextErr := 'kp-deep-test: run status=' + Status +
        ' — NÃO é cobertura completa' + LineEnding;
  finally
    RunData.Free;
  end;

  OutResults := TJSONArray.Create;
  FindingsPath := IncludeTrailingPathDelimiter(RunDir) + 'findings.sarif';
  if FileExists(FindingsPath) and LoadJsonFile(FindingsPath, Src) then
  try
    if Src is TJSONObject then
    begin
      Runs := TJSONObject(Src).Find('runs') as TJSONArray;
      if Assigned(Runs) and (Runs.Count > 0) and (Runs.Items[0] is TJSONObject) then
      begin
        Results := TJSONObject(Runs.Items[0]).Find('results') as TJSONArray;
        if Assigned(Results) then
          for i := 0 to Results.Count - 1 do
            if Results.Items[i] is TJSONObject then
            begin
              Item := CopyResultItem(TJSONObject(Results.Items[i]));
              OutResults.Add(Item);
            end;
      end;
    end;
  finally
    Src.Free;
  end;

  Driver := TJSONObject.Create;
  Driver.Add('name', 'kp-deep-test');
  Driver.Add('informationUri', 'https://github.com/DataBoar/keen-platypus');
  Tool := TJSONObject.Create;
  Tool.Add('driver', Driver);
  RunWrap := TJSONObject.Create;
  RunWrap.Add('tool', Tool);
  RunWrap.Add('results', OutResults);
  Runs := TJSONArray.Create;
  Runs.Add(RunWrap);
  Root := TJSONObject.Create;
  try
    Root.Add('version', '2.1.0');
    Root.Add('$schema', 'https://json.schemastore.org/sarif-2.1.0.json');
    Root.Add('runs', Runs);
    Result := Root.FormatJSON;
    if (Length(Result) > 0) and (Result[Length(Result)] <> #10) then
      Result := Result + LineEnding;
    Ok := True;
  finally
    Root.Free;
  end;
end;

procedure NotifyFinish(const BinPath, Target, Scope, Status: string; Ec: Integer;
  var TextErr: string);
var
  Root, Nb, Combined, Msg: string;
  Code: Integer;
  Exe: string;
begin
  Root := ResolveRepoRoot(BinPath);
  Nb := Trim(KpGetenv('KP_NOTIFY_WEBHOOK_BIN'));
  if Nb = '' then
    Nb := IncludeTrailingPathDelimiter(Root) + 'bin' + PathDelim + 'kp-notify-webhook';
  Exe := '';
  if FileExists(Nb) then
    Exe := Nb
  else
    Exe := Which('kp-notify-webhook');
  if Exe = '' then
  begin
    TextErr := TextErr +
      'kp-deep-test: kp-notify-webhook não instalado — notificação omitida' + LineEnding;
    Exit;
  end;
  Msg := Format('kp-deep-test target=%s scope=%s status=%s exit=%d',
    [Target, Scope, Status, Ec]);
  if not RunCapture(Exe, ['--stage', '5', Msg], 15000, Combined, Code) then
    TextErr := TextErr +
      'kp-deep-test: kp-notify-webhook não configurado ou falhou — continuando (BYO-credentials)' +
      LineEnding;
end;

function RunDeepTest(const Opt: TDeepTestOptions; const Home, BinPath: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  StrixBin, Exe, Combined, RunDir, Status: string;
  Argv: array of string;
  N, Code, StrixEc: Integer;
  SarifOk: Boolean;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  if Opt.Help then
  begin
    TextErr := UsageLine + LineEnding + LineEnding +
      'Flags obrigatórias (sem default silencioso):' + LineEnding +
      '  --target       host/URL (Strix -n) ou caminho local existente (Strix -t);' + LineEnding +
      '                 caminho inexistente com / ou ./ não é tratado como host' + LineEnding +
      '  --scope        diff ou full (--scope-mode)' + LineEnding +
      '  --budget-usd   orçamento USD (--max-budget)' + LineEnding +
      '  --max-turns    limite de turnos (--max-turns)' + LineEnding + LineEnding +
      'Opcional:' + LineEnding +
      '  --instruction  instrução livre (--instruction)' + LineEnding + LineEnding +
      'Saída: SARIF 2.1.0 normalizado no stdout; status do run e avisos no stderr.' +
      LineEnding;
    Exit;
  end;
  if Opt.UsageError then
  begin
    if Opt.MissingFlag = 'scope-value' then
      TextErr := 'kp-deep-test: --scope deve ser diff ou full (recebido: ' +
        Opt.Unknown + ')' + LineEnding
    else if Opt.MissingFlag <> '' then
      TextErr := 'kp-deep-test: --' + Opt.MissingFlag +
        ' é obrigatório (sem default silencioso)' + LineEnding
    else if Opt.Unknown <> '' then
    begin
      TextErr := 'kp-deep-test: argumento desconhecido: ' + Opt.Unknown + LineEnding;
      TextErr := TextErr + UsageLine + LineEnding;
    end
    else
      TextErr := UsageLine + LineEnding;
    ExitCode := ExitDeepUsage;
    Exit(False);
  end;

  case ClassifyDeepTarget(Opt.Target) of
    dtkMissingPath:
    begin
      TextErr := 'kp-deep-test: --target parece um caminho local mas não existe: ' +
        Opt.Target + ' (não tratado como host)' + LineEnding;
      ExitCode := ExitDeepUsage;
      Exit(False);
    end;
    dtkLocalPath:
      TextErr := TextErr + 'kp-deep-test: modo white-box (-t)' + LineEnding;
    else
      TextErr := TextErr + 'kp-deep-test: modo black-box (-n)' + LineEnding;
  end;

  StrixBin := Trim(KpGetenv('KP_DEEP_TEST_STRIX_BIN'));
  if StrixBin = '' then
    StrixBin := 'strix';
  Exe := Which(StrixBin);
  if Exe = '' then
  begin
    TextErr := 'kp-deep-test: binário strix não encontrado (' + StrixBin + ')' + LineEnding;
    ExitCode := ExitDeepFail;
    Exit(False);
  end;

  N := 9;
  if Opt.Instruction <> '' then
    N := 11;
  SetLength(Argv, N);
  if ClassifyDeepTarget(Opt.Target) = dtkLocalPath then
    Argv[0] := '-t'
  else
    Argv[0] := '-n';
  Argv[1] := '--target';
  Argv[2] := Opt.Target;
  Argv[3] := '--scope-mode';
  Argv[4] := Opt.Scope;
  Argv[5] := '--max-budget';
  Argv[6] := Opt.Budget;
  Argv[7] := '--max-turns';
  Argv[8] := Opt.Turns;
  if Opt.Instruction <> '' then
  begin
    Argv[9] := '--instruction';
    Argv[10] := Opt.Instruction;
  end;

  StrixEc := 0;
  if not RunCapture(Exe, Argv, 0, Combined, Code) then
  begin
    StrixEc := Code;
    TextErr := TextErr + 'kp-deep-test: engine Strix saiu com código ' +
      IntToStr(Code) + LineEnding;
  end;

  RunDir := FindLatestStrixRun(Home);
  if RunDir = '' then
  begin
    TextErr := TextErr +
      'kp-deep-test: nenhum strix_runs/<run> encontrado sob $HOME (mesma resolução do strix-watch)' +
      LineEnding;
    if StrixEc = 0 then
      ExitCode := ExitDeepFail
    else
      ExitCode := StrixEc;
    NotifyFinish(BinPath, Opt.Target, Opt.Scope, 'desconhecido', ExitCode, TextErr);
    Exit(False);
  end;

  TextOut := NormalizeSarif(RunDir, Status, Combined, SarifOk);
  TextErr := TextErr + Combined;
  if not SarifOk then
  begin
    if StrixEc = 0 then
      ExitCode := ExitDeepFail
    else
      ExitCode := StrixEc;
    if Status = '' then
      Status := 'desconhecido';
    NotifyFinish(BinPath, Opt.Target, Opt.Scope, Status, ExitCode, TextErr);
    Exit(False);
  end;
  if Status = '' then
    Status := 'desconhecido';
  if StrixEc <> 0 then
    ExitCode := StrixEc
  else
    ExitCode := 0;
  NotifyFinish(BinPath, Opt.Target, Opt.Scope, Status, ExitCode, TextErr);
  Result := ExitCode = 0;
end;

end.
