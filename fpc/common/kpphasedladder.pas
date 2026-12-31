unit kpphasedladder;

{$mode objfpc}{$H+}

{ The profile ladder: answer contract, breaker, budget, tier switch and the call record.
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, kpharnessacp, kpphasedclaims, kpphasedprofiles, kpphasedusage, kpphasedcall;

type
  TLadderAnswer = (laAny, laVerdict, laClaims);

var
{ Ladder calls for the optional phased-report `calls` array. Off outside
  ExecutePhasedMatrixStages, so unit tests that build the JSON omit the field. }
  { keen-platypus#465: every harness call of the run, with its model and tokens (calls[]) }
  GCalls: TCallRecords;
  GCallsOn: Boolean = False;
  { the last call RunLadder made: the model of an opinion }
  GLastCallModel: TCallModel;
  GLastCallProfile: string;
  GLastCallMade: Boolean;
  { keen-platypus#533: the prompt that call sent, redacted when the tier is external (kpphasedredaction) }
  GLastSentPrompt: string;

{ laAny accepts any non-empty harness answer. laVerdict and laClaims are the
  format_error contracts: a miss climbs the ladder instead of counting as a review. }
function AnswerMeetsContract(Answer: TLadderAnswer; const Text: string;
  out Why: string; out Dropped: Integer): Boolean;
function RunVerdictLadder(const Names: TStrArr; const Profiles: TProfileList;
  const Cwd, Prompt, SessPrefix: string; TimeoutS, MaxTurns: Integer; Log: TStringList;
  out Res: TCallResult; out UsedProfile: string; var FormatErrors: Integer): Boolean;
{ one question through the ladder on the exec transport, without resetting the run state (tests) }
function RunPhasedLadder(const StageLabel: string; const Names: TStrArr; const Profiles: TProfileList;
  const Cwd, Prompt: string; TimeoutS: Integer; Log: TStringList; out Res: TCallResult;
  out UsedProfile: string): Boolean;
{ 5.44: why a ladder left its question unanswered (unanswered[].reason), the first rule that holds:
  budget_exhausted, external_not_authorized, breaker_open, format_error, call_capped, harness_error }
function LadderUnansweredReason(BudgetStop: Boolean; Attempted, ConsentSkips, BreakerSkips: Integer;
  LastFormat, LastCapCut: Boolean): string;
function RunLadder(const StageLabel: string; const Names: TStrArr; const Profiles: TProfileList;
  Acp: TAcpHelper; AllowExternal: Boolean; const Cwd, Prompt, Model, Effort, ExecProfile, Mode, LastOwn,
  ParentFile, SessPrefix: string; TimeoutS, MaxTurns: Integer; var SessSeq: Integer; Log: TStringList;
  out Res: TCallResult; out UsedProfile, OwnSess: string; Answer: TLadderAnswer;
  var FormatErrors: Integer; IsProbe: Boolean = False): Boolean;

implementation

uses
  fpjson, jsonparser, DateUtils, kpreviewtier0, kpsecuretemp, kpphasedreportcomment, kpsqlitero, kpphasedlog,
  kpphasedrefusal, kpphasedmatrix, kpphasedrunstate, kpphasedladderstep, kpphasedllmpool;

{ What leaves the machine for an external profile goes through kp-redact first (the anti-leak
  filter, RE2, fail-closed): when it is missing or fails, the tier is skipped, never sent as is. }
function AnswerMeetsContract(Answer: TLadderAnswer; const Text: string;
  out Why: string; out Dropped: Integer): Boolean;
var
  Claims: TClaims;
begin
  Why := '';
  Dropped := 0;
  case Answer of
    laVerdict:
      begin
        Result := ParseVerdict(Text).Kind <> '';
        if not Result then
          Why := 'resposta sem veredito reconhecível';
      end;
    laClaims:
      begin
        Claims := ParseClaimsEx(Text, 64, Dropped);
        { contract 12: a batch may answer only with NO_CLAIMS|<file> lines; per-file coverage decides the rest }
        Result := (Length(Claims) > 0) or AnswerSaysNoClaims(Text) or AnswerHasFileNoClaims(Text);
        if not Result then
          Why := 'resposta sem CLAIM válido nem NO_CLAIMS';
      end;
  else
    Result := True;
  end;
end;

function LadderUnansweredReason(BudgetStop: Boolean; Attempted, ConsentSkips, BreakerSkips: Integer;
  LastFormat, LastCapCut: Boolean): string;
{ why the question got no answer (5.25, unanswered[].reason; 5.44 adds call_capped): the first rule that
  holds decides }
begin
  if BudgetStop then
    Result := 'budget_exhausted'
  else if (Attempted = 0) and (ConsentSkips > 0) then
    Result := 'external_not_authorized'
  else if (Attempted = 0) and (BreakerSkips > 0) then
    Result := 'breaker_open'
  else if LastFormat then
    Result := 'format_error'
  else if LastCapCut then
    Result := 'call_capped'
  else
    Result := 'harness_error';
end;

function RunLadder(const StageLabel: string; const Names: TStrArr; const Profiles: TProfileList;
  Acp: TAcpHelper; AllowExternal: Boolean; const Cwd, Prompt, Model, Effort, ExecProfile, Mode, LastOwn,
  ParentFile, SessPrefix: string; TimeoutS, MaxTurns: Integer; var SessSeq: Integer; Log: TStringList;
  out Res: TCallResult; out UsedProfile, OwnSess: string; Answer: TLadderAnswer;
  var FormatErrors: Integer; IsProbe: Boolean): Boolean;
var
  i, Attempted, k, CallTimeout, CallRec, CapS: Integer;
  Shown, How, Reason, SendPrompt, Egress, Cls: string;
  Clipped: Boolean;
  CapBound, IsRetry: Boolean;
  Cur: TLadderCursor;
  Ctx: TLadderContext;
  Spec: TLadderCallSpec;
  Step: TLadderStepKind;
  StopOk, StopRun: Boolean;
  Plan: TSessionPlan;
  Ext: Boolean;
  PreSess, CallSess, EvPath, EvWhy, UsageSrc, ModelTxt: string;
  PreSize, Offset, ProxyIdBefore: Int64;
  SessU: TSessionUsage;
  CM: TCallModel;
  ProxyCfg, ProxyMarkOk: Boolean;
  ProxyRes, ProxyErr: string;
  ProxyT0, ProxyT1: Double;
  PRows: TProxyRows;
  PModels, PProviders: TStrArr;
  CallT0: QWord;
  LHave: Boolean;
  LCmd: TStringArray;
  LExit: Integer;
  ParallelForcedNew: Boolean;

  function ProfileModelOf(const N: string): string;
  var
    j: Integer;
  begin
    if N = '' then
      j := FindProfile(ActiveProfileName(Profiles), Profiles)
    else
      j := FindProfile(N, Profiles);
    if j >= 0 then
      Result := Profiles[j].Model
    else
      Result := '';
  end;

  { 5.28, contract 3: one model line of the run log per tier tried or skipped }
  procedure LadderLine(const Outcome, Why: string; Ms: Int64);
  var
    O: string;
    LogJob, LogSlot: Integer;
  begin
    O := Outcome;
    if (O = 'failed') and (Why = 'format_error') then
      O := 'invalid';
    LadderLogJobSlot(Ctx, LogJob, LogSlot);
    PhasedLogLadder(StageLabel, IsProbe, i + 1, Shown, Acp = nil, O, Why, Ms, LHave, LCmd, LExit, LogJob,
      LogSlot);
  end;

begin
  { 5.28, contract 4: after the first ladder of the issue and ports entries an exit is not a refusal }
  NotePhasedModelCall;
  UsedProfile := '';
  LHave := False;
  LCmd := nil;
  LExit := -1;
  CallT0 := 0;
  GLastCallMade := False;
  GLastCallProfile := '';
  GLastSentPrompt := '';
  OwnSess := '';
  Result := False;
  Attempted := 0;
  LadderInit(Cur);
  Ctx := Default(TLadderContext);
  Ctx.IsProbe := IsProbe;
  Ctx.StageLabel := StageLabel;
  Ctx.Names := Names;
  Ctx.Profiles := Profiles;
  Ctx.AllowExternal := AllowExternal;
  Ctx.Prompt := Prompt;
  Ctx.TimeoutS := TimeoutS;
  Ctx.Acp := Acp;
  Ctx.Log := Log;
  Res.Ok := False;
  Res.Text := '';
  Res.Code := 1;
  Res.Secs := 0;
  Res.PromptTok := 0;
  Res.CachedTok := 0;
  Res.CompTok := 0;
  Res.ErrMsg := '';
  Res.SessionId := '';
  Res.Note := '';
  Res.UsageKnown := False;
  Res.ToolCount := 0;
  Res.Denied := '';
  Res.ConsentDenied := False;
  Res.Failure := '';
  Res.Reason := '';
  while True do
  begin
    Step := LadderNext(Ctx, Cur, Spec);
    if Step = lsDone then
      Break;
    if Step = lsExhausted then
      Break;
    if Step <> lsCall then
      Continue;
    i := Spec.TierIx;
    Shown := Spec.Shown;
    SendPrompt := Spec.SendPrompt;
    Egress := Spec.Egress;
    CallTimeout := Spec.CallTimeout;
    CapS := Spec.CapS;
    Clipped := Spec.Clipped;
    CapBound := Spec.CapBound;
    IsRetry := Spec.IsRetry;
    Inc(Attempted);
    if IsRetry then
      Inc(GRetriedCalls);
    Inc(SessSeq);
    Plan := PlanSessionForCall(Mode, LastOwn, ParentFile, SessPrefix + '-' + IntToStr(SessSeq), ParallelForcedNew);
    Plan.Tag := 'kp-phased';
    Plan.Title := SanitizeOneLine(StageLabel, 80);
    Plan.ExecProfile := ExecProfile;
    if ParallelForcedNew then
      Log.Add('  - ' + StageLabel + ' tier ' + IntToStr(i + 1) + ' ' + Shown + ': sessão nova (paralelo)');
    if Plan.Resume <> '' then
      How := 'resume ' + Plan.Resume
    else if Plan.Fork <> '' then
      How := 'fork ' + Plan.Fork + ' -> ' + Plan.Init
    else
      How := 'nova ' + Plan.Init;
    { keen-platypus#465: the size of the session store before the call delimits what this call adds }
    PreSess := Plan.Resume;
    if PreSess = '' then
      PreSess := Plan.Fork;
    PreSize := 0;
    if (PreSess <> '') and SessionEventsPathFor(PreSess, EvPath, EvWhy) then
      PreSize := SessionEventsSize(EvPath);
    { the proxy mark is read on every call of the proxy's profile: whether the session will resolve
      is only known after the call }
    ProxyCfg := ProxyConfiguredFor(Spec.ProfileName, Profiles);
    ProxyMarkOk := False;
    ProxyIdBefore := 0;
    ProxyErr := '';
    if ProxyCfg then
      ProxyMarkOk := ProxyReadMark(ProxyEnv('KP_PROXY_REQUESTS_DB'), ProxyIdBefore, ProxyErr);
    ProxyT0 := (LocalTimeToUniversal(Now) - UnixDateDelta) * 86400;
    { the processes of the call are not tool lines; its last one goes to the model line }
    CallT0 := GetTickCount64;
    PhasedLogSuspendTools;
    if Acp <> nil then
    begin
      Res := CallAcp(Acp, Spec.ProfileName, Cwd, SendPrompt, Model, Effort, Plan, CallTimeout);
      How := 'acp';
      if Res.SessionId <> '' then
        How := How + ' ' + Res.SessionId;
      if Res.Note <> '' then
        How := How + '; ' + Res.Note;
    end
    else if (GPhasedParallel > 1) and (Acp = nil) and (GPhasedLlmSlot > 0) then
    begin
      Res := RunHarnessCallSlot(Spec.ProfileName, Cwd, SendPrompt, Model, Effort, Plan, CallTimeout, MaxTurns,
        GPhasedLlmSlot, Res.ErrMsg);
      How := 'exec pool';
    end
    else
      Res := CallHarness(Spec.ProfileName, Cwd, SendPrompt, Model, Effort, Plan, CallTimeout, MaxTurns);
    PhasedLogResumeTools(LHave, LCmd, LExit);
    { the model that answered, never presumed: session > proxy > alias (keen-platypus#465) }
    CallSess := Res.SessionId;
    if CallSess = '' then
      if Plan.Resume <> '' then
        CallSess := Plan.Resume
      else
        CallSess := Plan.Init;
    { a resumed session already holds earlier calls; an exec fork is taken to start as a copy of its
      parent (if it does not, the read finds less and the model stays unresolved: fail closed) }
    if (CallSess = Plan.Resume) or ((Acp = nil) and (Plan.Fork <> '')) then
      Offset := PreSize
    else
      Offset := 0;
    SessU.Models := nil;
    SessU.HaveUsage := False;
    SessU.LogLine := '';
    if SessionEventsPathFor(CallSess, EvPath, EvWhy) then
      SessU := ReadSessionUsage(EvPath, Offset)
    else
      SessU.LogLine := EvWhy;
    UsageSrc := MergeCallUsage(SessU, Res);
    ProxyT1 := (LocalTimeToUniversal(Now) - UnixDateDelta) * 86400;
    ProxyRes := '';
    PModels := nil;
    PProviders := nil;
    if ProxyCfg and ProxyMarkOk and (Length(SessU.Models) = 0) then
    begin
      if ProxyReadRows(ProxyEnv('KP_PROXY_REQUESTS_DB'), ProxyEnv('KP_PROXY_CLIENT_UA'), ProxyIdBefore, PRows,
        ProxyErr) then
        ProxyRes := ProxyJoinRows(PRows, ProxyT0, ProxyT1, Res.UsageKnown, Res.PromptTok, Res.CompTok,
          PModels, PProviders)
      else
        ProxyMarkOk := False;
    end;
    if ProxyErr <> '' then
      Log.Add('    proxy ' + Shown + ': ' + ProxyErr);
    CM := ResolveCallModel(SessU.Models, ProxyCfg, ProxyMarkOk, ProxyRes, PModels, PProviders, Model,
      ProfileModelOf(Spec.ProfileName));
    GLastCallModel := CM;
    GLastCallProfile := Shown;
    GLastCallMade := True;
    GLastSentPrompt := SendPrompt;
    if GPhasedParallel > 1 then
    begin
      if GPhasedLlmSlot < 1 then
        PhasedNoteSentPrompt(0, SendPrompt)
      else
        PhasedNoteSentPrompt(GPhasedLlmSlot - 1, SendPrompt);
    end
    else
      PhasedNoteSentPrompt(0, SendPrompt);
    ModelTxt := PhasedModelText(CM.ModelSource, CM.ModelAlias, CM.ProxyJoin, CM.ModelsResponded);
    How := How + '; egress=' + Egress + '; ' + ModelTxt;
    CallRec := -1;
    if GCallsOn and not IsProbe then
    begin
      k := Length(GCalls);
      CallRec := k;
      SetLength(GCalls, k + 1);
      GCalls[k].LabelText := SanitizeOneLine(StageLabel, 1024);
      GCalls[k].Secs := Res.Secs;
      GCalls[k].SkillLoaded := True;
      GCalls[k].Profile := SanitizeOneLine(Shown, ModelValueMax);
      if IsSafeSessionId(CallSess) then
        GCalls[k].SessionId := CallSess
      else
        GCalls[k].SessionId := '';
      GCalls[k].Model := CM;
      GCalls[k].UsageSource := UsageSrc;
      GCalls[k].PromptTok := Res.PromptTok;
      GCalls[k].CompTok := Res.CompTok;
      GCalls[k].CachedTok := Res.CachedTok;
      if UsageSrc = 'session_events' then
        GCalls[k].TotalTok := SessU.TotalTok
      else
        GCalls[k].TotalTok := Res.PromptTok + Res.CompTok;
      GCalls[k].Ok := False;
      GCalls[k].Failure := '';
      GCalls[k].FileCount := GCallFileCount;
    end;
    if SessU.LogLine <> '' then
      Log.Add('    sessão ' + Shown + ': ' + SessU.LogLine);
    StopOk := False;
    StopRun := False;
    LadderApply(Ctx, Cur, Spec, Res, TLadderAnswerKind(Ord(Answer)), FormatErrors, How, StopOk, StopRun);
    if StopOk then
    begin
      Log.Add('  - ' + StageLabel + ' tier ' + IntToStr(i + 1) + ' ' + Shown + ': ok em ' +
        IntToStr(Res.Secs) + 's [' + How + '] ' + TokenNote(Res) + ' skill_loaded=sim');
      LadderLine('ok', '', Int64(GetTickCount64 - CallT0));
      if CallRec >= 0 then
        GCalls[CallRec].Ok := True;
      if (i > 0) and not IsProbe then
        AddUniqueName(GReserveUsed, Shown);
      UsedProfile := Cur.UsedProfile;
      if Res.SessionId <> '' then
        OwnSess := Res.SessionId
      else if Plan.Resume <> '' then
        OwnSess := Plan.Resume
      else
        OwnSess := Plan.Init;
      if Res.Denied <> '' then
        Log.Add('    permissão recusada (somente leitura): ' + Res.Denied);
      Exit(True);
    end
    else if Cur.LastFormat then
    begin
      Res.Ok := False;
      Res.ErrMsg := 'format_error';
      Res.Failure := 'format_error';
      if CallRec >= 0 then
        GCalls[CallRec].Failure := 'format_error';
      LadderLine('invalid', 'format_error', Int64(GetTickCount64 - CallT0));
    end
    else if not Res.Ok then
    begin
      Reason := Res.ErrMsg;
      Log.Add('  - ' + StageLabel + ' tier ' + IntToStr(i + 1) + ' ' + Shown + ': falhou rc=' +
        IntToStr(Res.Code) + ' em ' + IntToStr(Res.Secs) + 's [' + How + '] ' + Copy(Reason, 1, 140));
      if Reason <> 'format_error' then
      begin
        Cls := CallFailureClass(Reason, Res.Code, Clipped and (PhasedRemainingMs < 1000));
        Res.Failure := Cls;
        LadderLine('failed', Cls, Int64(GetTickCount64 - CallT0));
        if CallRec >= 0 then
          GCalls[CallRec].Failure := Cls;
      end;
    end;
    if StopRun then
      Break;
  end;
  LadderFinalizeUnanswered(Cur, Attempted, Cur.ConsentSkips);
  Res.ConsentDenied := Cur.ConsentDenied;
  Res.Reason := Cur.UnansweredReason;
  if Cur.FinalErrMsg <> '' then
    Res.ErrMsg := Cur.FinalErrMsg
  else if (Attempted = 0) and (Res.ErrMsg = '') then
    Res.ErrMsg := Cur.UnansweredReason;
end;

function RunVerdictLadder(const Names: TStrArr; const Profiles: TProfileList;
  const Cwd, Prompt, SessPrefix: string; TimeoutS, MaxTurns: Integer; Log: TStringList;
  out Res: TCallResult; out UsedProfile: string; var FormatErrors: Integer): Boolean;
var
  Seq: Integer;
  Own: string;
begin
  Seq := 0;
  ResetNoToolsTiers;
  Result := RunLadder('verdict', Names, Profiles, nil, False, Cwd, Prompt, '', '', '', 'new', '', '',
    SessPrefix, TimeoutS, MaxTurns, Seq, Log, Res, UsedProfile, Own, laVerdict, FormatErrors);
end;

function RunPhasedLadder(const StageLabel: string; const Names: TStrArr; const Profiles: TProfileList;
  const Cwd, Prompt: string; TimeoutS: Integer; Log: TStringList; out Res: TCallResult;
  out UsedProfile: string): Boolean;
var
  Seq, FormatErrors: Integer;
  Own: string;
begin
  Seq := 0;
  FormatErrors := 0;
  Result := RunLadder(StageLabel, Names, Profiles, nil, False, Cwd, Prompt, '', '', '', 'new', '', '',
    'kp-phased-test', TimeoutS, 0, Seq, Log, Res, UsedProfile, Own, laAny, FormatErrors);
end;

end.
