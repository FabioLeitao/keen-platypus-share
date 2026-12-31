unit kpphasedladderstep;

{$mode objfpc}{$H+}

{ 5.45 (keen-platypus#533): the profile ladder as an explicit step machine (LadderNext / LadderApply).
  RunLadder keeps its public API; the loop is Next → call → Apply. }

interface

uses
  Classes, SysUtils, kpharnessacp, kpphasedclaims, kpphasedprofiles, kpphasedcall;

type
  TLadderStepKind = (lsCall, lsDone, lsExhausted);

  TLadderCursor = record
    TierIx: Integer;
    Attempted, ConsentSkips, BreakerSkips: Integer;
    LastFormat, BudgetStop, LastCapCut: Boolean;
    CapBound, AlreadyRetried, RetryNow, IsRetry: Boolean;
    UsedProfile, OwnSess: string;
    UnansweredReason: string;
    ConsentDenied: Boolean;
    FinalErrMsg: string;
  end;

  TLadderContext = record
    StageLabel: string;
    Names: TStrArr;
    Profiles: TProfileList;
    AllowExternal: Boolean;
    Prompt: string;
    TimeoutS: Integer;
    Acp: TAcpHelper;
    Log: TStringList;
    { contract 13 (revisão de 03/dez): the tier-1 probe is marked on its own ladder, never by a process global }
    IsProbe: Boolean;
    { the job and the channel of this ladder in the pool (0 = none, P = 1 or the probe) }
    JobIx, SlotIx: Integer;
  end;

  TLadderCallSpec = record
    TierIx: Integer;
    ProfileName: string;
    Shown: string;
    SendPrompt: string;
    CallTimeout: Integer;
    CapS: Integer;
    Clipped, CapBound: Boolean;
    Ext, IsRetry: Boolean;
    Egress: string;
  end;

  { the same contracts as kpphasedladder.TLadderAnswer, kept here so Apply does not depend on kpphasedladder }
  TLadderAnswerKind = (lakAny, lakVerdict, lakClaims);

procedure LadderInit(out Cur: TLadderCursor);
function LadderNext(const Ctx: TLadderContext; var Cur: TLadderCursor; out Spec: TLadderCallSpec): TLadderStepKind;
{ StopSuccess: the ladder answered on this profile (RunLadder should exit True). StopRun: budget exhausted. }
procedure LadderApply(const Ctx: TLadderContext; var Cur: TLadderCursor; const Spec: TLadderCallSpec;
  const Res: TCallResult; Answer: TLadderAnswerKind; var FormatErrors: Integer; const How: string;
  out StopSuccess, StopRun: Boolean);
function LadderAnswerMeetsContract(Answer: TLadderAnswerKind; const Text: string; out Why: string;
  out Dropped: Integer): Boolean;
procedure LadderFinalizeUnanswered(var Cur: TLadderCursor; Attempted, ConsentSkips: Integer);

function StepLadderUnansweredReason(BudgetStop: Boolean; Attempted, ConsentSkips, BreakerSkips: Integer;
  LastFormat, LastCapCut: Boolean): string;
{ contract 13 (revisão de 03/dez): the job and the channel of a model line of the run log come from the ladder that
  wrote it: none for the probe, the ladder's own in the pool, the last started (P = 1: none) otherwise }
procedure LadderLogJobSlot(const Ctx: TLadderContext; out Job, Slot: Integer);

implementation

uses
  kpphasedrunstate, kpphasedredaction, kpphasedlog, kpphasedspend, kpreviewtier0;

function StepLadderUnansweredReason(BudgetStop: Boolean; Attempted, ConsentSkips, BreakerSkips: Integer;
  LastFormat, LastCapCut: Boolean): string;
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

function TierShown(const Names: TStrArr; TierIx: Integer): string;
begin
  Result := Names[TierIx];
  if Result = '' then
    Result := '(ativo)';
end;

procedure LadderLogJobSlot(const Ctx: TLadderContext; out Job, Slot: Integer);
begin
  Job := 0;
  Slot := 0;
  if Ctx.IsProbe or (GPhasedParallel <= 1) then
    Exit;
  if Ctx.SlotIx > 0 then
  begin
    Job := Ctx.JobIx;
    if Job < 1 then
      Job := 1;
    Slot := Ctx.SlotIx;
  end
  else
    PhasedModelLogJobSlot(Job, Slot);
end;

procedure LadderSkipLine(const Ctx: TLadderContext; TierIx: Integer; const Shown, Outcome, Why: string; Ms: Int64);
var
  O: string;
  LogJob, LogSlot: Integer;
begin
  O := Outcome;
  if (O = 'failed') and (Why = 'format_error') then
    O := 'invalid';
  LadderLogJobSlot(Ctx, LogJob, LogSlot);
  PhasedLogLadder(Ctx.StageLabel, Ctx.IsProbe, TierIx + 1, Shown, Ctx.Acp = nil, O, Why, Ms, False, nil, -1,
    LogJob, LogSlot);
end;

function LadderAnswerMeetsContract(Answer: TLadderAnswerKind; const Text: string; out Why: string;
  out Dropped: Integer): Boolean;
var
  Claims: TClaims;
begin
  Why := '';
  Dropped := 0;
  case Answer of
    lakVerdict:
      begin
        Result := ParseVerdict(Text).Kind <> '';
        if not Result then
          Why := 'resposta sem veredito reconhecível';
      end;
    lakClaims:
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

procedure LadderInit(out Cur: TLadderCursor);
begin
  FillChar(Cur, SizeOf(Cur), 0);
  Cur.TierIx := -1;
end;

function LadderNext(const Ctx: TLadderContext; var Cur: TLadderCursor; out Spec: TLadderCallSpec): TLadderStepKind;
var
  Shown, BrCls, RErr: string;
  Ext: Boolean;
  Remaining: Int64;
  CapS, CallTimeout: Integer;
  Clipped: Boolean;
begin
  FillChar(Spec, SizeOf(Spec), 0);
  if Cur.RetryNow then
  begin
    Cur.RetryNow := False;
    Cur.IsRetry := True;
  end
  else
  begin
    Inc(Cur.TierIx);
    Cur.IsRetry := False;
  end;
  if Cur.TierIx > High(Ctx.Names) then
    Exit(lsDone);
  Shown := TierShown(Ctx.Names, Cur.TierIx);
  if GPhasedCliRun and (GFamilyTable = '') then
  begin
    Ctx.Log.Add('  - ' + Ctx.StageLabel + ' tier ' + IntToStr(Cur.TierIx + 1) + ' ' + Shown +
      ': tabela de famílias não carregada (falha fechado, nenhuma chamada)');
    LadderSkipLine(Ctx, Cur.TierIx, Shown, 'skipped', 'family_table', 0);
    Result := LadderNext(Ctx, Cur, Spec);
    Exit;
  end;
  if (GNoTools <> nil) and (GNoTools.IndexOf(Ctx.Names[Cur.TierIx]) >= 0) then
  begin
    Ctx.Log.Add('  - ' + Ctx.StageLabel + ' tier ' + IntToStr(Cur.TierIx + 1) + ' ' + Shown +
      ': pulado (does not support tools)');
    LadderSkipLine(Ctx, Cur.TierIx, Shown, 'skipped', 'no_tools', 0);
    Result := LadderNext(Ctx, Cur, Spec);
    Exit;
  end;
  if BreakerIsOpen(Shown, BrCls) then
  begin
    Inc(Cur.BreakerSkips);
    Ctx.Log.Add('  - ' + Ctx.StageLabel + ' tier ' + IntToStr(Cur.TierIx + 1) + ' ' + Shown +
      ': pulado (disjuntor aberto: ' + BrCls + ')');
    LadderSkipLine(Ctx, Cur.TierIx, Shown, 'skipped', 'breaker_open', 0);
    Result := LadderNext(Ctx, Cur, Spec);
    Exit;
  end;
  Ext := ProfileIsExternal(Ctx.Names[Cur.TierIx], Ctx.Profiles);
  if Ext and not Ctx.AllowExternal then
  begin
    Inc(Cur.ConsentSkips);
    if Length(Ctx.Profiles) = 0 then
      Ctx.Log.Add('  - ' + Ctx.StageLabel + ' tier ' + IntToStr(Cur.TierIx + 1) + ' ' + Shown +
        ': pulado (o harness não listou perfis, origem não verificável; ' +
        'egress externo não autorizado — use --allow-external-tier para prosseguir)')
    else
      Ctx.Log.Add('  - ' + Ctx.StageLabel + ' tier ' + IntToStr(Cur.TierIx + 1) + ' ' + Shown +
        ': pulado (egress externo não autorizado)');
    LadderSkipLine(Ctx, Cur.TierIx, Shown, 'skipped', 'external_not_authorized', 0);
    Result := LadderNext(Ctx, Cur, Spec);
    Exit;
  end;
  Remaining := PhasedRemainingMs;
  CapS := 0;
  if Ext then
    CapS := PhasedCallCapS(Ctx.IsProbe);
  CallTimeout := CappedCallTimeoutS(Ctx.TimeoutS, Remaining, CapS, Clipped, Cur.CapBound);
  if (Remaining >= 0) and (Remaining < 1000) then
  begin
    Cur.BudgetStop := True;
    NoteBudgetExhausted(Ctx.Log);
    Ctx.Log.Add('  - ' + Ctx.StageLabel + ' tier ' + IntToStr(Cur.TierIx + 1) + ' ' + Shown +
      ': pulado (orçamento da rodada esgotado)');
    LadderSkipLine(Ctx, Cur.TierIx, Shown, 'skipped', 'budget_exhausted', 0);
    Exit(lsExhausted);
  end;
  Spec.SendPrompt := Ctx.Prompt;
  Spec.Egress := 'local';
  if Ext then
  begin
    Spec.Egress := 'external, redigido';
    if not RedactForExternal(Ctx.Prompt, Spec.SendPrompt, RErr) then
    begin
      Ctx.Log.Add('  - ' + Ctx.StageLabel + ' tier ' + IntToStr(Cur.TierIx + 1) + ' ' + Shown +
        ': pulado (não sai sem redação de segredos, fail-closed: ' + RErr + ')');
      LadderSkipLine(Ctx, Cur.TierIx, Shown, 'skipped', 'redaction_failed', 0);
      Result := LadderNext(Ctx, Cur, Spec);
      Exit;
    end;
  end;
  Spec.TierIx := Cur.TierIx;
  Spec.ProfileName := Ctx.Names[Cur.TierIx];
  Spec.Shown := Shown;
  Spec.CallTimeout := CallTimeout;
  Spec.CapS := CapS;
  Spec.Clipped := Clipped;
  Spec.CapBound := Cur.CapBound;
  Spec.Ext := Ext;
  Spec.IsRetry := Cur.IsRetry;
  Result := lsCall;
end;

procedure LadderApply(const Ctx: TLadderContext; var Cur: TLadderCursor; const Spec: TLadderCallSpec;
  const Res: TCallResult; Answer: TLadderAnswerKind; var FormatErrors: Integer; const How: string;
  out StopSuccess, StopRun: Boolean);
var
  Why, CutTxt, Sfx: string;
  DropN: Integer;
  Cls: string;
begin
  if How <> '' then
    Sfx := ' [' + How + ']'
  else
    Sfx := ' [harness]';
  StopSuccess := False;
  StopRun := False;
  if Res.Ok and not LadderAnswerMeetsContract(Answer, Res.Text, Why, DropN) then
  begin
    Inc(FormatErrors);
    Cur.LastFormat := True;
    Cur.LastCapCut := False;
    AddTierCall(Spec.Shown, False, Res.Secs, Ctx.IsProbe, StageOfLabel(Ctx.StageLabel, Ctx.IsProbe),
      'format_error');
    BreakerEvent(Spec.Shown, 'format_error', Ctx.Log);
    Ctx.Log.Add('  - ' + Ctx.StageLabel + ' tier ' + IntToStr(Spec.TierIx + 1) + ' ' + Spec.Shown +
      ': format_error: ' + Why + Sfx);
    if DropN > 0 then
      Ctx.Log.Add('  - ' + Ctx.StageLabel + ': ' + IntToStr(DropN) +
        ' alegação(ões) descartada(s): localização inválida (esperado file:line, linha com até 9 dígitos) ou sem corpo');
    Exit;
  end;
  if Res.Ok then
  begin
    Cur.LastFormat := False;
    AddTierCall(Spec.Shown, True, Res.Secs, Ctx.IsProbe, StageOfLabel(Ctx.StageLabel, Ctx.IsProbe), 'ok');
    BreakerEvent(Spec.Shown, 'ok', Ctx.Log);
    Cur.UsedProfile := Spec.Shown;
    StopSuccess := True;
    Exit;
  end;
  if Pos('does not support tools', Res.ErrMsg) > 0 then
  begin
    if GNoTools = nil then
      GNoTools := TStringList.Create;
    if GNoTools.IndexOf(Spec.ProfileName) < 0 then
      GNoTools.Add(Spec.ProfileName);
  end;
  if Res.ErrMsg <> 'format_error' then
  begin
    Cur.LastFormat := False;
    Cls := CallFailureClass(Res.ErrMsg, Res.Code, Spec.Clipped and (PhasedRemainingMs < 1000));
    AddTierCall(Spec.Shown, False, Res.Secs, Ctx.IsProbe, StageOfLabel(Ctx.StageLabel, Ctx.IsProbe), Cls);
    BreakerEvent(Spec.Shown, Cls, Ctx.Log);
    if Cls = 'budget_exhausted' then
    begin
      Cur.BudgetStop := True;
      NoteBudgetExhausted(Ctx.Log);
      StopRun := True;
      Exit;
    end;
    Cur.LastCapCut := Spec.CapBound and (Cls = 'timeout');
    if Cur.LastCapCut then
    begin
      Inc(GCappedCalls);
      CutTxt := '  - ' + Ctx.StageLabel + ' tier ' + IntToStr(Spec.TierIx + 1) + ' ' + Spec.Shown +
        ': cortada pelo teto por chamada (' + IntToStr(Spec.CallTimeout) + 's)';
      if CapCutRetryAllowed(Ctx.IsProbe, Cur.AlreadyRetried, Spec.CapS, PhasedRemainingMs) then
      begin
        Cur.AlreadyRetried := True;
        Cur.RetryNow := True;
        CutTxt := CutTxt + '; nova tentativa no mesmo perfil (2 de 2)';
      end;
      Ctx.Log.Add(CutTxt);
    end;
  end;
end;

procedure LadderFinalizeUnanswered(var Cur: TLadderCursor; Attempted, ConsentSkips: Integer);
begin
  if (Attempted = 0) and (ConsentSkips > 0) and not Cur.BudgetStop then
  begin
    Cur.ConsentDenied := True;
    Cur.FinalErrMsg := 'external_not_authorized';
  end;
  Cur.UnansweredReason := StepLadderUnansweredReason(Cur.BudgetStop, Attempted, ConsentSkips, Cur.BreakerSkips,
    Cur.LastFormat, Cur.LastCapCut);
  if (Attempted = 0) and (Cur.FinalErrMsg = '') then
    Cur.FinalErrMsg := Cur.UnansweredReason;
end;

end.