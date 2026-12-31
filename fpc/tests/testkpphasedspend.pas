unit testkpphasedspend;

{$mode objfpc}{$H+}

{ keen-platypus#553: the largest call of a run cut by the budget goes to the report (budget.top_call), to the
  history and to the stdout, and never names a file of the target. The ladder tests reproduce the incident with
  the zero-phased stub: the 1st profile hangs, on the probe and on the question. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedSpend = class(TTestCase)
  protected
    procedure TearDown; override;
  published
    procedure TestStageOfLabel;
    procedure TestTopCallOf;
    procedure TestNothingWithoutACut;
    procedure TestHungProfileIsNamedEverywhere;
    procedure TestCallCapLetsTheNextProfileAnswer;
    procedure TestBreakerAtOneSkipsTheProfileThatFailedTheProbe;
  end;

implementation

uses
  fpjson, jsonparser, kpcommon, kptesttmp, kpphasedrunstate, kpphasedspend, kpphasedladder, kpphasedcall,
  kpphasedprofiles, kpphasedoutcome, kpphasedclaims, kpphaseddiff, kpphasedmatrix, kpphasedreport,
  kpphasedhistory;

const
  Prov = '{"providers":[' +
    '{"name":"x1","baseUrl":"https://x1.invalid/v1","model":"llama3","active":true},' +
    '{"name":"x2","baseUrl":"https://x2.invalid/v1","model":"llama3"}]}';
  Secret = 'src/zq_segredo.py';

type
  TEnv = record
    Names, Saved: TStrArr;
    Dir, Redact: string;
  end;

procedure EnvSet(var E: TEnv; const Name, Value: string);
var
  k: Integer;
begin
  k := Length(E.Names);
  SetLength(E.Names, k + 1);
  SetLength(E.Saved, k + 1);
  E.Names[k] := Name;
  E.Saved[k] := KpGetenv(Name);
  KpSetEnv(Name, Value);
end;

procedure EnvBegin(var E: TEnv; const CallCapPct, ProbeCapPct, BreakerN: string);
begin
  E.Names := nil;
  E.Saved := nil;
  E.Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-553-' + IntToStr(GetProcessID);
  ForceDirectories(E.Dir);
  EnvSet(E, 'KP_HARNESS_CMD', ExpandFileName('../../tests/fixtures/bin-stubs/zero-phased'));
  EnvSet(E, 'KP_HARNESS_TRANSPORT', 'exec');
  EnvSet(E, 'KP_ZERO_STUB_LOG', E.Dir + '/zero.jsonl');
  EnvSet(E, 'KP_ZERO_STUB_PROVIDERS', Prov);
  EnvSet(E, 'KP_ZERO_STUB_CLAIMS', 'NO_CLAIMS');
  EnvSet(E, 'KP_ZERO_STUB_FAIL_PROVIDER', '');
  EnvSet(E, 'KP_ZERO_STUB_SLEEP_PROVIDER', 'x1');
  EnvSet(E, 'KP_ZERO_STUB_SLEEP_S', '60');
  EnvSet(E, 'KP_ZERO_STUB_SLEEP_TIMES', '');
  EnvSet(E, 'KP_REVIEW_PHASED_CALL_CAP_PCT', CallCapPct);
  EnvSet(E, 'KP_REVIEW_PHASED_PROBE_CAP_PCT', ProbeCapPct);
  EnvSet(E, 'KP_REVIEW_PHASED_BREAKER_N', BreakerN);
  EnvSet(E, 'KP_REVIEW_PHASED_HISTORY', E.Dir + '/hist.jsonl');
  EnvSet(E, 'ZERO_PROVIDER', '');
  EnvSet(E, 'KP_HARNESS_SESSION_EVENTS', 'off');
  EnvSet(E, 'KP_PROXY_REQUESTS_DB', '');
  E.Redact := GRedactBin;
  GRedactBin := '/bin/cat';
  ResetPhasedRunState;
  ResetNoToolsTiers;
end;

procedure EnvEnd(var E: TEnv);
var
  k: Integer;
begin
  for k := High(E.Names) downto 0 do
    KpSetEnv(E.Names[k], E.Saved[k]);
  GRedactBin := E.Redact;
  RemoveTestTree(E.Dir);
end;

{ the probe and one question, as stage 2 asks them }
function ProbeAndAsk(out Used: string; out Res: TCallResult): Boolean;
var
  One, Two: TStrArr;
  Seq, Fmt: Integer;
  Own: string;
  Log: TStringList;
begin
  SetLength(One, 1);
  One[0] := 'x1';
  SetLength(Two, 2);
  Two[0] := 'x1';
  Two[1] := 'x2';
  Seq := 0;
  Fmt := 0;
  Log := TStringList.Create;
  try
    RunLadder('sonda', One, ParseProviderProfiles(Prov), nil, True, ExpandFileName('../..'), 'OK?', '', '', '',
      'new', '', '', 'kp-553', 900, 0, Seq, Log, Res, Used, Own, laAny, Fmt, True);
    Result := RunLadder('candidates ' + Secret, Two, ParseProviderProfiles(Prov), nil, True,
      ExpandFileName('../..'), 'Stage CANDIDATES for ' + Secret, '', '', '', 'new', '', '', 'kp-553', 900, 0, Seq,
      Log, Res, Used, Own, laClaims, Fmt);
  finally
    Log.Free;
  end;
end;

function CallsSeen: string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(GTierCalls) do
    Result := Result + GTierCalls[i].Profile + ' ';
  Result := Trim(Result);
end;

function OneCall(const Profile, Stage, Outcome: string; Secs: Integer): TTierCall;
begin
  Result.Profile := Profile;
  Result.Stage := Stage;
  Result.Outcome := Outcome;
  Result.Ok := Outcome = 'ok';
  Result.Secs := Secs;
  Result.Probe := Stage = 'probe';
end;

procedure TTestPhasedSpend.TearDown;
begin
  GCallsOn := False;
  GCalls := nil;
  ResetPhasedRunState;
  ResetNoToolsTiers;
end;

procedure TTestPhasedSpend.TestStageOfLabel;
begin
  AssertEquals('candidates', StageOfLabel('candidates ' + Secret, False));
  AssertEquals('second_opinion', StageOfLabel('second_opinion a.py:3', False));
  AssertEquals('probe', StageOfLabel('sonda', True));
  AssertEquals('a path is not a stage', 'unknown', StageOfLabel(Secret, False));
  AssertEquals('unknown', StageOfLabel('', False));
end;

procedure TTestPhasedSpend.TestTopCallOf;
var
  C: TTierCalls;
  T: TTopCall;
begin
  AssertFalse('no call', TopCallOf(nil).Found);
  SetLength(C, 4);
  C[0] := OneCall('x1', 'probe', 'timeout', 72);
  C[1] := OneCall('x1', 'candidates', 'budget_exhausted', 643);
  C[2] := OneCall('x2', 'candidates', 'ok', 643);
  C[3] := OneCall('x2', 'validate', 'ok', 5);
  T := TopCallOf(C);
  AssertTrue(T.Found);
  AssertEquals('x1', T.Profile);
  AssertEquals('candidates', T.Stage);
  AssertEquals('the first of a tie', 2, T.Call);
  AssertEquals(4, T.Calls);
  AssertEquals(643, T.Secs);
  AssertEquals('budget_exhausted', T.Outcome);
end;

procedure TTestPhasedSpend.TestNothingWithoutACut;
begin
  SetPhasedBudgetMs(60000);
  AddTierCall('x1', True, 5, False, 'candidates', 'ok');
  AssertFalse('a run inside the budget has no top call', PhasedTopCall.Found);
  AssertEquals(0, Pos('maior gasto', PhasedRunLines('', nil)));
  GBudgetExhausted := True;
  AssertTrue(PhasedTopCall.Found);
end;

procedure TTestPhasedSpend.TestHungProfileIsNamedEverywhere;
var
  E: TEnv;
  Res: TCallResult;
  Used, Line, Report, TextErr: string;
  D: TJSONData;
  T: TJSONObject;
  Mx: TPhasedMatrixRun;
  Un: TUnansweredList;
  Extras: TPhasedReportExtras;
  Hist: TStrArr;
  Out: string;

  procedure CheckTop(O: TJSONObject; const Where: string);
  begin
    AssertEquals(Where + ' profile', 'x1', O.Get('profile', ''));
    AssertEquals(Where + ' stage', 'candidates', O.Get('stage', ''));
    AssertEquals(Where + ' call', 2, O.Get('call', 0));
    AssertEquals(Where + ' calls', 2, O.Get('calls', 0));
    AssertTrue(Where + ' secs', O.Get('secs', 0) >= 2);
    AssertEquals(Where + ' outcome', 'budget_exhausted', O.Get('outcome', ''));
    AssertEquals(Where + ': six fields and no more', 6, O.Count);
  end;

begin
  { the default: the cap of a question is the whole budget. 5 s: 1 s of probe, the rest of one question }
  EnvBegin(E, '', '20', '3');
  try
    SetPhasedBudgetMs(5000);
    GCallsOn := True;
    AssertFalse(ProbeAndAsk(Used, Res));
    AssertEquals('the 2nd profile is never called', 'x1 x1', CallsSeen);
    AssertEquals('budget_exhausted', Res.Reason);

    SetLength(Un, 1);
    Un[0].Stage := 'candidates';
    Un[0].Target := Secret;
    Un[0].Reason := Res.Reason;
    Out := PhasedRunLines('', Un);
    AssertTrue('stdout: ' + Out,
      Pos('- maior gasto do prazo: perfil x1, candidates, chamada 2 de 2, ', Out) > 0);
    AssertEquals('stdout without the file', 0, Pos('zq_segredo', Out));
    AssertEquals('the baseline comparison ignores the line', '', ComparableBody(TopCallLine(PhasedTopCall)));

    Mx := Default(TPhasedMatrixRun);
    Mx.Mode := pmmPr;
    Mx.SubjectRef := '7';
    Mx.Repo := 'DataBoar/example';
    Mx.PassID := 'pass-553';
    Mx.HeadSHA := 'abcdef0123456789abcdef0123456789abcdef01';
    Report := BuildPhasedReviewReportJSON(Mx, 'partial', 1, 0, 0, 0, 0, 0, nil, [], nil, nil);
    D := GetJSON(Report);
    try
      T := TJSONObject(D).Objects['budget'].Find('top_call') as TJSONObject;
      AssertTrue('budget.top_call', T <> nil);
      CheckTop(T, 'report');
    finally
      D.Free;
    end;

    Extras := Default(TPhasedReportExtras);
    TextErr := '';
    RecordPhasedHistory(pmmPr, Mx.Repo, 'partial', ComputeOutcome('partial', Un, 0, 0, nil, 0), Extras, TextErr);
    AssertEquals('', TextErr);
    Hist := ReadHistoryTail(E.Dir + '/hist.jsonl');
    AssertEquals(1, Length(Hist));
    Line := Hist[0];
    AssertEquals('no file name in the history: ' + Line, 0, Pos('zq_segredo', Line));
    D := GetJSON(Line);
    try
      AssertEquals('v stays 1', 1, TJSONObject(D).Get('v', 0));
      AssertEquals('budget_exhausted', TJSONObject(D).Get('reason', ''));
      AssertEquals('budget_s', 5, TJSONObject(D).Get('budget_s', 0));
      T := TJSONObject(D).Find('top_call') as TJSONObject;
      AssertTrue('top_call: ' + Line, T <> nil);
      CheckTop(T, 'history');
    finally
      D.Free;
    end;
    AssertTrue('the autodiagnosis still reads the line', DetectChronic(Hist, 1, Line));
  finally
    EnvEnd(E);
  end;
end;

{ evidence for the operator's decision, not a new default: with a cap the next profile takes over }
procedure TTestPhasedSpend.TestCallCapLetsTheNextProfileAnswer;
var
  E: TEnv;
  Res: TCallResult;
  Used: string;
begin
  EnvBegin(E, '5', '5', '100');
  try
    SetPhasedBudgetMs(20000);
    AssertTrue(ProbeAndAsk(Used, Res));
    AssertEquals('x2', Used);
    AssertEquals('the probe, the question, its retry, the 2nd profile', 'x1 x1 x1 x2', CallsSeen);
  finally
    EnvEnd(E);
  end;
end;

{ the other way out, with the cap at its default of 100% }
procedure TTestPhasedSpend.TestBreakerAtOneSkipsTheProfileThatFailedTheProbe;
var
  E: TEnv;
  Res: TCallResult;
  Used: string;
begin
  EnvBegin(E, '', '5', '1');
  try
    SetPhasedBudgetMs(20000);
    AssertTrue(ProbeAndAsk(Used, Res));
    AssertEquals('x2', Used);
    AssertEquals('the probe opens the breaker', 'x1 x2', CallsSeen);
  finally
    EnvEnd(E);
  end;
end;

initialization
  RegisterTest(TTestPhasedSpend);
end.
