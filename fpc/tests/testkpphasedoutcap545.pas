unit testkpphasedoutcap545;

{$mode objfpc}{$H+}

{ Tarefa 5.45 (keen-platypus#533), revisão de 03/dez do desenho (contrato 13, "Teto da saída de cada filho da
  pool"): KP_REVIEW_PHASED_MAX_OUTPUT_BYTES. D5.45-32. O stub zero-phased despeja KP_ZERO_STUB_FLOOD_BYTES no
  stdout e depois dorme, quando o perfil é KP_ZERO_STUB_FLOOD_PROVIDER ou o prompt tem KP_ZERO_STUB_FLOOD_MATCH. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedOutCap545 = class(TTestCase)
  protected
    procedure TearDown; override;
  published
    procedure TestD54532ParseMaxOutputBytes;
    procedure TestD54532PoolKillsTheFloodingChild;
    procedure TestD54532LadderFloodIsHarnessError;
    procedure TestD54532ValidAnswerThenFloodFails;
    procedure TestD54532ExactCapIsRead;
  end;

implementation

uses
  BaseUnix, fpjson, jsonparser, kpcommon, kptesttmp, kpphasedrunstate, kpphasedcall, kpphasedprofiles,
  kpphasedclaims, kpphasedladderstep, kpphasedladderasync, kpphasedllmpool;

const
  ProvFlood = '{"providers":[' +
    '{"name":"p1","baseUrl":"http://127.0.0.1:8091/v1","model":"llama3","active":true},' +
    '{"name":"p2","baseUrl":"http://127.0.0.1:8092/v1","model":"qwen3"}]}';
  EnvNames: array[0..11] of string = ('KP_HARNESS_CMD', 'KP_HARNESS_TRANSPORT', 'KP_ZERO_STUB_LOG',
    'KP_ZERO_STUB_PROVIDERS', 'KP_ZERO_STUB_CLAIMS', 'KP_ZERO_STUB_FLOOD_BYTES', 'KP_ZERO_STUB_FLOOD_PROVIDER',
    'KP_ZERO_STUB_FLOOD_MATCH', 'KP_ZERO_STUB_FLOOD_SLEEP_S', 'KP_REVIEW_PHASED_MAX_OUTPUT_BYTES',
    'KP_ZERO_STUB_FLOOD_AFTER', 'KP_ZERO_STUB_PAD_TO');

type
  TFloodEnv = record
    Saved: array[0..11] of string;
    Dir: string;
  end;

procedure EnvBegin(var E: TFloodEnv);
var
  i: Integer;
begin
  for i := 0 to High(EnvNames) do
    E.Saved[i] := KpGetenv(EnvNames[i]);
  E.Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-545o-' + IntToStr(GetProcessID) + '-' +
    IntToStr(Random(999999));
  ForceDirectories(E.Dir);
  KpSetEnv('KP_HARNESS_CMD', ExpandFileName('../../tests/fixtures/bin-stubs/zero-phased'));
  KpSetEnv('KP_HARNESS_TRANSPORT', 'exec');
  KpSetEnv('KP_ZERO_STUB_LOG', E.Dir + '/zero.jsonl');
  KpSetEnv('KP_ZERO_STUB_PROVIDERS', ProvFlood);
  KpSetEnv('KP_ZERO_STUB_CLAIMS', 'NO_CLAIMS');
  KpSetEnv('KP_ZERO_STUB_FLOOD_BYTES', '70000');
  KpSetEnv('KP_ZERO_STUB_FLOOD_PROVIDER', '');
  KpSetEnv('KP_ZERO_STUB_FLOOD_MATCH', '');
  KpSetEnv('KP_ZERO_STUB_FLOOD_SLEEP_S', '30');
  KpSetEnv('KP_REVIEW_PHASED_MAX_OUTPUT_BYTES', '65536');
  KpSetEnv('KP_ZERO_STUB_FLOOD_AFTER', '');
  KpSetEnv('KP_ZERO_STUB_PAD_TO', '');
  ResetPhasedRunState;
end;

procedure EnvEnd(var E: TFloodEnv);
var
  i: Integer;
begin
  for i := 0 to High(EnvNames) do
    KpSetEnv(EnvNames[i], E.Saved[i]);
  ResetPhasedRunState;
  if E.Dir <> '' then
    RemoveTestTree(E.Dir);
end;

function StubPids(const Dir: string): TStrArr;
var
  SL: TStringList;
  i: Integer;
  D: TJSONData;
begin
  Result := nil;
  SL := TStringList.Create;
  try
    if FileExists(Dir + '/zero.jsonl') then
      SL.LoadFromFile(Dir + '/zero.jsonl');
    for i := 0 to SL.Count - 1 do
    begin
      if Trim(SL[i]) = '' then
        Continue;
      D := GetJSON(SL[i]);
      try
        SetLength(Result, Length(Result) + 1);
        Result[High(Result)] := IntToStr(TJSONObject(D).Get('pid', 0));
      finally
        D.Free;
      end;
    end;
  finally
    SL.Free;
  end;
end;

function PidAlive(Pid: Integer): Boolean;
var
  SL: TStringList;
  Line: string;
  p: Integer;
begin
  Result := False;
  if (Pid <= 0) or not FileExists('/proc/' + IntToStr(Pid) + '/stat') then
    Exit;
  SL := TStringList.Create;
  try
    try
      SL.LoadFromFile('/proc/' + IntToStr(Pid) + '/stat');
    except
      Exit(False);
    end;
    if SL.Count = 0 then
      Exit(False);
    Line := SL[0];
    p := LastDelimiter(')', Line);
    if (p > 0) and (p + 2 <= Length(Line)) then
      Result := not (Line[p + 2] in ['Z', 'X'])
    else
      Result := True;
  finally
    SL.Free;
  end;
end;

function AlivePids(const Pids: TStrArr): string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(Pids) do
    if PidAlive(StrToIntDef(Pids[i], 0)) then
      Result := Result + ' ' + Pids[i];
end;

procedure KillPids(const Pids: TStrArr);
var
  i: Integer;
begin
  for i := 0 to High(Pids) do
    if PidAlive(StrToIntDef(Pids[i], 0)) then
      fpKill(StrToIntDef(Pids[i], 0), SIGKILL);
end;

procedure TTestPhasedOutCap545.TearDown;
begin
  ResetPhasedRunState;
end;

{ D5.45-32: 65536..67108864, default 8 MiB }
procedure TTestPhasedOutCap545.TestD54532ParseMaxOutputBytes;
var
  Saved: string;
begin
  Saved := KpGetenv('KP_REVIEW_PHASED_MAX_OUTPUT_BYTES');
  try
    KpSetEnv('KP_REVIEW_PHASED_MAX_OUTPUT_BYTES', '');
    AssertEquals('empty', 8388608, PhasedMaxOutputBytes);
    KpSetEnv('KP_REVIEW_PHASED_MAX_OUTPUT_BYTES', 'abc');
    AssertEquals('invalid', 8388608, PhasedMaxOutputBytes);
    KpSetEnv('KP_REVIEW_PHASED_MAX_OUTPUT_BYTES', '65535');
    AssertEquals('below the floor', 8388608, PhasedMaxOutputBytes);
    KpSetEnv('KP_REVIEW_PHASED_MAX_OUTPUT_BYTES', '65536');
    AssertEquals('floor', 65536, PhasedMaxOutputBytes);
    KpSetEnv('KP_REVIEW_PHASED_MAX_OUTPUT_BYTES', ' 67108864 ');
    AssertEquals('ceiling', 67108864, PhasedMaxOutputBytes);
    KpSetEnv('KP_REVIEW_PHASED_MAX_OUTPUT_BYTES', '67108865');
    AssertEquals('above the ceiling', 8388608, PhasedMaxOutputBytes);
    KpSetEnv('KP_REVIEW_PHASED_MAX_OUTPUT_BYTES', '100');
    AssertEquals('100', 8388608, PhasedMaxOutputBytes);
    KpSetEnv('KP_REVIEW_PHASED_MAX_OUTPUT_BYTES', '999999999');
    AssertEquals('999999999', 8388608, PhasedMaxOutputBytes);
  finally
    KpSetEnv('KP_REVIEW_PHASED_MAX_OUTPUT_BYTES', Saved);
  end;
end;

{ D5.45-32: P = 2, a child writes 70 000 bytes and sleeps 30 s beside a normal job: the flooding child is killed
  long before its 60 s timeout, its output is dropped unread and its exit is never the timeout 124; the other
  job ends normally; no child stays alive. }
procedure TTestPhasedOutCap545.TestD54532PoolKillsTheFloodingChild;
var
  E: TFloodEnv;
  Jobs: array of TLlmHarnessJob;
  Results: TLlmHarnessJobResults;
  Peak, i: Integer;
  T0: QWord;
  Pids: TStrArr;
begin
  EnvBegin(E);
  Pids := nil;
  try
    KpSetEnv('KP_ZERO_STUB_FLOOD_MATCH', 'FLOOD-ME');
    SetLength(Jobs, 2);
    for i := 0 to 1 do
    begin
      Jobs[i] := Default(TLlmHarnessJob);
      Jobs[i].Profile := 'p1';
      Jobs[i].Cwd := ExpandFileName('../..');
      Jobs[i].TimeoutMs := 60000;
    end;
    Jobs[0].Prompt := 'Stage CANDIDATES FLOOD-ME';
    Jobs[1].Prompt := 'Stage CANDIDATES normal';
    T0 := GetTickCount64;
    AssertTrue('pool ran', RunLlmHarnessPool(Jobs, 2, Results, Peak));
    AssertTrue('killed before its timeout (took ' + IntToStr(GetTickCount64 - T0) + ' ms)',
      GetTickCount64 - T0 < 15000);
    AssertFalse('the flooding job failed', Results[0].Ok);
    AssertTrue('never the timeout code', Results[0].Code <> 124);
    AssertEquals('the truncated output is dropped unread', '', Results[0].Raw);
    AssertTrue('the other job ended normally', Results[1].Ok);
    Sleep(200);
    Pids := StubPids(E.Dir);
    AssertEquals('two children', 2, Length(Pids));
    AssertEquals('children alive', '', AlivePids(Pids));
  finally
    KillPids(Pids);
    EnvEnd(E);
  end;
end;

{ D5.45-32: on the ladder, the overflow is a harness_error with its own message, never a timeout, no 5.44
  retry, and the ladder goes to the next tier }
procedure TTestPhasedOutCap545.TestD54532LadderFloodIsHarnessError;
var
  E: TFloodEnv;
  Log: TStringList;
  A: TLadderAsync;
  Names, Pids: TStrArr;
  Seq, n: Integer;
  T0: QWord;
begin
  EnvBegin(E);
  Log := TStringList.Create;
  Pids := nil;
  try
    KpSetEnv('KP_ZERO_STUB_FLOOD_PROVIDER', 'p1');
    GPhasedParallel := 2;
    SetLength(Names, 2);
    Names[0] := 'p1';
    Names[1] := 'p2';
    Seq := 0;
    T0 := GetTickCount64;
    LadderAsyncInit(A);
    LadderAsyncStart(A, 1, 1, 'candidates lote 1/1 a.py', Names, ParseProviderProfiles(ProvFlood), nil, False,
      ExpandFileName('../..'), 'Stage CANDIDATES for a.py', '', '', '', 'new', '', '', 'kp-545o', 60, 0, Log,
      lakAny, Seq);
    n := 0;
    while (not LadderAsyncTick(A, Seq)) and (n < 600) do
    begin
      Sleep(25);
      Inc(n);
    end;
    AssertTrue('ended long before the 60 s timeout', GetTickCount64 - T0 < 15000);
    AssertTrue('answered by the next tier: ' + Log.Text, A.Succeeded);
    AssertEquals('p2', A.UsedProfile);
    AssertTrue('the overflow message: ' + Log.Text, Pos('saída do harness passou de 65536 bytes', Log.Text) > 0);
    AssertEquals('no 5.44 retry', 0, Pos('nova tentativa', Log.Text));
    AssertEquals('no cut by the cap', 0, Pos('cortada pelo teto', Log.Text));
    AssertEquals('the class', 'harness_error', CallFailureClass('saída do harness passou de 65536 bytes', 1, False));
    AssertEquals('two tier calls', 2, Length(GTierCalls));
    AssertFalse('p1 failed', GTierCalls[0].Ok);
    LadderAsyncCancel(A);
    Sleep(200);
    Pids := StubPids(E.Dir);
    AssertEquals('children alive', '', AlivePids(Pids));
  finally
    KillPids(Pids);
    Log.Free;
    EnvEnd(E);
  end;
end;

function RunOne(const Prompt: string; out Res: TLlmHarnessJobResults): QWord;
var
  Jobs: array of TLlmHarnessJob;
  Peak: Integer;
  T0: QWord;
begin
  SetLength(Jobs, 1);
  Jobs[0] := Default(TLlmHarnessJob);
  Jobs[0].Profile := 'p1';
  Jobs[0].Cwd := ExpandFileName('../..');
  Jobs[0].TimeoutMs := 60000;
  Jobs[0].Prompt := Prompt;
  T0 := GetTickCount64;
  RunLlmHarnessPool(Jobs, 2, Res, Peak);
  Result := GetTickCount64 - T0;
end;

{ D5.45-32: a valid final answer followed by the flood also fails: the truncated output is never read }
procedure TTestPhasedOutCap545.TestD54532ValidAnswerThenFloodFails;
var
  E: TFloodEnv;
  Res: TLlmHarnessJobResults;
  Ms: QWord;
  Pids: TStrArr;
begin
  EnvBegin(E);
  Pids := nil;
  try
    KpSetEnv('KP_ZERO_STUB_FLOOD_MATCH', 'FLOOD-ME');
    KpSetEnv('KP_ZERO_STUB_FLOOD_AFTER', '1');
    Ms := RunOne('Stage CANDIDATES FLOOD-ME', Res);
    AssertTrue('killed before its sleep ends (' + IntToStr(Ms) + ' ms)', Ms < 15000);
    AssertFalse('the answer before the flood is not taken', Res[0].Ok);
    AssertEquals('nothing is read', '', Res[0].Raw);
    Sleep(200);
    Pids := StubPids(E.Dir);
    AssertEquals('children alive', '', AlivePids(Pids));
  finally
    KillPids(Pids);
    EnvEnd(E);
  end;
end;

{ D5.45-32, the edge: exactly the cap of valid output is read normally }
procedure TTestPhasedOutCap545.TestD54532ExactCapIsRead;
var
  E: TFloodEnv;
  Res: TLlmHarnessJobResults;
begin
  EnvBegin(E);
  try
    KpSetEnv('KP_ZERO_STUB_FLOOD_BYTES', '0');
    KpSetEnv('KP_ZERO_STUB_PAD_TO', '65536');
    RunOne('Stage CANDIDATES edge', Res);
    AssertEquals('the whole output, exactly the cap', 65536, Length(Res[0].Raw));
    AssertTrue('read as an answer', Res[0].Ok);
    KpSetEnv('KP_ZERO_STUB_PAD_TO', '65537');
    RunOne('Stage CANDIDATES edge', Res);
    AssertFalse('one byte past the cap', Res[0].Ok);
    AssertEquals('', Res[0].Raw);
  finally
    EnvEnd(E);
  end;
end;

initialization
  RegisterTest(TTestPhasedOutCap545);
end.
