unit testkpphasedprobe545;

{$mode objfpc}{$H+}

{ Tarefa 5.45 (keen-platypus#533), revisão de 03/dez do desenho (contrato 13, "A sonda na pool"): a sonda é
  marcada na própria escada (TLadderContext.IsProbe), ocupa o canal P e tem um tick sem laço; o job, o slot e os
  GLast* vêm da escada. D5.45-20, 22, 28, 29 e 30. Os testes com processo usam o stub zero-phased pelo transporte
  exec (KP_ZERO_STUB_SLEEP_MAP dá a latência por prompt; o .end do log do stub, o fim de cada chamada). }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedProbe545 = class(TTestCase)
  protected
    procedure TearDown; override;
  published
    procedure TestD54528ProbeCapRetryTierCallsOnItsLadder;
    procedure TestD54528ProbeLeavesNoCallState;
    procedure TestD54530TickWithoutLoop;
    procedure TestD54530ProbeSkippedFromItsAttempted;
    procedure TestD54530StartWithP1Raises;
    procedure TestD54530RaiseAfterStartLeavesNoChild;
    procedure TestD54529ProbeHoldsChannelP;
    procedure TestD54529StageTwoWaitsForProbe;
    procedure TestD54522JobSlotFromTheLadder;
  end;

implementation

uses
  BaseUnix, fpjson, jsonparser, kpcommon, kptesttmp, kpharnessacp, kpphasedargs, kpphaseddiff, kpphasedmatrix,
  kpphasedbatch, kpphasedclaims, kpphasedprofiles, kpphasedreport, kpphasedrunstate, kpphasedcall, kpphasedlog,
  kpphasedladder, kpphasedladderstep, kpphasedladderasync, kpphasedprobe, kpphasedstage2coord;

const
  { x1 external (https), p1 and p2 local }
  ProvProbe = '{"providers":[' +
    '{"name":"x1","baseUrl":"https://x1.invalid/v1","model":"llama3","active":true},' +
    '{"name":"p1","baseUrl":"http://127.0.0.1:8091/v1","model":"llama3"},' +
    '{"name":"p2","baseUrl":"http://127.0.0.1:8092/v1","model":"qwen3"}]}';
  EnvNames: array[0..12] of string = ('KP_HARNESS_CMD', 'KP_HARNESS_TRANSPORT', 'KP_ZERO_STUB_LOG',
    'KP_ZERO_STUB_PROVIDERS', 'KP_ZERO_STUB_CLAIMS', 'KP_ZERO_STUB_SLEEP_PROVIDER', 'KP_ZERO_STUB_SLEEP_S',
    'KP_ZERO_STUB_SLEEP_MAP', 'KP_REVIEW_PHASED_CALL_CAP_PCT', 'KP_REVIEW_PHASED_PROBE_CAP_PCT',
    'KP_ZERO_STUB_SLEEP_TIMES', 'KP_HARNESS_SESSION_EVENTS', 'KP_PROXY_REQUESTS_DB');

type
  EProbeTurnTest = class(Exception);

  TProbeEnv = record
    Saved: array[0..12] of string;
    Dir, Redact: string;
  end;

  TCallSpan = record
    Pid: Integer;
    Stage, Skill: string;
    T0, T1: Double;
  end;
  TCallSpans = array of TCallSpan;

var
  GClockMs: QWord = 0;

function FrozenClock: QWord;
begin
  Result := GClockMs;
end;

procedure EnvBegin(var E: TProbeEnv; const SleepMap: string);
var
  i: Integer;
begin
  for i := 0 to High(EnvNames) do
    E.Saved[i] := KpGetenv(EnvNames[i]);
  E.Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-545p-' + IntToStr(GetProcessID) + '-' +
    IntToStr(Random(999999));
  ForceDirectories(E.Dir);
  KpSetEnv('KP_HARNESS_CMD', ExpandFileName('../../tests/fixtures/bin-stubs/zero-phased'));
  KpSetEnv('KP_HARNESS_TRANSPORT', 'exec');
  KpSetEnv('KP_ZERO_STUB_LOG', E.Dir + '/zero.jsonl');
  KpSetEnv('KP_ZERO_STUB_PROVIDERS', ProvProbe);
  KpSetEnv('KP_ZERO_STUB_CLAIMS', 'NO_CLAIMS');
  KpSetEnv('KP_ZERO_STUB_SLEEP_PROVIDER', '');
  KpSetEnv('KP_ZERO_STUB_SLEEP_S', '');
  KpSetEnv('KP_ZERO_STUB_SLEEP_MAP', SleepMap);
  { the two caps differ whatever the defaults are (D5.45-28) }
  KpSetEnv('KP_REVIEW_PHASED_CALL_CAP_PCT', '50');
  KpSetEnv('KP_REVIEW_PHASED_PROBE_CAP_PCT', '10');
  KpSetEnv('KP_ZERO_STUB_SLEEP_TIMES', '');
  KpSetEnv('KP_HARNESS_SESSION_EVENTS', '');
  KpSetEnv('KP_PROXY_REQUESTS_DB', '');
  E.Redact := GRedactBin;
  GRedactBin := '/bin/cat';
  ResetPhasedRunState;
end;

procedure EnvEnd(var E: TProbeEnv);
var
  i: Integer;
begin
  for i := 0 to High(EnvNames) do
    KpSetEnv(EnvNames[i], E.Saved[i]);
  GRedactBin := E.Redact;
  SetPhasedClock(nil);
  ResetPhasedRunState;
  if E.Dir <> '' then
    RemoveTestTree(E.Dir);
end;

function ReadJsonLines(const Path: string): TStringList;
begin
  Result := TStringList.Create;
  if FileExists(Path) then
    Result.LoadFromFile(Path);
end;

{ every exec call of the stub, with its start (zero.jsonl) and its end (zero.jsonl.end), joined by pid }
function StubSpans(const Dir: string): TCallSpans;
var
  SL, SE: TStringList;
  i, j: Integer;
  D: TJSONData;
  O: TJSONObject;
begin
  Result := nil;
  SL := ReadJsonLines(Dir + '/zero.jsonl');
  SE := ReadJsonLines(Dir + '/zero.jsonl.end');
  try
    for i := 0 to SL.Count - 1 do
    begin
      if Trim(SL[i]) = '' then
        Continue;
      D := GetJSON(SL[i]);
      try
        O := TJSONObject(D);
        SetLength(Result, Length(Result) + 1);
        Result[High(Result)].Pid := O.Get('pid', 0);
        Result[High(Result)].Stage := O.Get('stage', '');
        Result[High(Result)].Skill := O.Get('skill_line', '');
        Result[High(Result)].T0 := O.Get('t', 0.0);
        Result[High(Result)].T1 := 1E12;
      finally
        D.Free;
      end;
    end;
    for i := 0 to SE.Count - 1 do
    begin
      if Trim(SE[i]) = '' then
        Continue;
      D := GetJSON(SE[i]);
      try
        O := TJSONObject(D);
        for j := 0 to High(Result) do
          if Result[j].Pid = O.Get('pid', 0) then
            Result[j].T1 := O.Get('t', 0.0);
      finally
        D.Free;
      end;
    end;
  finally
    SL.Free;
    SE.Free;
  end;
end;

{ the probe prompt starts 'Responda s' + 'ó com…' (ASCII prefix: fpjson may not give the ó back as UTF-8) }
function IsProbeSpan(const S: TCallSpan): Boolean;
begin
  Result := Pos('Responda s', S.Skill) = 1;
end;

{ the most calls alive at once among Spans (Probe: -1 = any, 0 = only lots, 1 = only the probe), at the start
  instants inside [Lo, Hi) }
function PeakAlive(const Spans: TCallSpans; Lo, Hi: Double; OnlyLots: Boolean): Integer;
var
  i, j, n: Integer;
  t: Double;
begin
  Result := 0;
  for i := 0 to High(Spans) do
  begin
    t := Spans[i].T0 + 0.01;
    if (t < Lo) or (t >= Hi) then
      Continue;
    n := 0;
    for j := 0 to High(Spans) do
    begin
      if OnlyLots and IsProbeSpan(Spans[j]) then
        Continue;
      if (Spans[j].T0 <= t) and (t < Spans[j].T1) then
        Inc(n);
    end;
    if n > Result then
      Result := n;
  end;
end;

function PidAlive(Pid: Integer): Boolean;
var
  SL: TStringList;
  Line: string;
  p: Integer;
begin
  Result := False;
  if not FileExists('/proc/' + IntToStr(Pid) + '/stat') then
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

procedure KillSpans(const Spans: TCallSpans);
var
  i: Integer;
begin
  for i := 0 to High(Spans) do
    if (Spans[i].Pid > 0) and PidAlive(Spans[i].Pid) then
      fpKill(Spans[i].Pid, SIGKILL);
end;

function ProbeCtx(IsProbe: Boolean; Log: TStringList): TLadderContext;
begin
  Result := Default(TLadderContext);
  Result.StageLabel := 'candidates lote 1/1 a.py';
  if IsProbe then
    Result.StageLabel := 'sonda';
  SetLength(Result.Names, 1);
  Result.Names[0] := 'x1';
  Result.Profiles := ParseProviderProfiles(ProvProbe);
  Result.AllowExternal := True;
  Result.Prompt := 'Stage CANDIDATES for a.py';
  Result.TimeoutS := 900;
  Result.Acp := nil;
  Result.Log := Log;
  Result.IsProbe := IsProbe;
end;

procedure TTestPhasedProbe545.TearDown;
begin
  GCallsOn := False;
  GCalls := nil;
  Stage2PoolTurnHook := nil;
  SetPhasedClock(nil);
  ResetPhasedRunState;
end;

{ D5.45-28: the cap, the 5.44 retry and the Probe mark of GTierCalls come from Ctx.IsProbe; both cuts count in
  GCappedCalls. Unit, no process, the budget clock frozen. }
procedure TTestPhasedProbe545.TestD54528ProbeCapRetryTierCallsOnItsLadder;
var
  E: TProbeEnv;
  Log: TStringList;
  CP, CQ: TLadderContext;
  UP, UQ: TLadderCursor;
  SP, SQ: TLadderCallSpec;
  Res: TCallResult;
  Fmt: Integer;
  Ok, Stop: Boolean;
begin
  EnvBegin(E, '');
  Log := TStringList.Create;
  try
    GClockMs := 0;
    SetPhasedClock(@FrozenClock);
    SetPhasedBudgetMs(100000);
    AssertTrue('the two caps differ', PhasedCallCapS(True) <> PhasedCallCapS(False));
    CP := ProbeCtx(True, Log);
    CQ := ProbeCtx(False, Log);
    LadderInit(UP);
    LadderInit(UQ);
    AssertTrue('probe call', LadderNext(CP, UP, SP) = lsCall);
    AssertTrue('question call', LadderNext(CQ, UQ, SQ) = lsCall);
    AssertEquals('probe cap', PhasedCallCapS(True), SP.CapS);
    AssertEquals('question cap', PhasedCallCapS(False), SQ.CapS);
    { both cut by their cap: a timeout (124) on a cap-bound call }
    Res := Default(TCallResult);
    Res.Ok := False;
    Res.Code := 124;
    Res.ErrMsg := 'timeout';
    Res.Secs := 1;
    Fmt := 0;
    LadderApply(CP, UP, SP, Res, lakAny, Fmt, 'exec', Ok, Stop);
    LadderApply(CQ, UQ, SQ, Res, lakAny, Fmt, 'exec', Ok, Stop);
    AssertFalse('the probe never retries', UP.RetryNow);
    AssertTrue('the question retries once', UQ.RetryNow);
    AssertEquals('both cuts count in capped_calls', 2, GCappedCalls);
    AssertEquals('two tier calls', 2, Length(GTierCalls));
    AssertTrue('the probe call is marked Probe', GTierCalls[0].Probe);
    AssertFalse('the question call is not', GTierCalls[1].Probe);
  finally
    Log.Free;
    EnvEnd(E);
  end;
end;

{ D5.45-20 and D5.45-28 (process): in the pool, the probe ladder (channel P) writes no calls[] item, no GLast* and
  no sent prompt, while GCallsOn stays the switch of the run; a question ladder writes them. }
procedure TTestPhasedProbe545.TestD54528ProbeLeavesNoCallState;
var
  E: TProbeEnv;
  Log: TStringList;
  A: TLadderAsync;
  Names: TStrArr;
  Seq, n: Integer;
begin
  EnvBegin(E, '');
  Log := TStringList.Create;
  try
    GPhasedParallel := 2;
    GCallsOn := True;
    GCalls := nil;
    GLastCallMade := False;
    GLastSentPrompt := '';
    SetLength(Names, 1);
    Names[0] := 'p1';
    Seq := 0;
    LadderAsyncInit(A);
    LadderAsyncStart(A, 0, 2, 'sonda', Names, ParseProviderProfiles(ProvProbe), nil, False, ExpandFileName('../..'),
      PhasedProbePromptText, '', '', '', 'new', '', '', 'kp-545p', 60, 0, Log, lakAny, Seq, True);
    n := 0;
    while (not LadderAsyncTick(A, Seq)) and (n < 400) do
    begin
      Sleep(25);
      Inc(n);
    end;
    AssertTrue('probe answered', A.Succeeded);
    AssertEquals('the probe is out of calls[]', 0, Length(GCalls));
    AssertTrue('GCallsOn untouched by the probe', GCallsOn);
    AssertFalse('GLastCallMade untouched by the probe', GLastCallMade);
    AssertEquals('GLastSentPrompt untouched by the probe', '', GLastSentPrompt);
    AssertEquals('no sent prompt noted on channel P', '', PhasedSentPrompt(1));
    AssertEquals('one tier call', 1, Length(GTierCalls));
    AssertTrue('marked Probe', GTierCalls[0].Probe);
    LadderAsyncCancel(A);
    LadderAsyncInit(A);
    LadderAsyncStart(A, 1, 1, 'candidates lote 1/1 a.py', Names, ParseProviderProfiles(ProvProbe), nil, False,
      ExpandFileName('../..'), 'Stage CANDIDATES for a.py', '', '', '', 'new', '', '', 'kp-545p', 60, 0, Log,
      lakClaims, Seq);
    n := 0;
    while (not LadderAsyncTick(A, Seq)) and (n < 400) do
    begin
      Sleep(25);
      Inc(n);
    end;
    AssertEquals('the question is in calls[]', 1, Length(GCalls));
    AssertTrue('GLastCallMade by the question', GLastCallMade);
    AssertFalse('the question call is not Probe', GTierCalls[1].Probe);
    LadderAsyncCancel(A);
  finally
    Log.Free;
    EnvEnd(E);
  end;
end;

{ D5.45-30: one tick, never a loop and never a wait on the probe child }
procedure TTestPhasedProbe545.TestD54530TickWithoutLoop;
var
  E: TProbeEnv;
  Log: TStringList;
  P: TParallelProbe;
  Names: TStrArr;
  Seq, n: Integer;
  T0: QWord;
  Spans: TCallSpans;
  Done: Boolean;
begin
  EnvBegin(E, '[["' + PhasedProbePromptText + '", 2]]');
  Log := TStringList.Create;
  Spans := nil;
  try
    GPhasedParallel := 2;
    GCallsOn := True;
    SetLength(Names, 1);
    Names[0] := 'p1';
    Seq := 0;
    ParallelProbeInit(P);
    ParallelProbeStart(P, Names, ParseProviderProfiles(ProvProbe), nil, False, ExpandFileName('../..'),
      PhasedProbePromptText, '', 'kp-545p', 60, 0, Seq, Log);
    n := 0;
    repeat
      Sleep(25);
      Inc(n);
      Spans := StubSpans(E.Dir);
    until (Length(Spans) > 0) or (n > 200);
    AssertEquals('the probe child started', 1, Length(Spans));
    T0 := GetTickCount64;
    Done := ParallelProbeTick(P, Seq);
    AssertTrue('the tick came back in under 200 ms', GetTickCount64 - T0 < 200);
    AssertFalse('the probe is still running', Done);
    AssertTrue('the probe child is still alive', PidAlive(Spans[0].Pid));
    n := 0;
    repeat
      Sleep(50);
      Inc(n);
      Done := ParallelProbeTick(P, Seq);
    until Done or (n > 200);
    AssertTrue('the next ticks end the probe', Done);
    AssertEquals('GProbe', 'ok', GProbe.Result);
  finally
    ParallelProbeCancel(P);
    KillSpans(Spans);
    Log.Free;
    EnvEnd(E);
  end;
end;

{ D5.45-30: an external-only probe without --allow-external-tier made no call: skipped, even when a lot of the
  same run already made one (GLastCallMade) }
procedure TTestPhasedProbe545.TestD54530ProbeSkippedFromItsAttempted;
var
  E: TProbeEnv;
  Log: TStringList;
  P: TParallelProbe;
  Names: TStrArr;
  Seq, n: Integer;
begin
  EnvBegin(E, '');
  Log := TStringList.Create;
  try
    GPhasedParallel := 2;
    GLastCallMade := True;
    SetLength(Names, 1);
    Names[0] := 'x1';
    Seq := 0;
    ParallelProbeInit(P);
    ParallelProbeStart(P, Names, ParseProviderProfiles(ProvProbe), nil, False, ExpandFileName('../..'),
      PhasedProbePromptText, '', 'kp-545p', 60, 0, Seq, Log);
    n := 0;
    while (not ParallelProbeTick(P, Seq)) and (n < 100) do
    begin
      Sleep(20);
      Inc(n);
    end;
    AssertEquals('skipped, from the probe''s own Attempted', 'skipped', GProbe.Result);
  finally
    ParallelProbeCancel(P);
    Log.Free;
    EnvEnd(E);
  end;
end;

{ D5.45-30: the pool probe needs the exec pool (channel P >= 2) }
procedure TTestPhasedProbe545.TestD54530StartWithP1Raises;
var
  E: TProbeEnv;
  Log: TStringList;
  P: TParallelProbe;
  Names: TStrArr;
  Seq: Integer;
  Raised: Boolean;
begin
  EnvBegin(E, '');
  Log := TStringList.Create;
  try
    GPhasedParallel := 1;
    SetLength(Names, 1);
    Names[0] := 'p1';
    Seq := 0;
    ParallelProbeInit(P);
    Raised := False;
    try
      ParallelProbeStart(P, Names, ParseProviderProfiles(ProvProbe), nil, False, ExpandFileName('../..'),
        PhasedProbePromptText, '', 'kp-545p', 60, 0, Seq, Log);
    except
      on Exception do
        Raised := True;
    end;
    AssertTrue('ParallelProbeStart with P = 1 raises', Raised);
    AssertEquals('and starts no child', 0, Length(StubSpans(E.Dir)));
  finally
    ParallelProbeCancel(P);
    Log.Free;
    EnvEnd(E);
  end;
end;

procedure RaiseOnFirstTurn;
begin
  raise EProbeTurnTest.Create('falha logo depois do início da sonda (D5.45-30)');
end;

{ the matrix of one per_file candidates row, one file per batch; Files = the names of the diff }
procedure BuildJobs(const Files: array of string; out Stages: TStageList; out Diffs: TFileDiffs;
  out Jobs: TStage2LlmJobs);
var
  Err, Txt: string;
  i: Integer;
  Skipped: TSkippedFiles;
  ScanNames, ScanTexts: TStrArr;
  All: TClaims;
  Batches: TBatches;
begin
  Err := '';
  if not ParseStageMatrix('{"stages":[{"id":"candidates","scope":"per_file","answer":"claims",' +
    '"skill":"review-candidates","prompt":"Stage CANDIDATES: review {{files}}",' +
    '"batch":{"max_files":1,"max_bytes":20000}}]}', Stages, Err) then
    raise Exception.Create('matrix: ' + Err);
  Txt := '';
  for i := 0 to High(Files) do
    Txt := Txt + 'diff --git a/' + Files[i] + ' b/' + Files[i] + LineEnding + '--- a/' + Files[i] + LineEnding +
      '+++ b/' + Files[i] + LineEnding + '@@ -0,0 +1 @@' + LineEnding + '+echo ' + IntToStr(i) + LineEnding;
  Diffs := SplitDiffByFile(Txt);
  Skipped := nil;
  ScanNames := nil;
  ScanTexts := nil;
  All := nil;
  Batches := PlanBatchesWithScanner(Diffs, Skipped, ScanNames, ScanTexts, 0, 1);
  Jobs := PlanStage2LlmJobs(Stages, Diffs, All, Batches);
end;

{ runs the stage-2 coordinator with the deferred probe on, P = Parallel, the one local tier p1 }
function RunCoord(Parallel: Integer; const Jobs: TStage2LlmJobs; const Stages: TStageList; const Diffs: TFileDiffs;
  Log: TStringList): Boolean;
var
  Mx: TPhasedMatrixRun;
  Opt: TPhasedOptions;
  Profiles: TProfileList;
  Names, ScanNames, ScanTexts, FileSess: TStrArr;
  Acp: TAcpHelper;
  Denied: TStringList;
  All: TClaims;
  Extras: TPhasedReportExtras;
  Unanswered: TUnansweredList;
  TextErr, Status: string;
  RunFailed, PromptFailed: Boolean;
  OkC, FailC, Consent, Fmt, Seq, Shown, Flushed, Usage, SP, SC, SCo: Integer;
begin
  FillChar(Mx, SizeOf(Mx), 0);
  Mx.Mode := pmmPr;
  Opt := ParsePhasedArgs(['--pr', '1', '--repo', 'o/r']);
  Profiles := ParseProviderProfiles(ProvProbe);
  SetLength(Names, 1);
  Names[0] := 'p1';
  ScanNames := nil;
  ScanTexts := nil;
  SetLength(FileSess, Length(Diffs));
  All := nil;
  FillChar(Extras, SizeOf(Extras), 0);
  Unanswered := nil;
  Acp := nil;
  TextErr := '';
  Status := '';
  RunFailed := False;
  OkC := 0; FailC := 0; Consent := 0; Fmt := 0; Seq := 0; Shown := 0; Flushed := 0; Usage := 0;
  SP := 0; SC := 0; SCo := 0;
  GPhasedParallel := Parallel;
  GParallelProbeDeferred := True;
  Denied := TStringList.Create;
  try
    Result := RunStage2CoordinatedJobs(Parallel, Jobs, Mx, Opt, ExpandFileName('../..'), 'kp-545p', Profiles, Names,
      Stages, Diffs, ScanNames, ScanTexts, 10, 120, 4, Acp, Log, TextErr, Status, RunFailed, FileSess, All, Extras,
      Unanswered, OkC, FailC, Consent, Fmt, Seq, Shown, Flushed, Usage, SP, SC, SCo, Denied, PromptFailed);
  finally
    Denied.Free;
  end;
end;

{ D5.45-30 (S6 of the blind review): an exception right after the probe started leaves no child alive }
procedure TTestPhasedProbe545.TestD54530RaiseAfterStartLeavesNoChild;
var
  E: TProbeEnv;
  Log: TStringList;
  Stages: TStageList;
  Diffs: TFileDiffs;
  Jobs: TStage2LlmJobs;
  Spans: TCallSpans;
  Raised: Boolean;
  Alive: string;
  i: Integer;
begin
  EnvBegin(E, '[["' + PhasedProbePromptText + '", 30]]');
  Log := TStringList.Create;
  Spans := nil;
  try
    BuildJobs(['a.sh'], Stages, Diffs, Jobs);
    Stage2PoolTurnHook := @RaiseOnFirstTurn;
    Raised := False;
    try
      RunCoord(2, Jobs, Stages, Diffs, Log);
    except
      on EProbeTurnTest do
        Raised := True;
    end;
    Stage2PoolTurnHook := nil;
    AssertTrue('the hook raised', Raised);
    Sleep(300);
    Spans := StubSpans(E.Dir);
    Alive := '';
    for i := 0 to High(Spans) do
      if PidAlive(Spans[i].Pid) then
        Alive := Alive + ' ' + IntToStr(Spans[i].Pid);
    AssertEquals('children alive after the raise:' + Alive, '', Alive);
  finally
    Stage2PoolTurnHook := nil;
    KillSpans(Spans);
    Log.Free;
    EnvEnd(E);
  end;
end;

{ D5.45-29 and D5.45-10 (revisto): P = 3, the probe 2 s on channel P, the lots 1 s: while the probe lives the stub
  sees at most 2 lots and 3 children; after it, 3 lots. }
procedure TTestPhasedProbe545.TestD54529ProbeHoldsChannelP;
var
  E: TProbeEnv;
  Log: TStringList;
  Stages: TStageList;
  Diffs: TFileDiffs;
  Jobs: TStage2LlmJobs;
  Spans: TCallSpans;
  i, ProbeIx: Integer;
begin
  EnvBegin(E, '[["' + PhasedProbePromptText + '", 2], ["Stage CANDIDATES", 1]]');
  Log := TStringList.Create;
  Spans := nil;
  try
    { 9 lots, not the 6 of the design text: with 6 lots of 1 s and a probe of 2 s, 4 lots end while the probe
      lives and only 2 are left after it, so 3 lots at once after the probe could never be seen }
    BuildJobs(['a1.sh', 'a2.sh', 'a3.sh', 'a4.sh', 'a5.sh', 'a6.sh', 'a7.sh', 'a8.sh', 'a9.sh'], Stages, Diffs, Jobs);
    AssertEquals('jobs', 9, Length(Jobs));
    AssertTrue('coordinator', RunCoord(3, Jobs, Stages, Diffs, Log));
    Spans := StubSpans(E.Dir);
    AssertEquals('9 lots and the probe', 10, Length(Spans));
    ProbeIx := -1;
    for i := 0 to High(Spans) do
      if IsProbeSpan(Spans[i]) then
        ProbeIx := i;
    AssertTrue('the probe ran', ProbeIx >= 0);
    AssertTrue('at most 2 lots while the probe lives',
      PeakAlive(Spans, Spans[ProbeIx].T0, Spans[ProbeIx].T1, True) <= 2);
    AssertTrue('at most 3 children while the probe lives',
      PeakAlive(Spans, Spans[ProbeIx].T0, Spans[ProbeIx].T1, False) <= 3);
    AssertEquals('3 lots after the probe', 3, PeakAlive(Spans, Spans[ProbeIx].T1, 1E12, True));
    AssertTrue('never more than P children', PeakAlive(Spans, 0, 1E12, False) <= 3);
    AssertEquals('probe result', 'ok', GProbe.Result);
  finally
    KillSpans(Spans);
    Log.Free;
    EnvEnd(E);
  end;
end;

{ D5.45-29: stage 2 ends only after the probe (its result feeds the breaker of stage 3) }
procedure TTestPhasedProbe545.TestD54529StageTwoWaitsForProbe;
var
  E: TProbeEnv;
  Log: TStringList;
  Stages: TStageList;
  Diffs: TFileDiffs;
  Jobs: TStage2LlmJobs;
  Spans: TCallSpans;
begin
  EnvBegin(E, '[["' + PhasedProbePromptText + '", 1.5]]');
  Log := TStringList.Create;
  Spans := nil;
  try
    BuildJobs(['a.sh'], Stages, Diffs, Jobs);
    AssertTrue('coordinator', RunCoord(2, Jobs, Stages, Diffs, Log));
    AssertEquals('probe result is the probe''s, never off', 'ok', GProbe.Result);
    Spans := StubSpans(E.Dir);
    AssertEquals('one lot and the probe', 2, Length(Spans));
    AssertTrue('the probe finished', Spans[0].T1 < 1E12);
    AssertTrue('the probe finished', Spans[1].T1 < 1E12);
  finally
    KillSpans(Spans);
    Log.Free;
    EnvEnd(E);
  end;
end;

function RunLogModelLines(const Dir: string): TStringList;
var
  R: TSearchRec;
  SL: TStringList;
  i: Integer;
begin
  Result := TStringList.Create;
  if FindFirst(IncludeTrailingPathDelimiter(Dir) + '*', faAnyFile, R) = 0 then
  try
    repeat
      if (R.Attr and faDirectory) <> 0 then
        Continue;
      SL := TStringList.Create;
      try
        SL.LoadFromFile(IncludeTrailingPathDelimiter(Dir) + R.Name);
        for i := 0 to SL.Count - 1 do
          if Pos('"kind":"model"', SL[i]) > 0 then
            Result.Add(SL[i]);
      finally
        SL.Free;
      end;
    until FindNext(R) <> 0;
  finally
    FindClose(R);
  end;
end;

{ D5.45-22 (revisto): job and slot of each model line are those of the ladder that finished. Two lots on two
  channels finish in the reverse order of their start; the probe line has neither. }
procedure TTestPhasedProbe545.TestD54522JobSlotFromTheLadder;
var
  E: TProbeEnv;
  Log, Lines: TStringList;
  Stages: TStageList;
  Diffs: TFileDiffs;
  Jobs: TStage2LlmJobs;
  Spans: TCallSpans;
  LogDir, LogLine, Why, A, B: string;
  i, ProbeLines: Integer;
  D: TJSONData;
  O: TJSONObject;
  Seen: string;
begin
  { a1.sh (job 1) sleeps longer than a2.sh (job 2): a2's line is written first }
  EnvBegin(E, '[["' + PhasedProbePromptText + '", 0.2], ["a1.sh", 1.5], ["a2.sh", 0.3]]');
  Log := TStringList.Create;
  Lines := nil;
  Spans := nil;
  LogDir := E.Dir + '/runlog';
  ForceDirectories(LogDir);
  try
    AssertTrue('log: ' + Why, PhasedRunOpenLog(['--log-dir', LogDir], 'kp-review-phased', nil, LogLine, Why));
    BuildJobs(['a1.sh', 'a2.sh'], Stages, Diffs, Jobs);
    AssertTrue('coordinator', RunCoord(4, Jobs, Stages, Diffs, Log));
    A := '';
    B := '';
    PhasedRunFinish(0, False, '', A, B);
    Lines := RunLogModelLines(LogDir);
    Seen := '';
    ProbeLines := 0;
    for i := 0 to Lines.Count - 1 do
    begin
      D := GetJSON(Lines[i]);
      try
        O := TJSONObject(D);
        if O.Get('stage', '') = 'probe' then
        begin
          Inc(ProbeLines);
          AssertTrue('the probe line has no job', O.Find('job') = nil);
          AssertTrue('the probe line has no slot', O.Find('slot') = nil);
        end
        else
          Seen := Seen + IntToStr(O.Get('job', 0)) + '/' + IntToStr(O.Get('slot', 0)) + ' ';
      finally
        D.Free;
      end;
    end;
    AssertEquals('one probe line', 1, ProbeLines);
    AssertEquals('each lot line carries its own job and slot, in finish order', '2/2 1/1 ', Seen);
  finally
    Lines.Free;
    Spans := StubSpans(E.Dir);
    KillSpans(Spans);
    Log.Free;
    EnvEnd(E);
  end;
end;

initialization
  RegisterTest(TTestPhasedProbe545);
end.
