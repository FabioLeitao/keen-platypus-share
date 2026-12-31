unit kpphasedrunstate;

{$mode objfpc}{$H+}

{ The state of one run: breaker per profile, budget and clock, calls per tier, probe, no-tools list (ADR-0021).
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, kpphasedclaims;

type
  { the breaker of one profile in this run (indexed by the shown name, "(ativo)" for the active one) }
  TBreakerEntry = record
    Name: string;
    Cls: string;      { class of the current run of same-class failures }
    Count: Integer;   { length of that run }
    Open: Boolean;
    OpenCls: string;
    OpenK: Integer;   { failures in a row when it opened }
  end;
  TBreakerStates = array of TBreakerEntry;

  TPhasedClockFn = function: QWord;

  { one harness call of the run, the probe included, for the tier lines and tiers[] }
  TTierCall = record
    Profile: string;
    Ok: Boolean;
    Secs: Integer;
    Probe: Boolean;
    { #553: the matrix stage (or probe), never the file, and how the call ended (ok or the failure class) }
    Stage, Outcome: string;
  end;
  TTierCalls = array of TTierCall;
  { 5.25: a matrix question left without a valid answer }
  TUnanswered = record
    Stage, Target, Reason: string;
  end;
  TUnansweredList = array of TUnanswered;

  { the tier-1 probe of this run (5.24, contract 3); Result '' = stage 2 did not run }
  TProbeRecord = record
    Profile, Result, Cls: string;
    Secs: Integer;
  end;

var
  { Profiles that already returned "does not support tools" in this run. }
  GNoTools: TStringList;
  GTierCalls: TTierCalls;
  GReserveUsed: TStrArr;
  GProbe: TProbeRecord;
  GRunElapsedS: Int64 = 0;  { the elapsed seconds the stdout and the report of this run both show }
  GBudgetMs: Int64 = 0;          { 0 = no budget (the caller passed no deadline) }
  GBudgetDeadlineS: Int64 = 0;
  GBudgetPct: Int64 = 0;
  GBudgetExhausted: Boolean = False;
  { 5.44: calls cut by the per-call cap (the probe and the retries included), and retries that called }
  GCappedCalls: Integer = 0;
  GRetriedCalls: Integer = 0;
  { 5.36 contract 10: the duration of stage 1 (-1 = it did not run) and the LLM seconds since
    StartPhasedLlmBudget, frozen with GRunElapsedS by FreezePhasedElapsed }
  GStage1S: Int64 = -1;
  GLlmElapsedS: Int64 = 0;
  { 5.45: P of this run (KP_REVIEW_PHASED_PARALLEL); wired to budget.parallel in the report }
  GPhasedParallel: Integer = 1;
  { files in the current harness call (1 = omit calls[].files in the report) }
  GCallFileCount: Integer = 1;
  { 5.45: current job/slot for the ladder call and the run log (set by the pool coordinator) }
  GPhasedLlmJob: Integer = 0;
  GPhasedLlmSlot: Integer = 0;
  GLastSentPromptBySlot: array[0..15] of string; { PhasedParallelMax slots }
  { 5.45 D5.45-20: probe runs inside the stage-2 pool when P > 1 }
  GParallelProbeDeferred: Boolean = False;

const
  { 5.45 (keen-platypus#533): KP_REVIEW_PHASED_PARALLEL defaults (S22 = 4 on --pr) }
  PhasedParallelDefaultPr = 4;
  PhasedParallelMax = 16;

{ the class of a failed call (contract 1 of 5.24); Clipped = shortened by the budget and less than
  1000 ms of it left when the call came back }
function CallFailureClass(const ErrMsg: string; Code: Integer; Clipped: Boolean): string;
function FailureClassIsPermanent(const Cls: string): Boolean;
{ KP_REVIEW_PHASED_BREAKER_N: 1..100, anything else 3 }
function ParseBreakerN(const S: string): Integer;
{ one event of a profile (a failure class, 'ok' or 'format_error'); True when this event opened it }
function BreakerStep(var E: TBreakerEntry; const Event: string; N: Integer): Boolean;
{ the round budget in ms for KP_REVIEW_PHASED_DEADLINE_S / _BUDGET_PCT ('' = absent); 0 = off }
function BudgetMs(const DeadlineS, Pct: string): Int64;
{ the timeout of one call: RemainingMs < 0 = no budget; 0 = do not call }
function EffectiveTimeoutS(StageS: Integer; RemainingMs: Int64; out Clipped: Boolean): Integer;
{ ---- 5.44 (keen-platypus#530): the per-call cap of an external profile, a fraction of the budget ---- }
{ KP_REVIEW_PHASED_CALL_CAP_PCT / _PROBE_CAP_PCT: an integer 1..100, anything else Default }
function ParseCapPct(const S: string; Default: Integer): Integer;
{ the cap in seconds for a budget and a pct: max(1, budget_s * pct div 100); 0 without a budget }
function CapSecondsOf(BudgetMs: Int64; Pct: Integer): Integer;
{ the cap of a question (Probe = False) or of the probe of this run; 0 without a budget }
function PhasedCallCapS(Probe: Boolean): Integer;
{ the timeout of one call under the cap (CapS = 0: no cap); CapBound = the cap, not the stage nor the
  budget, is what limits it (a tie with the budget is the budget's) }
function CappedCallTimeoutS(StageS: Integer; RemainingMs: Int64; CapS: Integer;
  out Clipped, CapBound: Boolean): Integer;
{ a call cut by the cap gets one retry on the same profile: never the probe, once per ladder, and only
  while the rest of the budget is strictly more than a whole cap }
function CapCutRetryAllowed(Probe, AlreadyRetried: Boolean; CapS: Integer; RemainingMs: Int64): Boolean;
{ test seams: the clock (nil = GetTickCount64) and a budget armed now, without RunPhased }
procedure SetPhasedClock(Fn: TPhasedClockFn);
procedure SetPhasedBudgetMs(Ms: Int64);
{ clears the breaker, the budget and the tier records (RunPhased does it; tests restore with it) }
procedure ResetPhasedRunState;
function PhasedBreakerStates: TBreakerStates;
function PhasedTierCalls: TTierCalls;
{ the "- tier <perfil>: ..." lines, in the order of each profile's first call }
function FormatTierLines(const Calls: TTierCalls; const Br: TBreakerStates): TStrArr;
{ 5.27 (tests): the elapsed seconds the report of the run shows }
function PhasedRunElapsedS: Int64;
function BreakerIsOpen(const Name: string; out Cls: string): Boolean;
procedure BreakerEvent(const Name, Event: string; Log: TStringList);
procedure AddUniqueName(var A: TStrArr; const V: string);
procedure AddTierCall(const Profile: string; Ok: Boolean; Secs: Integer; Probe: Boolean; const Stage, Outcome: string);
procedure StartPhasedBudget;
{ 5.36 contract 0.5: with KP_REVIEW_PHASED_DEADLINE_S unset, the run gets DefaultS seconds (the --pr
  default, 300 s); an explicit value, 0 included, wins }
procedure ApplyPhasedDefaultDeadline(DefaultS: Int64);
function PhasedElapsedMs: Int64;
function PhasedRemainingMs: Int64;
{ 5.36 (correction of the 1st real run, #515): the LLM budget starts when stage 1 ends. From now on
  PhasedRemainingMs counts the same budget (pct of the deadline) from this moment, never past the
  deadline of the run counted from its start. PhasedElapsedMs (the log clock, elapsed_s) is unchanged. }
procedure StartPhasedLlmBudget;
{ 5.36 contract 10: GRunElapsedS and GLlmElapsedS from the clock, the same for the stdout and the report }
{ 5.36 contract 10: StartPhasedLlmBudget ran in this run }
function PhasedLlmStarted: Boolean;
{ KP_REVIEW_PHASED_PARALLEL: 1..PhasedParallelMax; empty or invalid → PhasedParallelDefaultPr on --pr, else 1 }
function PhasedParallelOf(const S: string; PrMode: Boolean): Integer;
{ job/slot for PhasedLogLadder when GPhasedParallel > 1; both 0 when P = 1 }
procedure PhasedModelLogJobSlot(out Job, Slot: Integer);
{ the redacted prompt sent on an exec channel (5.45); slot 0 when P = 1 }
procedure PhasedNoteSentPrompt(Slot: Integer; const Prompt: string);
function PhasedSentPrompt(Slot: Integer): string;
function PhasedSentPromptForApply(Slot: Integer): string;
procedure FreezePhasedElapsed;
{ what is left of the deadline of the run (KP_REVIEW_PHASED_DEADLINE_S, from its start), never below 0;
  -1 = no deadline. Stage 1 is bounded by it. }
function PhasedDeadlineRemainingMs: Int64;
procedure NoteBudgetExhausted(Log: TStringList);
procedure ResetNoToolsTiers;
function PhasedRunLines(const Tier0Line: string; const Unanswered: TUnansweredList): string;

implementation

uses
  fpjson, jsonparser, DateUtils, kpcommon, kpreviewtier0, kpsecuretemp, kpsqlitero, kpphasedlog,
  kpphasedrefusal, kpphasedspend;

{ ---- 5.24 skeletons ---- }

const
  { the error texts that take a profile out of the round on the first occurrence; the list grows
    without touching the logic (5.24, contract 1) }
  PermanentFailurePhrases: array[0..0] of string = ('usage limit has been reached');
  PermanentFailureClass = 'usage_limit';
  BreakerNDefault = 3;

var
  GBreaker: TBreakerStates;

function CallFailureClass(const ErrMsg: string; Code: Integer; Clipped: Boolean): string;
var
  L: string;
  i: Integer;
begin
  L := LowerCase(ErrMsg);
  for i := 0 to High(PermanentFailurePhrases) do
    if Pos(PermanentFailurePhrases[i], L) > 0 then
      Exit(PermanentFailureClass);
  if Clipped then
    Exit('budget_exhausted');
  if Pos('does not support tools', L) > 0 then
    Exit('no_tools');
  if (Code = 124) or (Copy(L, 1, 7) = 'timeout') then
    Exit('timeout');
  if Pos('rate limit', L) > 0 then
    Exit('rate_limit');
  if L = 'resposta final vazia' then
    Exit('empty_answer');
  Result := 'harness_error';
end;

function FailureClassIsPermanent(const Cls: string): Boolean;
begin
  Result := Cls = PermanentFailureClass;
end;

function ParseBreakerN(const S: string): Integer;
begin
  if not TryStrToInt(Trim(S), Result) or (Result < 1) or (Result > 100) then
    Result := BreakerNDefault;
end;

function BreakerStep(var E: TBreakerEntry; const Event: string; N: Integer): Boolean;
begin
  Result := False;
  if E.Open then
    Exit;
  if (Event = 'ok') or (Event = 'format_error') then
  begin
    E.Cls := '';
    E.Count := 0;
    Exit;
  end;
  { a cut by the budget and a profile without tools say nothing about the profile's health }
  if (Event = '') or (Event = 'budget_exhausted') or (Event = 'no_tools') then
    Exit;
  if Event = E.Cls then
    Inc(E.Count)
  else
  begin
    E.Cls := Event;
    E.Count := 1;
  end;
  if FailureClassIsPermanent(Event) or (E.Count >= N) then
  begin
    E.Open := True;
    E.OpenCls := Event;
    E.OpenK := E.Count;
    Result := True;
  end;
end;

function BreakerIndex(const Name: string): Integer;
var
  k: Integer;
begin
  for k := 0 to High(GBreaker) do
    if GBreaker[k].Name = Name then
      Exit(k);
  k := Length(GBreaker);
  SetLength(GBreaker, k + 1);
  GBreaker[k].Name := Name;
  GBreaker[k].Cls := '';
  GBreaker[k].Count := 0;
  GBreaker[k].Open := False;
  GBreaker[k].OpenCls := '';
  GBreaker[k].OpenK := 0;
  Result := k;
end;

function BreakerIsOpen(const Name: string; out Cls: string): Boolean;
var
  k: Integer;
begin
  Cls := '';
  for k := 0 to High(GBreaker) do
    if (GBreaker[k].Name = Name) and GBreaker[k].Open then
    begin
      Cls := GBreaker[k].OpenCls;
      Exit(True);
    end;
  Result := False;
end;

{ one event of a profile in this run; says it once when the breaker opens }
procedure BreakerEvent(const Name, Event: string; Log: TStringList);
var
  k: Integer;
begin
  k := BreakerIndex(Name);
  if BreakerStep(GBreaker[k], Event, ParseBreakerN(KpGetenv('KP_REVIEW_PHASED_BREAKER_N'))) and (Log <> nil) then
    Log.Add('  - disjuntor aberto: ' + Name + ' (' + GBreaker[k].OpenCls + ', ' + IntToStr(GBreaker[k].OpenK) +
      ' falha(s) seguida(s)); pulado no resto da rodada');
end;

procedure AddUniqueName(var A: TStrArr; const V: string);
var
  i: Integer;
begin
  for i := 0 to High(A) do
    if A[i] = V then
      Exit;
  SetLength(A, Length(A) + 1);
  A[High(A)] := V;
end;

const
  { the order of unanswered[].reason, which the "cobertura parcial" line follows (5.25) }
  { 5.44: call_capped right after budget_exhausted, the order of the partial coverage line }
  UnansweredReasons: array[0..5] of string = ('budget_exhausted', 'call_capped', 'breaker_open',
    'external_not_authorized', 'format_error', 'harness_error');

procedure AddTierCall(const Profile: string; Ok: Boolean; Secs: Integer; Probe: Boolean; const Stage, Outcome: string);
var
  k: Integer;
begin
  k := Length(GTierCalls);
  SetLength(GTierCalls, k + 1);
  GTierCalls[k].Profile := Profile;
  GTierCalls[k].Ok := Ok;
  GTierCalls[k].Secs := Secs;
  GTierCalls[k].Probe := Probe;
  GTierCalls[k].Stage := Stage;
  GTierCalls[k].Outcome := Outcome;
end;

const
  BudgetPctDefault = 80;
  BudgetDeadlineMax = 604800;

var
  GPhasedClock: TPhasedClockFn = nil;
  GBudgetStart: QWord = 0;
  { 5.36: PhasedRemainingMs counts from here once StartPhasedLlmBudget ran (0 = from the start of the run) }
  GLlmStart: QWord = 0;
  GLlmCapMs: Int64 = -1;  { what was left of the deadline at StartPhasedLlmBudget; -1 = no cap }

function ParseBudgetPct(const Pct: string): Int64;
begin
  if not TryStrToInt64(Trim(Pct), Result) or (Result < 1) or (Result > 100) then
    Result := BudgetPctDefault;
end;

function ParseDeadlineS(const DeadlineS: string): Int64;
begin
  if not TryStrToInt64(Trim(DeadlineS), Result) or (Result < 1) or (Result > BudgetDeadlineMax) then
    Result := 0;
end;

function BudgetMs(const DeadlineS, Pct: string): Int64;
begin
  Result := (ParseDeadlineS(DeadlineS) * ParseBudgetPct(Pct) div 100) * 1000;
end;

function EffectiveTimeoutS(StageS: Integer; RemainingMs: Int64; out Clipped: Boolean): Integer;
begin
  Clipped := False;
  Result := StageS;
  if RemainingMs < 0 then
    Exit;
  if RemainingMs < 1000 then
  begin
    Clipped := True;
    Exit(0);
  end;
  if RemainingMs div 1000 < StageS then
  begin
    Result := RemainingMs div 1000;
    Clipped := True;
  end;
end;

{ 5.44: a percentage from 1 to 100; anything else (absent, 0, above 100, not a number) is the default }
function ParseCapPct(const S: string; Default: Integer): Integer;
var
  V: Integer;
begin
  if TryStrToInt(Trim(S), V) and (V >= 1) and (V <= 100) then
    Result := V
  else
    Result := Default;
end;

{ 5.44: the cap in seconds over the fixed budget, never below 1 s (kp-acp reads a timeout <= 0 as its
  long default); 0 = no budget, so no cap }
function CapSecondsOf(BudgetMs: Int64; Pct: Integer): Integer;
begin
  if BudgetMs <= 0 then
    Exit(0);
  Result := (BudgetMs div 1000) * Pct div 100;
  if Result < 1 then
    Result := 1;
end;

{ 5.44: the cap of a call to an external profile (the probe has its own), read on every call. #533: the
  question cap defaults to 100% (no cap below the budget); the 25% of S5.44-1 was never measured }
function PhasedCallCapS(Probe: Boolean): Integer;
begin
  if GBudgetMs <= 0 then
    Exit(0);
  if Probe then
    Result := CapSecondsOf(GBudgetMs, ParseCapPct(KpGetenv('KP_REVIEW_PHASED_PROBE_CAP_PCT'), 10))
  else
    Result := CapSecondsOf(GBudgetMs, ParseCapPct(KpGetenv('KP_REVIEW_PHASED_CALL_CAP_PCT'), 100));
end;

{ 5.44: the cap limits only below the stage timeout and strictly below what is left of the budget; on a
  tie the budget limits, as before 5.44 }
function CappedCallTimeoutS(StageS: Integer; RemainingMs: Int64; CapS: Integer;
  out Clipped, CapBound: Boolean): Integer;
var
  T: Integer;
begin
  T := StageS;
  CapBound := False;
  if (CapS > 0) and (CapS < StageS) and ((RemainingMs < 0) or (CapS < RemainingMs div 1000)) then
  begin
    CapBound := True;
    T := CapS;
  end;
  Result := EffectiveTimeoutS(T, RemainingMs, Clipped);
end;

{ 5.44: the one retry of a call cut by the cap: never the probe, once per ladder, and only with a whole
  cap still left in the budget }
function CapCutRetryAllowed(Probe, AlreadyRetried: Boolean; CapS: Integer; RemainingMs: Int64): Boolean;
begin
  Result := (not Probe) and (not AlreadyRetried) and (CapS > 0) and (RemainingMs >= 0) and
    (CapS < RemainingMs div 1000);
end;

function PhasedNowMs: QWord;
begin
  if Assigned(GPhasedClock) then
    Result := GPhasedClock()
  else
    Result := GetTickCount64;
end;

procedure SetPhasedClock(Fn: TPhasedClockFn);
begin
  GPhasedClock := Fn;
end;

procedure SetPhasedBudgetMs(Ms: Int64);
begin
  GBudgetMs := Ms;
  GBudgetDeadlineS := Ms div 1000;
  GBudgetPct := 100;
  GBudgetExhausted := False;
  GCappedCalls := 0;
  GRetriedCalls := 0;
  GBudgetStart := PhasedNowMs;
  GLlmStart := 0;
  GLlmCapMs := -1;
end;

{ the round budget of RunPhased: from the caller's deadline, on the monotonic clock marked now }
procedure StartPhasedBudget;
begin
  GBudgetDeadlineS := ParseDeadlineS(KpGetenv('KP_REVIEW_PHASED_DEADLINE_S'));
  GBudgetPct := ParseBudgetPct(KpGetenv('KP_REVIEW_PHASED_BUDGET_PCT'));
  GBudgetMs := BudgetMs(KpGetenv('KP_REVIEW_PHASED_DEADLINE_S'), KpGetenv('KP_REVIEW_PHASED_BUDGET_PCT'));
  GBudgetExhausted := False;
  GCappedCalls := 0;
  GRetriedCalls := 0;
  GBudgetStart := PhasedNowMs;
  GLlmStart := 0;
  GLlmCapMs := -1;
end;

procedure ApplyPhasedDefaultDeadline(DefaultS: Int64);
begin
  if Trim(KpGetenv('KP_REVIEW_PHASED_DEADLINE_S')) <> '' then
    Exit;
  { measured from the start of the run (StartPhasedBudget), like an explicit deadline }
  GBudgetDeadlineS := ParseDeadlineS(IntToStr(DefaultS));
  GBudgetMs := (GBudgetDeadlineS * GBudgetPct div 100) * 1000;
end;

function PhasedElapsedMs: Int64;
var
  N: QWord;
begin
  N := PhasedNowMs;
  if N <= GBudgetStart then
    Result := 0
  else
    Result := Int64(N - GBudgetStart);
end;

{ -1 = no budget; else what is left of it, never below 0 }
function PhasedRemainingMs: Int64;
var
  N: QWord;
  Used: Int64;
begin
  if GBudgetMs <= 0 then
    Exit(-1);
  if GLlmStart = 0 then
    Used := PhasedElapsedMs
  else
  begin
    N := PhasedNowMs;
    Used := 0;
    if N > GLlmStart then
      Used := Int64(N - GLlmStart);
  end;
  Result := GBudgetMs - Used;
  if (GLlmStart <> 0) and (GLlmCapMs >= 0) and (GLlmCapMs - Used < Result) then
    Result := GLlmCapMs - Used;
  if Result < 0 then
    Result := 0;
end;

procedure StartPhasedLlmBudget;
begin
  GLlmCapMs := PhasedDeadlineRemainingMs;
  GLlmStart := PhasedNowMs;
  if GLlmStart = 0 then
    GLlmStart := 1;
end;

function PhasedLlmStarted: Boolean;
begin
  Result := GLlmStart <> 0;
end;

procedure FreezePhasedElapsed;
var
  N: QWord;
begin
  GRunElapsedS := PhasedElapsedMs div 1000;
  GLlmElapsedS := 0;
  if GLlmStart <> 0 then
  begin
    N := PhasedNowMs;
    if N > GLlmStart then
      GLlmElapsedS := Int64(N - GLlmStart) div 1000;
  end;
end;

function PhasedDeadlineRemainingMs: Int64;
begin
  if GBudgetDeadlineS <= 0 then
    Exit(-1);
  Result := GBudgetDeadlineS * 1000 - PhasedElapsedMs;
  if Result < 0 then
    Result := 0;
end;

procedure NoteBudgetExhausted(Log: TStringList);
begin
  if GBudgetExhausted then
    Exit;
  GBudgetExhausted := True;
  if Log <> nil then
    Log.Add('  - orçamento da rodada esgotado aos ' + IntToStr(PhasedElapsedMs div 1000) + 's (orçamento ' +
      IntToStr(GBudgetMs div 1000) + 's = ' + IntToStr(GBudgetPct) + '% de ' + IntToStr(GBudgetDeadlineS) +
      's); nenhuma chamada nova');
end;

procedure ResetPhasedRunState;
var
  N: Integer;
begin
  GProbe.Profile := '';
  GProbe.Result := '';
  GProbe.Cls := '';
  GProbe.Secs := 0;
  GBudgetMs := 0;
  GBudgetDeadlineS := 0;
  GBudgetPct := 0;
  GBudgetExhausted := False;
  GCappedCalls := 0;
  GRetriedCalls := 0;
  GLlmStart := 0;
  GLlmCapMs := -1;
  GBreaker := nil;
  GTierCalls := nil;
  GReserveUsed := nil;
  GRunElapsedS := 0;
  GStage1S := -1;
  GLlmElapsedS := 0;
  GPhasedParallel := 1;
  GCallFileCount := 1;
  GPhasedLlmJob := 0;
  GPhasedLlmSlot := 0;
  GParallelProbeDeferred := False;
  for N := Low(GLastSentPromptBySlot) to High(GLastSentPromptBySlot) do
    GLastSentPromptBySlot[N] := '';
  { 5.28: the refusal and the outcome line of the run }
  ResetPhasedRefusal;
  PhasedLogResetRun;
end;

function PhasedBreakerStates: TBreakerStates;
begin
  Result := Copy(GBreaker);
end;

function PhasedTierCalls: TTierCalls;
begin
  Result := Copy(GTierCalls);
end;

function FormatTierLines(const Calls: TTierCalls; const Br: TBreakerStates): TStrArr;
var
  Order: TStrArr;
  i, j, c, k, sec: Integer;
  Seen: Boolean;
  Line: string;
begin
  Result := nil;
  Order := nil;
  for i := 0 to High(Calls) do
  begin
    Seen := False;
    for j := 0 to High(Order) do
      if Order[j] = Calls[i].Profile then
        Seen := True;
    if not Seen then
    begin
      SetLength(Order, Length(Order) + 1);
      Order[High(Order)] := Calls[i].Profile;
    end;
  end;
  SetLength(Result, Length(Order));
  for j := 0 to High(Order) do
  begin
    c := 0;
    k := 0;
    sec := 0;
    for i := 0 to High(Calls) do
      if Calls[i].Profile = Order[j] then
      begin
        Inc(c);
        if Calls[i].Ok then
          Inc(k);
        Inc(sec, Calls[i].Secs);
      end;
    Line := '- tier ' + Order[j] + ': ' + IntToStr(c) + ' chamada(s), ' + IntToStr(k) + ' ok, ' + IntToStr(sec) + 's';
    for i := 0 to High(Br) do
      if (Br[i].Name = Order[j]) and Br[i].Open then
        Line := Line + '; disjuntor aberto (' + Br[i].OpenCls + ')';
    Result[j] := Line;
  end;
end;

procedure ResetNoToolsTiers;
begin
  if GNoTools = nil then
    GNoTools := TStringList.Create;
  GNoTools.Clear;
  { the breaker lives and dies with GNoTools: per run, and per verdict ladder (5.24, contract 2) }
  GBreaker := nil;
end;

{ the 5.24 lines of the stdout, right after "- **counters:**", each only when it applies }
function PhasedRunLines(const Tier0Line: string; const Unanswered: TUnansweredList): string;
var
  L: TStrArr;
  i, j, n: Integer;
  Parts: string;
begin
  Result := Tier0Line;
  L := FormatTierLines(GTierCalls, GBreaker);
  for i := 0 to High(L) do
    Result := Result + L[i] + LineEnding;
  if Length(GReserveUsed) > 0 then
  begin
    Result := Result + '- reserva usada: ';
    for i := 0 to High(GReserveUsed) do
    begin
      if i > 0 then
        Result := Result + ', ';
      Result := Result + GReserveUsed[i];
    end;
    Result := Result + LineEnding;
  end;
  if GBudgetMs > 0 then
  begin
    { 5.36 contract 10: with the LLM budget started after stage 1, the line shows the LLM seconds and
      stage 1 apart; a run without it (issue, ports) keeps the line of before }
    if (GLlmStart <> 0) and (GStage1S >= 0) then
      Result := Result + '- orçamento: ' + IntToStr(GLlmElapsedS) + 's de ' + IntToStr(GBudgetMs div 1000) +
        's do LLM (' + IntToStr(GBudgetPct) + '% de ' + IntToStr(GBudgetDeadlineS) + 's); estágio 1: ' +
        IntToStr(GStage1S) + 's, fora do orçamento'
    else
      Result := Result + '- orçamento: ' + IntToStr(GRunElapsedS) + 's de ' + IntToStr(GBudgetMs div 1000) + 's (' +
        IntToStr(GBudgetPct) + '% de ' + IntToStr(GBudgetDeadlineS) + 's)';
    if GBudgetExhausted then
      Result := Result + '; esgotado';
    Result := Result + LineEnding;
    { 5.44: only in a run with a cut, so the stdout of a run without one stays as it was }
    if GCappedCalls > 0 then
      Result := Result + '- teto por chamada: ' + IntToStr(GCappedCalls) + ' chamada(s) cortada(s), ' +
        IntToStr(GRetriedCalls) + ' repetida(s) (perfil externo ' + IntToStr(PhasedCallCapS(False)) + 's, sonda ' +
        IntToStr(PhasedCallCapS(True)) + 's)' + LineEnding;
    Result := Result + TopCallLine(PhasedTopCall);
  end;
  if Length(Unanswered) > 0 then
  begin
    Parts := '';
    for j := 0 to High(UnansweredReasons) do
    begin
      n := 0;
      for i := 0 to High(Unanswered) do
        if Unanswered[i].Reason = UnansweredReasons[j] then
          Inc(n);
      if n > 0 then
      begin
        if Parts <> '' then
          Parts := Parts + ', ';
        Parts := Parts + UnansweredReasons[j] + '=' + IntToStr(n);
      end;
    end;
    Result := Result + '- cobertura parcial: ' + IntToStr(Length(Unanswered)) + ' pergunta(s) sem resposta (' +
      Parts + ')' + LineEnding;
  end;
end;

function PhasedRunElapsedS: Int64;
begin
  Result := GRunElapsedS;
end;

function PhasedParallelOf(const S: string; PrMode: Boolean): Integer;
var
  N: Integer;
begin
  if TryStrToInt(Trim(S), N) and (N >= 1) and (N <= PhasedParallelMax) then
    Exit(N);
  if PrMode then
    Result := PhasedParallelDefaultPr
  else
    Result := 1;
end;

procedure PhasedModelLogJobSlot(out Job, Slot: Integer);
begin
  Job := 0;
  Slot := 0;
  if GPhasedParallel <= 1 then
    Exit;
  Job := GPhasedLlmJob;
  Slot := GPhasedLlmSlot;
  if Job < 1 then
    Job := 1;
  if Slot < 1 then
    Slot := 1;
end;

procedure PhasedNoteSentPrompt(Slot: Integer; const Prompt: string);
begin
  if Slot < 0 then
    Slot := 0;
  if Slot > High(GLastSentPromptBySlot) then
    Slot := High(GLastSentPromptBySlot);
  GLastSentPromptBySlot[Slot] := Prompt;
end;

function PhasedSentPrompt(Slot: Integer): string;
begin
  Result := '';
  if Slot < 0 then
    Exit;
  if Slot > High(GLastSentPromptBySlot) then
    Exit;
  Result := GLastSentPromptBySlot[Slot];
end;

function PhasedSentPromptForApply(Slot: Integer): string;
var
  Idx: Integer;
begin
  if GPhasedParallel > 1 then
  begin
    if Slot < 1 then
      Idx := 0
    else
      Idx := Slot - 1;
    Result := PhasedSentPrompt(Idx);
  end
  else
    Result := PhasedSentPrompt(0);
end;

finalization
  FreeAndNil(GNoTools);

end.
