unit kpphasedladderasync;

{$mode objfpc}{$H+}

{ 5.45 (#533): cooperative ladder driver — one in-flight harness exec per slot via HarnessExec*. }

interface

uses
  Classes, SysUtils, kpharnessacp, kpphasedclaims, kpphasedprofiles, kpphasedcall, kpphasedmatrix,
  kpphasedusage, kpphasedladderstep, kpphasedllmpool;

type
  TLadderAsync = record
    Active, Done, Succeeded, WaitingExec: Boolean;
    UsePoolExec: Boolean;
    SlotIx, JobLogIx: Integer;
    Cur: TLadderCursor;
    Ctx: TLadderContext;
    Res: TCallResult;
    UsedProfile, OwnSess: string;
    FormatErrors: Integer;
    Harness: THarnessExecHandle;
    Attempted, i, CallRec, CallTimeout, CapS: Integer;
    Shown, How, Reason, SendPrompt, Egress, Cls: string;
    Clipped, CapBound, IsRetry, ParallelForcedNew: Boolean;
    Plan: TSessionPlan;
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
    StopOk, StopRun: Boolean;
    PendingSpec: TLadderCallSpec;
    HavePendingSpec: Boolean;
    { inputs }
    StageLabel, Cwd, Model, Effort, ExecProfile, Mode, LastOwn, ParentFile, SessPrefix: string;
    TimeoutS: Integer;
    Names: TStrArr;
    Profiles: TProfileList;
    Acp: TAcpHelper;
    AllowExternal: Boolean;
    MaxTurns: Integer;
    Answer: TLadderAnswerKind;
    Log: TStringList;
  end;

procedure LadderAsyncInit(out A: TLadderAsync);
procedure LadderAsyncStart(var A: TLadderAsync; JobLogIx, SlotIx: Integer;
  const StageLabel: string; const Names: TStrArr; const Profiles: TProfileList; Acp: TAcpHelper;
  AllowExternal: Boolean; const Cwd, Prompt, Model, Effort, ExecProfile, Mode, LastOwn, ParentFile,
  SessPrefix: string; TimeoutS, MaxTurns: Integer; Log: TStringList; Answer: TLadderAnswerKind;
  var SessSeq: Integer; IsProbe: Boolean = False);
{ Returns True when the ladder run finished (success or failure). False while harness is in flight. }
function LadderAsyncTick(var A: TLadderAsync; var SessSeq: Integer): Boolean;
procedure LadderAsyncCancel(var A: TLadderAsync);

implementation

uses
  DateUtils, kpreviewtier0, kpsecuretemp, kpphasedlog, kpphasedrunstate, kpphasedladder, kpphasedreportcomment,
  kpphasedrefusal;

function ProfileModelOf(const N: string; const Profiles: TProfileList): string;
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

{ contract 13 (revisão de 03/dez): the probe mark, the job and the channel of the line come from this ladder }
procedure LadderLineFor(const Ctx: TLadderContext; Tier: Integer; const Shown: string;
  ExecTransport: Boolean; const Outcome, Why: string; Ms: Int64; LHave: Boolean; const LCmd: TStringArray;
  LExit: Integer);
var
  O: string;
  LogJob, LogSlot: Integer;
begin
  O := Outcome;
  if (O = 'failed') and (Why = 'format_error') then
    O := 'invalid';
  LadderLogJobSlot(Ctx, LogJob, LogSlot);
  PhasedLogLadder(Ctx.StageLabel, Ctx.IsProbe, Tier, Shown, ExecTransport, O, Why, Ms, LHave, LCmd, LExit, LogJob,
    LogSlot);
end;

procedure LadderAsyncInit(out A: TLadderAsync);
begin
  FillChar(A, SizeOf(A), 0);
  HarnessExecHandleInit(A.Harness);
end;

procedure LadderAsyncCancel(var A: TLadderAsync);
begin
  if A.WaitingExec and A.Harness.Started then
    HarnessExecCancel(A.Harness);
  A.Active := False;
  A.WaitingExec := False;
end;

procedure LadderApplyCallResult(var A: TLadderAsync; const Spec: TLadderCallSpec);
var
  k: Integer;
begin
  PhasedLogResumeTools(A.LHave, A.LCmd, A.LExit);
  A.CallSess := A.Res.SessionId;
  if A.CallSess = '' then
    if A.Plan.Resume <> '' then
      A.CallSess := A.Plan.Resume
    else
      A.CallSess := A.Plan.Init;
  if (A.CallSess = A.Plan.Resume) or ((A.Acp = nil) and (A.Plan.Fork <> '')) then
    A.Offset := A.PreSize
  else
    A.Offset := 0;
  A.SessU.Models := nil;
  A.SessU.HaveUsage := False;
  A.SessU.LogLine := '';
  if SessionEventsPathFor(A.CallSess, A.EvPath, A.EvWhy) then
    A.SessU := ReadSessionUsage(A.EvPath, A.Offset)
  else
    A.SessU.LogLine := A.EvWhy;
  A.UsageSrc := MergeCallUsage(A.SessU, A.Res);
  A.ProxyT1 := (LocalTimeToUniversal(Now) - UnixDateDelta) * 86400;
  A.ProxyRes := '';
  A.PModels := nil;
  A.PProviders := nil;
  if A.ProxyCfg and A.ProxyMarkOk and (Length(A.SessU.Models) = 0) then
  begin
    if ProxyReadRows(ProxyEnv('KP_PROXY_REQUESTS_DB'), ProxyEnv('KP_PROXY_CLIENT_UA'), A.ProxyIdBefore, A.PRows,
      A.ProxyErr) then
      A.ProxyRes := ProxyJoinRows(A.PRows, A.ProxyT0, A.ProxyT1, A.Res.UsageKnown, A.Res.PromptTok, A.Res.CompTok,
        A.PModels, A.PProviders)
    else
      A.ProxyMarkOk := False;
  end;
  if A.ProxyErr <> '' then
    A.Log.Add('    proxy ' + A.Shown + ': ' + A.ProxyErr);
  A.CM := ResolveCallModel(A.SessU.Models, A.ProxyCfg, A.ProxyMarkOk, A.ProxyRes, A.PModels, A.PProviders,
    A.Model, ProfileModelOf(Spec.ProfileName, A.Profiles));
  { contract 13: the probe ladder writes no GLast* and no sent prompt; they are read later, when a question is
    applied, and the probe has no application }
  if not A.Ctx.IsProbe then
  begin
    GLastCallModel := A.CM;
    GLastCallProfile := A.Shown;
    GLastCallMade := True;
    GLastSentPrompt := A.SendPrompt;
    if GPhasedParallel > 1 then
    begin
      if A.SlotIx < 1 then
        PhasedNoteSentPrompt(0, A.SendPrompt)
      else
        PhasedNoteSentPrompt(A.SlotIx - 1, A.SendPrompt);
    end
    else
      PhasedNoteSentPrompt(0, A.SendPrompt);
  end;
  A.ModelTxt := PhasedModelText(A.CM.ModelSource, A.CM.ModelAlias, A.CM.ProxyJoin, A.CM.ModelsResponded);
  A.How := A.How + '; egress=' + A.Egress + '; ' + A.ModelTxt;
  A.CallRec := -1;
  if GCallsOn and not A.Ctx.IsProbe then
  begin
    k := Length(GCalls);
    A.CallRec := k;
    SetLength(GCalls, k + 1);
    GCalls[k].LabelText := SanitizeOneLine(A.StageLabel, 1024);
    GCalls[k].Secs := A.Res.Secs;
    GCalls[k].SkillLoaded := True;
    GCalls[k].Profile := SanitizeOneLine(A.Shown, ModelValueMax);
    if IsSafeSessionId(A.CallSess) then
      GCalls[k].SessionId := A.CallSess
    else
      GCalls[k].SessionId := '';
    GCalls[k].Model := A.CM;
    GCalls[k].UsageSource := A.UsageSrc;
    GCalls[k].PromptTok := A.Res.PromptTok;
    GCalls[k].CompTok := A.Res.CompTok;
    GCalls[k].CachedTok := A.Res.CachedTok;
    if A.UsageSrc = 'session_events' then
      GCalls[k].TotalTok := A.SessU.TotalTok
    else
      GCalls[k].TotalTok := A.Res.PromptTok + A.Res.CompTok;
    GCalls[k].Ok := False;
    GCalls[k].Failure := '';
    GCalls[k].FileCount := GCallFileCount;
  end;
  if A.SessU.LogLine <> '' then
    A.Log.Add('    sessão ' + A.Shown + ': ' + A.SessU.LogLine);
  A.StopOk := False;
  A.StopRun := False;
  LadderApply(A.Ctx, A.Cur, Spec, A.Res, A.Answer, A.FormatErrors, A.How, A.StopOk, A.StopRun);
  if A.StopOk then
  begin
    A.Log.Add('  - ' + A.StageLabel + ' tier ' + IntToStr(A.i + 1) + ' ' + A.Shown + ': ok em ' +
      IntToStr(A.Res.Secs) + 's [' + A.How + '] ' + TokenNote(A.Res) + ' skill_loaded=sim');
    LadderLineFor(A.Ctx, A.i + 1, A.Shown, A.Acp = nil, 'ok', '',
      Int64(GetTickCount64 - A.CallT0), A.LHave, A.LCmd, A.LExit);
    if A.CallRec >= 0 then
      GCalls[A.CallRec].Ok := True;
    if (A.i > 0) and not A.Ctx.IsProbe then
      AddUniqueName(GReserveUsed, A.Shown);
    A.UsedProfile := A.Cur.UsedProfile;
    if A.Res.SessionId <> '' then
      A.OwnSess := A.Res.SessionId
    else if A.Plan.Resume <> '' then
      A.OwnSess := A.Plan.Resume
    else
      A.OwnSess := A.Plan.Init;
    if A.Res.Denied <> '' then
      A.Log.Add('    permissão recusada (somente leitura): ' + A.Res.Denied);
    A.Succeeded := True;
    A.Done := True;
    A.Active := False;
  end
  else if A.Cur.LastFormat then
  begin
    A.Res.Ok := False;
    A.Res.ErrMsg := 'format_error';
    A.Res.Failure := 'format_error';
    if A.CallRec >= 0 then
      GCalls[A.CallRec].Failure := 'format_error';
    LadderLineFor(A.Ctx, A.i + 1, A.Shown, A.Acp = nil, 'invalid', 'format_error',
      Int64(GetTickCount64 - A.CallT0), A.LHave, A.LCmd, A.LExit);
  end
  else if not A.Res.Ok then
  begin
    A.Reason := A.Res.ErrMsg;
    A.Log.Add('  - ' + A.StageLabel + ' tier ' + IntToStr(A.i + 1) + ' ' + A.Shown + ': falhou rc=' +
      IntToStr(A.Res.Code) + ' em ' + IntToStr(A.Res.Secs) + 's [' + A.How + '] ' + Copy(A.Reason, 1, 140));
    if A.Reason <> 'format_error' then
    begin
      A.Cls := CallFailureClass(A.Reason, A.Res.Code, A.Clipped and (PhasedRemainingMs < 1000));
      A.Res.Failure := A.Cls;
      LadderLineFor(A.Ctx, A.i + 1, A.Shown, A.Acp = nil, 'failed', A.Cls,
        Int64(GetTickCount64 - A.CallT0), A.LHave, A.LCmd, A.LExit);
      if A.CallRec >= 0 then
        GCalls[A.CallRec].Failure := A.Cls;
    end;
  end;
  if A.StopRun and not A.Done then
  begin
    A.Done := True;
    A.Active := False;
  end;
end;

procedure LadderAsyncStart(var A: TLadderAsync; JobLogIx, SlotIx: Integer; const StageLabel: string;
  const Names: TStrArr; const Profiles: TProfileList; Acp: TAcpHelper; AllowExternal: Boolean; const Cwd,
  Prompt, Model, Effort, ExecProfile, Mode, LastOwn, ParentFile, SessPrefix: string; TimeoutS, MaxTurns: Integer;
  Log: TStringList; Answer: TLadderAnswerKind; var SessSeq: Integer; IsProbe: Boolean);
begin
  LadderAsyncCancel(A);
  LadderAsyncInit(A);
  NotePhasedModelCall;
  A.JobLogIx := JobLogIx;
  A.SlotIx := SlotIx;
  A.StageLabel := StageLabel;
  A.Names := Names;
  A.Profiles := Profiles;
  A.Acp := Acp;
  A.AllowExternal := AllowExternal;
  A.Cwd := Cwd;
  A.Model := Model;
  A.Effort := Effort;
  A.ExecProfile := ExecProfile;
  A.Mode := Mode;
  A.LastOwn := LastOwn;
  A.ParentFile := ParentFile;
  A.SessPrefix := SessPrefix;
  A.TimeoutS := TimeoutS;
  A.MaxTurns := MaxTurns;
  A.Log := Log;
  A.Answer := Answer;
  { this ladder's own count; the caller adds it to the run counter when the ladder finishes }
  A.FormatErrors := 0;
  A.UsePoolExec := (GPhasedParallel > 1) and (Acp = nil);
  A.Succeeded := False;
  LadderInit(A.Cur);
  A.Ctx.StageLabel := StageLabel;
  A.Ctx.Names := Names;
  A.Ctx.Profiles := Profiles;
  A.Ctx.AllowExternal := AllowExternal;
  A.Ctx.Prompt := Prompt;
  A.Ctx.TimeoutS := TimeoutS;
  A.HavePendingSpec := False;
  A.Ctx.Acp := Acp;
  A.Ctx.Log := Log;
  A.Ctx.IsProbe := IsProbe;
  A.Ctx.JobIx := JobLogIx;
  A.Ctx.SlotIx := SlotIx;
  A.Attempted := 0;
  A.LHave := False;
  A.LCmd := nil;
  A.LExit := -1;
  A.Res.Ok := False;
  A.Res.Text := '';
  A.Res.Code := 1;
  A.UsedProfile := '';
  A.OwnSess := '';
  A.Active := True;
  if not IsProbe then
  begin
    if JobLogIx > 0 then
      GPhasedLlmJob := JobLogIx;
    if SlotIx > 0 then
      GPhasedLlmSlot := SlotIx;
  end;
  LadderAsyncTick(A, SessSeq);
end;

function LadderAsyncTick(var A: TLadderAsync; var SessSeq: Integer): Boolean;
var
  Spec: TLadderCallSpec;
  Step: TLadderStepKind;
  Job: TLlmHarnessJob;
  Err: string;
  SaveJob, SaveSlot: Integer;
  Started: Boolean;
begin
  Result := A.Done;
  if not A.Active or A.Done then
    Exit(True);
  if A.WaitingExec then
  begin
    if not HarnessExecPoll(A.Harness) then
      Exit(False);
    A.WaitingExec := False;
    if not HarnessExecFinish(A.Harness, A.Res) then
      A.Res.ErrMsg := 'harness finish';
    if A.HavePendingSpec then
    begin
      LadderApplyCallResult(A, A.PendingSpec);
      A.HavePendingSpec := False;
    end;
    if A.Done then
      Exit(True);
    if A.StopRun then
    begin
      A.Done := True;
      A.Active := False;
      Exit(True);
    end;
  end;
  while True do
  begin
    Step := LadderNext(A.Ctx, A.Cur, Spec);
    if Step = lsDone then
      Break;
    if Step = lsExhausted then
      Break;
    if Step <> lsCall then
      Continue;
    A.i := Spec.TierIx;
    A.Shown := Spec.Shown;
    A.SendPrompt := Spec.SendPrompt;
    A.Egress := Spec.Egress;
    A.CallTimeout := Spec.CallTimeout;
    A.CapS := Spec.CapS;
    A.Clipped := Spec.Clipped;
    A.CapBound := Spec.CapBound;
    A.IsRetry := Spec.IsRetry;
    Inc(A.Attempted);
    if A.IsRetry then
      Inc(GRetriedCalls);
    Inc(SessSeq);
    A.Plan := PlanSessionForCall(A.Mode, A.LastOwn, A.ParentFile, A.SessPrefix + '-' + IntToStr(SessSeq),
      A.ParallelForcedNew);
    A.Plan.Tag := 'kp-phased';
    A.Plan.Title := SanitizeOneLine(A.StageLabel, 80);
    A.Plan.ExecProfile := A.ExecProfile;
    if A.ParallelForcedNew then
      A.Log.Add('  - ' + A.StageLabel + ' tier ' + IntToStr(A.i + 1) + ' ' + A.Shown + ': sessão nova (paralelo)');
    if A.Plan.Resume <> '' then
      A.How := 'resume ' + A.Plan.Resume
    else if A.Plan.Fork <> '' then
      A.How := 'fork ' + A.Plan.Fork + ' -> ' + A.Plan.Init
    else
      A.How := 'nova ' + A.Plan.Init;
    A.PreSess := A.Plan.Resume;
    if A.PreSess = '' then
      A.PreSess := A.Plan.Fork;
    A.PreSize := 0;
    if (A.PreSess <> '') and SessionEventsPathFor(A.PreSess, A.EvPath, A.EvWhy) then
      A.PreSize := SessionEventsSize(A.EvPath);
    A.ProxyCfg := ProxyConfiguredFor(Spec.ProfileName, A.Profiles);
    A.ProxyMarkOk := False;
    A.ProxyIdBefore := 0;
    A.ProxyErr := '';
    if A.ProxyCfg then
      A.ProxyMarkOk := ProxyReadMark(ProxyEnv('KP_PROXY_REQUESTS_DB'), A.ProxyIdBefore, A.ProxyErr);
    A.ProxyT0 := (LocalTimeToUniversal(Now) - UnixDateDelta) * 86400;
    A.CallT0 := GetTickCount64;
    PhasedLogSuspendTools;
  if A.Acp <> nil then
  begin
      A.Res := CallAcp(A.Acp, Spec.ProfileName, A.Cwd, A.SendPrompt, A.Model, A.Effort, A.Plan, A.CallTimeout);
      A.How := 'acp';
      if A.Res.SessionId <> '' then
        A.How := A.How + ' ' + A.Res.SessionId;
      if A.Res.Note <> '' then
        A.How := A.How + '; ' + A.Res.Note;
      LadderApplyCallResult(A, Spec);
      if A.Done then
        Exit(True);
      if A.StopRun then
        Break;
      Continue;
    end;
    if A.UsePoolExec and (A.SlotIx > 0) then
    begin
      { the "last started" globals are the questions'; the probe start puts them back (contract 13) }
      SaveJob := GPhasedLlmJob;
      SaveSlot := GPhasedLlmSlot;
      GPhasedLlmJob := A.JobLogIx;
      GPhasedLlmSlot := A.SlotIx;
      Job.Profile := Spec.ProfileName;
      Job.Prompt := A.SendPrompt;
      Job.Cwd := A.Cwd;
      Job.Model := A.Model;
      Job.Effort := A.Effort;
      Job.Sess := A.Plan;
      if A.CallTimeout < 1 then
        A.CallTimeout := 1;
      Job.TimeoutMs := A.CallTimeout * 1000;
      Job.MaxTurns := A.MaxTurns;
      Started := HarnessExecStart(A.Harness, Job, A.JobLogIx - 1, A.SlotIx, Err);
      if A.Ctx.IsProbe then
      begin
        GPhasedLlmJob := SaveJob;
        GPhasedLlmSlot := SaveSlot;
      end;
      if not Started then
      begin
        A.Res.ErrMsg := Err;
        A.Res.Ok := False;
        LadderApplyCallResult(A, Spec);
        if not A.Done then
        begin
          A.Done := True;
          A.Active := False;
        end;
        Exit(True);
      end;
      A.How := 'exec pool';
      A.PendingSpec := Spec;
      A.HavePendingSpec := True;
      A.WaitingExec := True;
      Exit(False);
    end
    else
    begin
      A.Res := CallHarness(Spec.ProfileName, A.Cwd, A.SendPrompt, A.Model, A.Effort, A.Plan, A.CallTimeout,
        A.MaxTurns);
      A.How := 'exec';
      LadderApplyCallResult(A, Spec);
      if A.Done then
        Exit(True);
      if A.StopRun then
        Break;
    end;
  end;
  LadderFinalizeUnanswered(A.Cur, A.Attempted, A.Cur.ConsentSkips);
  A.Res.ConsentDenied := A.Cur.ConsentDenied;
  A.Res.Reason := A.Cur.UnansweredReason;
  if A.Cur.FinalErrMsg <> '' then
    A.Res.ErrMsg := A.Cur.FinalErrMsg
  else if (A.Attempted = 0) and (A.Res.ErrMsg = '') then
    A.Res.ErrMsg := A.Cur.UnansweredReason;
  A.Done := True;
  A.Active := False;
  Result := True;
end;

end.