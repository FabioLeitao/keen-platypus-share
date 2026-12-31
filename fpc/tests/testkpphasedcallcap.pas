unit testkpphasedcallcap;

{$mode objfpc}{$H+}

{ Tarefa 5.44 (keen-platypus#530, docs/desenho/5.44.md): o teto por chamada a um perfil externo, com o
  orçamento ligado, e a nova tentativa da pergunta cortada. Itens D5.44-1 a D5.44-18 (o D5.44-0 está em
  go/kp-acp/server_test.go). Os testes do RunLadder usam o transporte exec com o stub zero-phased, que
  dorme quando o perfil está em KP_ZERO_STUB_SLEEP_PROVIDER; o relógio do orçamento é falso e parado. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedCallCap = class(TTestCase)
  protected
    procedure TearDown; override;
  published
    procedure TestD5441ParseCapPct;
    procedure TestD5442CapSecondsOf;
    procedure TestD5443CappedCallTimeout;
    procedure TestD5444PhasedCallCapS;
    procedure TestD5445CutRetryCutReserve;
    procedure TestD5445bRetryAnswers;
    procedure TestD5446CutWithoutReserve;
    procedure TestD5447LocalHasNoCap;
    procedure TestD5448BudgetCutsNotTheCap;
    procedure TestD5449ProbeCap;
    procedure TestD54410UnansweredReason;
    procedure TestD54411Outcome;
    procedure TestD54412Signal;
    procedure TestD54413ReportBudget;
    procedure TestD54414Stdout;
    procedure TestD54415Reset;
    procedure TestD54416RetryAllowed;
    procedure TestD54417OneRetryPerQuestion;
    procedure TestD54418BreakerBeatsRetry;
  end;

implementation

uses
  fpjson, jsonparser, RegExpr, kpcommon, kptesttmp, kpphasedrunstate, kpphasedladder, kpphasedcall,
  kpphasedprofiles, kpphasedoutcome, kpphasedclaims, kpphaseddiff, kpphasedreport, kpreviewphased;

const
  ProvCap = '{"providers":[' +
    '{"name":"x1","baseUrl":"https://x1.invalid/v1","model":"llama3","active":true},' +
    '{"name":"x2","baseUrl":"https://x2.invalid/v1","model":"llama3"},' +
    '{"name":"p1","baseUrl":"http://127.0.0.1:8091/v1","model":"llama3"},' +
    '{"name":"p2","baseUrl":"http://127.0.0.1:8092/v1","model":"qwen3"}]}';
  { the CORTE_RE of the revisar-seguranca pipeline (cano.sh): no new line may match it }
  CorteRe = '^  - [0-9]{1,6} alegação\(ões\) de menor severidade não validadas \(KP_REVIEW_PHASED_MAX_CLAIMS=[0-9]{1,6}\)$';
  CutLine = ': cortada pelo teto por chamada (';
  RetrySuffix = '; nova tentativa no mesmo perfil (2 de 2)';

type
  TCapEnv = record
    Names, Saved: TStrArr;
    Dir, Redact: string;
  end;

  TCapRun = record
    Ok: Boolean;
    Res: TCallResult;
    Used: string;
    Log: string;
    Calls: TStrArr;  { the providers the stub saw, in order }
    Ms: QWord;
  end;

var
  GCapClockMs: QWord = 0;

function CapClock: QWord;
begin
  Result := GCapClockMs;
end;

function KpRootDir: string;
begin
  Result := ExpandFileName('..' + DirectorySeparator + '..');
end;

procedure CapEnvSet(var E: TCapEnv; const Name, Value: string);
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

procedure CapEnvExtra(var E: TCapEnv; const Extra: array of string);
var
  i, p: Integer;
begin
  for i := 0 to High(Extra) do
  begin
    p := Pos('=', Extra[i]);
    CapEnvSet(E, Copy(Extra[i], 1, p - 1), Copy(Extra[i], p + 1, MaxInt));
  end;
end;

{ the exec transport over the zero-phased stub, an external x1/x2 by the host, the redaction a copy
  (/bin/cat), the budget clock frozen at 0; the question cap pinned at 25% (the mechanism under test;
  the default is 100 since #533) and the probe cap absent }
procedure CapEnvBegin(var E: TCapEnv; const Extra: array of string);
begin
  E.Names := nil;
  E.Saved := nil;
  E.Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-544-' + IntToStr(GetProcessID) + '-' +
    IntToStr(Random(999999));
  ForceDirectories(E.Dir);
  CapEnvSet(E, 'KP_HARNESS_CMD', ExpandFileName(KpRootDir + '/tests/fixtures/bin-stubs/zero-phased'));
  CapEnvSet(E, 'KP_HARNESS_TRANSPORT', 'exec');
  CapEnvSet(E, 'KP_ZERO_STUB_LOG', E.Dir + '/zero.jsonl');
  CapEnvSet(E, 'KP_ZERO_STUB_PROVIDERS', ProvCap);
  CapEnvSet(E, 'KP_ZERO_STUB_CLAIMS', 'NO_CLAIMS');
  CapEnvSet(E, 'KP_ZERO_STUB_FAIL_PROVIDER', '');
  CapEnvSet(E, 'KP_ZERO_STUB_FAIL_MESSAGE', '');
  CapEnvSet(E, 'KP_ZERO_STUB_FAIL_TIMES', '');
  CapEnvSet(E, 'KP_ZERO_STUB_SLEEP_PROVIDER', '');
  CapEnvSet(E, 'KP_ZERO_STUB_SLEEP_S', '');
  CapEnvSet(E, 'KP_ZERO_STUB_SLEEP_TIMES', '');
  CapEnvSet(E, 'KP_REVIEW_PHASED_CALL_CAP_PCT', '25');
  CapEnvSet(E, 'KP_REVIEW_PHASED_PROBE_CAP_PCT', '');
  CapEnvSet(E, 'ZERO_PROVIDER', '');
  CapEnvSet(E, 'ZERO_RESPONSE_HEADER_TIMEOUT', '');
  CapEnvSet(E, 'ZERO_STREAM_IDLE_TIMEOUT', '');
  CapEnvSet(E, 'KP_HARNESS_SESSION_EVENTS', '');
  CapEnvSet(E, 'KP_PROXY_REQUESTS_DB', '');
  CapEnvExtra(E, Extra);
  E.Redact := GRedactBin;
  GRedactBin := '/bin/cat';
  ResetPhasedRunState;
  ResetNoToolsTiers;
  GCapClockMs := 0;
  SetPhasedClock(@CapClock);
end;

procedure CapEnvEnd(var E: TCapEnv);
var
  k: Integer;
begin
  for k := High(E.Names) downto 0 do
    KpSetEnv(E.Names[k], E.Saved[k]);
  E.Names := nil;
  E.Saved := nil;
  GRedactBin := E.Redact;
  SetPhasedClock(nil);
  ResetPhasedRunState;
  ResetNoToolsTiers;
  if E.Dir <> '' then
    RemoveTestTree(E.Dir);
end;

function StubProviders(const Path: string): TStrArr;
var
  SL: TStringList;
  i: Integer;
  D: TJSONData;
begin
  Result := nil;
  if not FileExists(Path) then
    Exit;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    for i := 0 to SL.Count - 1 do
    begin
      if Trim(SL[i]) = '' then
        Continue;
      D := GetJSON(SL[i]);
      try
        SetLength(Result, Length(Result) + 1);
        Result[High(Result)] := TJSONObject(D).Get('provider', '');
      finally
        D.Free;
      end;
    end;
  finally
    SL.Free;
  end;
end;

function JoinCalls(const A: TStrArr): string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(A) do
  begin
    if i > 0 then
      Result := Result + ',';
    Result := Result + A[i];
  end;
end;

function CountOf(const A: TStrArr; const V: string): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(A) do
    if A[i] = V then
      Inc(Result);
end;

{ lines of the text equal to Line }
function LinesEqual(const Text, Line: string): Integer;
var
  SL: TStringList;
  i: Integer;
begin
  Result := 0;
  SL := TStringList.Create;
  try
    SL.Text := Text;
    for i := 0 to SL.Count - 1 do
      if SL[i] = Line then
        Inc(Result);
  finally
    SL.Free;
  end;
end;

{ one question through RunLadder, external allowed, on the exec transport }
function CapLadder(const E: TCapEnv; const StageLabel: string; const Names: array of string;
  IsProbe: Boolean = False): TCapRun;
var
  N: TStrArr;
  i, Seq, FormatErrors: Integer;
  Own: string;
  Log: TStringList;
  T0: QWord;
begin
  SetLength(N, Length(Names));
  for i := 0 to High(Names) do
    N[i] := Names[i];
  Seq := 0;
  FormatErrors := 0;
  Log := TStringList.Create;
  try
    T0 := GetTickCount64;
    Result.Ok := RunLadder(StageLabel, N, ParseProviderProfiles(ProvCap), nil, True, KpRootDir,
      'Stage CANDIDATES for a.py', '', '', '', 'new', '', '', 'kp-544', 900, 0, Seq, Log, Result.Res,
      Result.Used, Own, laAny, FormatErrors, IsProbe);
    Result.Ms := GetTickCount64 - T0;
    Result.Log := Log.Text;
  finally
    Log.Free;
  end;
  Result.Calls := StubProviders(E.Dir + '/zero.jsonl');
end;

function BreakerOf(const Name: string): TBreakerEntry;
var
  Br: TBreakerStates;
  i: Integer;
begin
  Br := PhasedBreakerStates;
  for i := 0 to High(Br) do
    if Br[i].Name = Name then
      Exit(Br[i]);
  Result.Name := '';
  Result.Cls := '';
  Result.Count := 0;
  Result.Open := False;
  Result.OpenCls := '';
  Result.OpenK := 0;
end;

procedure TTestPhasedCallCap.TearDown;
begin
  GCallsOn := False;
  GCalls := nil;
  SetPhasedClock(nil);
  ResetPhasedRunState;
  GCappedCalls := 0;
  GRetriedCalls := 0;
end;

{ D5.44-1 }
procedure TTestPhasedCallCap.TestD5441ParseCapPct;
begin
  AssertEquals(25, ParseCapPct('25', 10));
  AssertEquals(100, ParseCapPct('100', 25));
  AssertEquals('vazio', 25, ParseCapPct('', 25));
  AssertEquals('0', 25, ParseCapPct('0', 25));
  AssertEquals('101', 25, ParseCapPct('101', 25));
  AssertEquals('x', 25, ParseCapPct('x', 25));
  AssertEquals('espaços', 7, ParseCapPct(' 7 ', 25));
end;

{ D5.44-2 }
procedure TTestPhasedCallCap.TestD5442CapSecondsOf;
begin
  AssertEquals(60, CapSecondsOf(240000, 25));
  AssertEquals(24, CapSecondsOf(240000, 10));
  AssertEquals(6, CapSecondsOf(24000, 25));
  AssertEquals(2, CapSecondsOf(24000, 10));
  AssertEquals('piso de 1 s', 1, CapSecondsOf(3000, 10));
  AssertEquals('sem orçamento', 0, CapSecondsOf(0, 25));
  AssertEquals('orçamento negativo', 0, CapSecondsOf(-1, 25));
end;

procedure AssertCapped(const Name: string; StageS: Integer; RemainingMs: Int64; CapS, WantT: Integer;
  WantClipped, WantCapBound: Boolean);
var
  Clipped, CapBound: Boolean;
  T: Integer;
begin
  T := CappedCallTimeoutS(StageS, RemainingMs, CapS, Clipped, CapBound);
  TAssert.AssertEquals(Name + ': timeout', WantT, T);
  TAssert.AssertEquals(Name + ': Clipped', WantClipped, Clipped);
  TAssert.AssertEquals(Name + ': CapBound', WantCapBound, CapBound);
end;

{ D5.44-3 }
procedure TTestPhasedCallCap.TestD5443CappedCallTimeout;
begin
  AssertCapped('sem orçamento', 900, -1, 0, 900, False, False);
  AssertCapped('perfil local', 900, 240000, 0, 240, True, False);
  AssertCapped('teto', 900, 240000, 60, 60, False, True);
  AssertCapped('estágio menor', 45, 240000, 60, 45, False, False);
  AssertCapped('orçamento menor', 900, 30000, 60, 30, True, False);
  AssertCapped('teto abaixo do restante', 900, 61000, 60, 60, False, True);
  AssertCapped('empate: o orçamento', 900, 60000, 60, 60, True, False);
  AssertCapped('não chama', 900, 999, 60, 0, True, False);
end;

{ D5.44-4 }
procedure TTestPhasedCallCap.TestD5444PhasedCallCapS;
var
  E: TCapEnv;
begin
  CapEnvBegin(E, []);
  try
    ResetPhasedRunState;
    AssertEquals('sem orçamento, pergunta', 0, PhasedCallCapS(False));
    AssertEquals('sem orçamento, sonda', 0, PhasedCallCapS(True));
    SetPhasedBudgetMs(24000);
    AssertEquals('pergunta (25 fixado)', 6, PhasedCallCapS(False));
    AssertEquals('sonda', 2, PhasedCallCapS(True));
    { #533: without the variable the question cap is 100% of the budget, the behaviour before 5.44
      (the 25% of S5.44-1 was never measured; on data-boar#2436 it cut 20 of 23 questions) }
    KpSetEnv('KP_REVIEW_PHASED_CALL_CAP_PCT', '');
    AssertEquals('pergunta, padrão 100', 24, PhasedCallCapS(False));
    KpSetEnv('KP_REVIEW_PHASED_CALL_CAP_PCT', '50');
    AssertEquals('CALL_CAP_PCT=50', 12, PhasedCallCapS(False));
    KpSetEnv('KP_REVIEW_PHASED_PROBE_CAP_PCT', '100');
    AssertEquals('PROBE_CAP_PCT=100', 24, PhasedCallCapS(True));
    KpSetEnv('KP_REVIEW_PHASED_CALL_CAP_PCT', 'abc');
    KpSetEnv('KP_REVIEW_PHASED_PROBE_CAP_PCT', 'abc');
    AssertEquals('abc na pergunta = padrão 100', 24, PhasedCallCapS(False));
    AssertEquals('abc na sonda', 2, PhasedCallCapS(True));
  finally
    CapEnvEnd(E);
  end;
end;

{ D5.44-5: x1 always sleeps 5 s; the cap of 2 s cuts it, the retry is cut too, and p2 answers }
procedure TTestPhasedCallCap.TestD5445CutRetryCutReserve;
var
  E: TCapEnv;
  R: TCapRun;
  B: TBreakerEntry;
begin
  CapEnvBegin(E, ['KP_ZERO_STUB_SLEEP_PROVIDER=x1', 'KP_ZERO_STUB_SLEEP_S=5']);
  try
    SetPhasedBudgetMs(8000);
    R := CapLadder(E, 'q1', ['x1', 'p2']);
    AssertEquals('ordem das chamadas', 'x1,x1,p2', JoinCalls(R.Calls));
    AssertTrue('respondida: ' + R.Log, R.Ok);
    AssertEquals('p2', R.Used);
    AssertEquals('linha do corte com a nova tentativa', 1,
      LinesEqual(R.Log, '  - q1 tier 1 x1' + CutLine + '2s)' + RetrySuffix));
    AssertEquals('linha do 2º corte sem o sufixo', 1, LinesEqual(R.Log, '  - q1 tier 1 x1' + CutLine + '2s)'));
    AssertEquals('GCappedCalls', 2, GCappedCalls);
    AssertEquals('GRetriedCalls', 1, GRetriedCalls);
    B := BreakerOf('x1');
    AssertFalse('disjuntor de x1 fechado', B.Open);
    AssertEquals('contagem do disjuntor', 2, B.Count);
    AssertEquals('classe do disjuntor', 'timeout', B.Cls);
    AssertTrue('as 2 chamadas de x1 levam o teto, não os 5 s do stub: ' + IntToStr(R.Ms) + ' ms',
      (R.Ms >= 3500) and (R.Ms < 8000));
  finally
    CapEnvEnd(E);
  end;
end;

{ D5.44-5b: x1 sleeps only on its first call; the retry answers }
procedure TTestPhasedCallCap.TestD5445bRetryAnswers;
var
  E: TCapEnv;
  R: TCapRun;
  B: TBreakerEntry;
begin
  CapEnvBegin(E, ['KP_ZERO_STUB_SLEEP_PROVIDER=x1', 'KP_ZERO_STUB_SLEEP_S=5', 'KP_ZERO_STUB_SLEEP_TIMES=1']);
  try
    SetPhasedBudgetMs(8000);
    R := CapLadder(E, 'q1', ['x1', 'p2']);
    AssertEquals('ordem das chamadas', 'x1,x1', JoinCalls(R.Calls));
    AssertTrue('respondida: ' + R.Log, R.Ok);
    AssertEquals('x1', R.Used);
    AssertEquals('GCappedCalls', 1, GCappedCalls);
    AssertEquals('GRetriedCalls', 1, GRetriedCalls);
    B := BreakerOf('x1');
    AssertFalse('disjuntor de x1 fechado', B.Open);
    AssertEquals('o ok zera a contagem', 0, B.Count);
  finally
    CapEnvEnd(E);
  end;
end;

{ D5.44-6 }
procedure TTestPhasedCallCap.TestD5446CutWithoutReserve;
var
  E: TCapEnv;
  R: TCapRun;
begin
  CapEnvBegin(E, ['KP_ZERO_STUB_SLEEP_PROVIDER=x1', 'KP_ZERO_STUB_SLEEP_S=5']);
  try
    SetPhasedBudgetMs(8000);
    R := CapLadder(E, 'q1', ['x1']);
    AssertFalse('sem resposta', R.Ok);
    AssertEquals('call_capped', R.Res.Reason);
    AssertEquals('timeout', R.Res.Failure);
    AssertEquals('x1 duas vezes, nunca 3', 2, CountOf(R.Calls, 'x1'));
  finally
    CapEnvEnd(E);
  end;
end;

{ D5.44-7: a local profile has no cap; born green (the cap only exists for an external profile) }
procedure TTestPhasedCallCap.TestD5447LocalHasNoCap;
var
  E: TCapEnv;
  R: TCapRun;
begin
  CapEnvBegin(E, ['KP_ZERO_STUB_SLEEP_PROVIDER=p1', 'KP_ZERO_STUB_SLEEP_S=3']);
  try
    SetPhasedBudgetMs(8000);
    R := CapLadder(E, 'q1', ['p1']);
    AssertTrue('respondida: ' + R.Log, R.Ok);
    AssertEquals('GCappedCalls', 0, GCappedCalls);
    AssertEquals('sem linha de corte', 0, Pos(CutLine, R.Log));
  finally
    CapEnvEnd(E);
  end;
end;

{ D5.44-8: with the rest not above the cap, the budget cuts, not the cap; and CALL_CAP_PCT=100 is today }
procedure TTestPhasedCallCap.TestD5448BudgetCutsNotTheCap;
var
  E: TCapEnv;
  R: TCapRun;
begin
  CapEnvBegin(E, ['KP_ZERO_STUB_SLEEP_PROVIDER=x1', 'KP_ZERO_STUB_SLEEP_S=5']);
  try
    SetPhasedBudgetMs(1500);
    R := CapLadder(E, 'q1', ['x1']);
    AssertTrue('a chamada leva cerca de 1 s: ' + IntToStr(R.Ms) + ' ms', (R.Ms >= 800) and (R.Ms < 4000));
    AssertEquals('sem linha de corte', 0, Pos(CutLine, R.Log));
    AssertEquals('GCappedCalls', 0, GCappedCalls);
    AssertTrue('o motivo não é call_capped: ' + R.Res.Reason, R.Res.Reason <> 'call_capped');
  finally
    CapEnvEnd(E);
  end;
  CapEnvBegin(E, ['KP_ZERO_STUB_SLEEP_PROVIDER=x1', 'KP_ZERO_STUB_SLEEP_S=3',
    'KP_REVIEW_PHASED_CALL_CAP_PCT=100']);
  try
    SetPhasedBudgetMs(8000);
    R := CapLadder(E, 'q1', ['x1']);
    AssertTrue('CALL_CAP_PCT=100: respondida como hoje: ' + R.Log, R.Ok);
    AssertEquals('CALL_CAP_PCT=100: sem linha de corte', 0, Pos(CutLine, R.Log));
    AssertEquals('CALL_CAP_PCT=100: GCappedCalls', 0, GCappedCalls);
  finally
    CapEnvEnd(E);
  end;
end;

{ D5.44-9: the probe has its own cap (10% of 8 s rounds to 1 s) and never a retry }
procedure TTestPhasedCallCap.TestD5449ProbeCap;
var
  E: TCapEnv;
  R: TCapRun;
begin
  CapEnvBegin(E, ['KP_ZERO_STUB_SLEEP_PROVIDER=x1', 'KP_ZERO_STUB_SLEEP_S=5']);
  try
    SetPhasedBudgetMs(8000);
    { contract 13 (revisão de 03/dez): the probe is marked on its own ladder (RunLadder IsProbe), and GCallsOn
      stays the switch of the run: the probe never touches it and is still out of calls[] }
    GCallsOn := True;
    R := CapLadder(E, 'sonda', ['x1'], True);
    AssertEquals('linha do corte da sonda, sem o sufixo', 1, LinesEqual(R.Log, '  - sonda tier 1 x1' + CutLine + '1s)'));
    AssertEquals('sem nova tentativa', 0, Pos(RetrySuffix, R.Log));
    AssertEquals('x1 uma vez', 1, CountOf(R.Calls, 'x1'));
    AssertEquals('GRetriedCalls', 0, GRetriedCalls);
    AssertEquals('GCappedCalls', 1, GCappedCalls);
    AssertEquals('nada em calls[]', 0, Length(GCalls));
  finally
    CapEnvEnd(E);
  end;
end;

{ D5.44-10 }
procedure TTestPhasedCallCap.TestD54410UnansweredReason;
begin
  AssertEquals('corte e format_error na reserva', 'format_error', LadderUnansweredReason(False, 2, 0, 0, True, False));
  AssertEquals('corte e harness_error na reserva', 'harness_error',
    LadderUnansweredReason(False, 2, 0, 0, False, False));
  AssertEquals('corte na última', 'call_capped', LadderUnansweredReason(False, 2, 0, 0, False, True));
  AssertEquals('orçamento vence', 'budget_exhausted', LadderUnansweredReason(True, 1, 0, 0, False, True));
  AssertEquals('consentimento', 'external_not_authorized', LadderUnansweredReason(False, 0, 1, 1, False, False));
  AssertEquals('disjuntor', 'breaker_open', LadderUnansweredReason(False, 0, 0, 1, False, False));
  AssertEquals('format_error vence o corte', 'format_error', LadderUnansweredReason(False, 1, 0, 0, True, True));
end;

function Unans(const Reasons: array of string): TUnansweredList;
var
  i: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Reasons));
  for i := 0 to High(Reasons) do
  begin
    Result[i].Stage := 'cand';
    Result[i].Target := 'f' + IntToStr(i) + '.py';
    Result[i].Reason := Reasons[i];
  end;
end;

function JoinStr(const A: TStrArr): string;
begin
  Result := JoinCalls(A);
end;

{ D5.44-11 }
procedure TTestPhasedCallCap.TestD54411Outcome;
var
  O: TOutcome;
  NoSkip: TSkippedFiles;
begin
  NoSkip := nil;
  O := ComputeOutcome('partial', Unans(['call_capped']), 0, 0, NoSkip, 0);
  AssertFalse('não conclusivo', O.Conclusive);
  AssertEquals('budget_exhausted', JoinStr(O.Reasons));
  O := ComputeOutcome('partial', Unans(['call_capped', 'budget_exhausted']), 0, 0, NoSkip, 0);
  AssertEquals('uma vez', 'budget_exhausted', JoinStr(O.Reasons));
  O := ComputeOutcome('partial', Unans(['call_capped', 'breaker_open']), 0, 0, NoSkip, 0);
  AssertEquals('tier_blocked,budget_exhausted', JoinStr(O.Reasons));
end;

{ D5.44-12: born green (ClaimSignalState carries the reason through) }
procedure TTestPhasedCallCap.TestD54412Signal;
var
  Qs: TClaimQuestions;
  State, Reason: string;
begin
  SetLength(Qs, 1);
  Qs[0].Applied := True;
  Qs[0].Answered := False;
  Qs[0].Reason := 'call_capped';
  ClaimSignalState('', Qs, State, Reason);
  AssertEquals('not_evaluated', State);
  AssertEquals('call_capped', Reason);
end;

function CapRun: TPhasedMatrixRun;
begin
  Result.Mode := pmmPr;
  Result.SubjectRef := '7';
  Result.Repo := 'DataBoar/example';
  Result.PassID := 'pass-544';
  Result.HeadSHA := 'abcdef0123456789abcdef0123456789abcdef01';
  Result.Transport := 'acp';
  Result.Isolated := nil;
end;

{ D5.44-13 (the FPC side; the Go validator is in go/kpreview/phased_report_test.go and the bats) }
procedure TTestPhasedCallCap.TestD54413ReportBudget;
var
  E: TCapEnv;
  C: TClaims;
  V: array of TVerdict;
  P, S: TStrArr;
  D: TJSONData;
  B: TJSONObject;
begin
  CapEnvBegin(E, []);
  C := nil;
  V := nil;
  P := nil;
  S := nil;
  try
    SetPhasedBudgetMs(24000);
    GCappedCalls := 2;
    GRetriedCalls := 1;
    GCallsOn := True;
    GCalls := nil;
    D := GetJSON(BuildPhasedReviewReportJSON(CapRun, 'ok', 1, 0, 0, 0, 0, 0, C, V, P, S));
    try
      B := TJSONObject(D).Objects['budget'];
      AssertEquals('call_cap_s', 6, B.Get('call_cap_s', -1));
      AssertEquals('probe_cap_s', 2, B.Get('probe_cap_s', -1));
      AssertEquals('capped_calls', 2, B.Get('capped_calls', -1));
      AssertEquals('retried_calls', 1, B.Get('retried_calls', -1));
    finally
      D.Free;
    end;
  finally
    GCallsOn := False;
    CapEnvEnd(E);
  end;
end;

{ D5.44-14 }
procedure TTestPhasedCallCap.TestD54414Stdout;
const
  Line21 = '- teto por chamada: 2 chamada(s) cortada(s), 1 repetida(s) (perfil externo 6s, sonda 2s)';
  Line10 = '- teto por chamada: 1 chamada(s) cortada(s), 0 repetida(s) (perfil externo 6s, sonda 2s)';
var
  E: TCapEnv;
  Out, Other: string;
  SL: TStringList;
  i, At: Integer;
  Re: TRegExpr;
begin
  CapEnvBegin(E, []);
  SL := TStringList.Create;
  Re := TRegExpr.Create(CorteRe);
  try
    SetPhasedBudgetMs(24000);
    AssertEquals('sem corte, sem a linha', 0, Pos('- teto por chamada: ', PhasedRunLines('', nil)));
    GCappedCalls := 2;
    GRetriedCalls := 1;
    Out := PhasedRunLines('', Unans(['budget_exhausted', 'call_capped', 'call_capped']));
    SL.Text := Out;
    At := SL.IndexOf(Line21);
    AssertTrue('a linha do teto: ' + Out, At > 0);
    AssertEquals('logo depois do orçamento: ' + Out, 1, Pos('- orçamento: ', SL[At - 1]));
    AssertTrue('cobertura parcial: ' + Out,
      SL.IndexOf('- cobertura parcial: 3 pergunta(s) sem resposta (budget_exhausted=1, call_capped=2)') >= 0);
    for i := 0 to SL.Count - 1 do
      AssertFalse('CORTE_RE: ' + SL[i], Re.Exec(SL[i]));
    GCappedCalls := 1;
    GRetriedCalls := 0;
    Other := PhasedRunLines('', nil);
    AssertTrue('1 corte, 0 repetição: ' + Other, Pos(Line10 + LineEnding, Other) > 0);
    AssertEquals('ComparableBody ignora a linha do teto', ComparableBody('a' + LineEnding + Line21 + LineEnding + 'b'),
      ComparableBody('a' + LineEnding + Line10 + LineEnding + 'b'));
    AssertEquals('ComparableBody ignora a linha do teto (ausente)', ComparableBody('a' + LineEnding + 'b'),
      ComparableBody('a' + LineEnding + Line10 + LineEnding + 'b'));
  finally
    Re.Free;
    SL.Free;
    CapEnvEnd(E);
  end;
end;

{ D5.44-15 }
procedure TTestPhasedCallCap.TestD54415Reset;
var
  E: TCapEnv;
begin
  CapEnvBegin(E, []);
  try
    GCappedCalls := 3;
    GRetriedCalls := 2;
    ResetPhasedRunState;
    AssertEquals('ResetPhasedRunState: capped', 0, GCappedCalls);
    AssertEquals('ResetPhasedRunState: retried', 0, GRetriedCalls);
    GCappedCalls := 3;
    GRetriedCalls := 2;
    StartPhasedBudget;
    AssertEquals('StartPhasedBudget: capped', 0, GCappedCalls);
    AssertEquals('StartPhasedBudget: retried', 0, GRetriedCalls);
    GCappedCalls := 3;
    GRetriedCalls := 2;
    SetPhasedBudgetMs(24000);
    AssertEquals('SetPhasedBudgetMs: capped', 0, GCappedCalls);
    AssertEquals('SetPhasedBudgetMs: retried', 0, GRetriedCalls);
  finally
    CapEnvEnd(E);
  end;
end;

{ D5.44-16 }
procedure TTestPhasedCallCap.TestD54416RetryAllowed;
begin
  AssertTrue('cabe', CapCutRetryAllowed(False, False, 6, 24000));
  AssertFalse('sonda', CapCutRetryAllowed(True, False, 6, 24000));
  AssertFalse('já repetida', CapCutRetryAllowed(False, True, 6, 24000));
  AssertTrue('6 < 7', CapCutRetryAllowed(False, False, 6, 7000));
  AssertFalse('6999', CapCutRetryAllowed(False, False, 6, 6999));
  AssertFalse('6000', CapCutRetryAllowed(False, False, 6, 6000));
  AssertFalse('sem teto', CapCutRetryAllowed(False, False, 0, 24000));
  AssertFalse('sem orçamento', CapCutRetryAllowed(False, False, 6, -1));
end;

{ D5.44-17: one retry per question, even with two external tiers }
procedure TTestPhasedCallCap.TestD54417OneRetryPerQuestion;
var
  E: TCapEnv;
  R: TCapRun;
begin
  CapEnvBegin(E, ['KP_ZERO_STUB_SLEEP_PROVIDER=x1,x2', 'KP_ZERO_STUB_SLEEP_S=5']);
  try
    SetPhasedBudgetMs(8000);
    R := CapLadder(E, 'q1', ['x1', 'x2']);
    AssertEquals('ordem das chamadas', 'x1,x1,x2', JoinCalls(R.Calls));
    AssertEquals('GCappedCalls', 3, GCappedCalls);
    AssertEquals('GRetriedCalls', 1, GRetriedCalls);
    AssertEquals('call_capped', R.Res.Reason);
  finally
    CapEnvEnd(E);
  end;
  { the first cut of the ladder is on x2: x1 fails without a cut and is never repeated }
  CapEnvBegin(E, ['KP_ZERO_STUB_FAIL_PROVIDER=x1', 'KP_ZERO_STUB_SLEEP_PROVIDER=x2', 'KP_ZERO_STUB_SLEEP_S=5']);
  try
    SetPhasedBudgetMs(8000);
    R := CapLadder(E, 'q1', ['x1', 'x2']);
    AssertEquals('variante: ordem das chamadas', 'x1,x2,x2', JoinCalls(R.Calls));
    AssertEquals('variante: call_capped', 'call_capped', R.Res.Reason);
  finally
    CapEnvEnd(E);
  end;
end;

{ D5.44-18: the cut opens the breaker (N = 1), and the retry is skipped by it }
procedure TTestPhasedCallCap.TestD54418BreakerBeatsRetry;
var
  E: TCapEnv;
  R: TCapRun;
  SL: TStringList;
  At: Integer;
begin
  CapEnvBegin(E, ['KP_ZERO_STUB_SLEEP_PROVIDER=x1', 'KP_ZERO_STUB_SLEEP_S=5', 'KP_REVIEW_PHASED_BREAKER_N=1']);
  SL := TStringList.Create;
  try
    SetPhasedBudgetMs(8000);
    R := CapLadder(E, 'q1', ['x1']);
    SL.Text := R.Log;
    At := SL.IndexOf('  - q1 tier 1 x1' + CutLine + '2s)' + RetrySuffix);
    AssertTrue('linha do corte com o sufixo: ' + R.Log, At >= 0);
    AssertTrue('depois, o pulo pelo disjuntor: ' + R.Log,
      SL.IndexOf('  - q1 tier 1 x1: pulado (disjuntor aberto: timeout)') > At);
    AssertEquals('x1 uma vez', 1, CountOf(R.Calls, 'x1'));
    AssertEquals('GRetriedCalls', 0, GRetriedCalls);
    AssertEquals('call_capped', R.Res.Reason);
  finally
    SL.Free;
    CapEnvEnd(E);
  end;
end;

initialization
  RegisterTest(TTestPhasedCallCap);

end.
