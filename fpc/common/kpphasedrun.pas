unit kpphasedrun;

{$mode objfpc}{$H+}

{ The matrix run (stages 2 and 3) over a set of files, shared by the PR, base and issue modes.
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, kpreviewgrounding, fpjson, kpharnessacp, kpreviewtier0, kpphasedclaims, kpphasedargs,
  kpphasedprofiles, kpphaseddiff, kpphasedmatrix, kpphasedreport;

const
  PhasedProbePrompt = 'Responda só com a palavra OK.';

type
  { What the item subjects (issue triage, port validation) share while they ask questions:
    the resolved ladder and transport, the receipt log and the counters of the run. }
  TAskCtx = record
    Names: TStrArr;
    Profiles: TProfileList;
    Acp: TAcpHelper;
    AllowExternal: Boolean;
    RootDir: string;
    GlobalModel: string;
    SessPrefix: string;
    TimeoutS: Integer;
    MaxTurns: Integer;
    SessSeq: Integer;
    Log: TStringList;
    LogShown: Integer;
    DeniedAll: TStringList;
    OkCalls: Integer;
    FailCalls: Integer;
    ConsentDenied: Integer;
    UsageCalls: Integer;
    SumPrompt: Integer;
    SumCached: Integer;
    SumComp: Integer;
  end;

procedure MatrixPerClaimPromptKeys(const Run: TPhasedMatrixRun; const Claim: TClaim;
  const EvidenceNote, PriorText: string; out Names, Values: TStrArr);
function FormatIsolatedFiles(const Files: TIsolatedFiles): string;
function NowPassID: string;
function CtxStatus(const C: TAskCtx): string;
function CtxReceipt(const C: TAskCtx; const Transport, MatrixPath: string): string;
function CtxCallsBlock(const C: TAskCtx): string;
procedure AskRows(var C: TAskCtx; const Stages: TStageList; const Scope, ItemLabel, Target: string;
  const KeyNames, KeyValues: array of string; const GatePaths: TStrArr; const GateText: string;
  out Ids, Texts: TStrArr);
function ResolveTransport(out Transport, Err: string): Boolean;
function SetupLadder(var Opt: TPhasedOptions; out Profiles: TProfileList; out Names: TStrArr;
  out Err: string): Boolean;
function StartTransport(const Transport, RepoDir, Argv0: string; out Acp: TAcpHelper;
  out Info, Err: string): Boolean;
function ParsePrepChangedFiles(A: TJSONArray): TChangedFiles;
function ParseIsolatedFiles(Data: TJSONData): TIsolatedFiles;
function WriteBaseModeReceipt(const Opt: TPhasedOptions; const RepoDir, Argv0, RootDir,
  RepoIdentity, BaseSHA, HeadSHA, StartedAt, PrepBin, CodeReviewBin, CodeReviewCov, CljTier0Cov,
  PhasedLLMCov: string; const PrepJSONPath: string; out Detail: string): Boolean;
procedure ExecutePhasedMatrixStages(const MxRun: TPhasedMatrixRun; const Opt: TPhasedOptions;
  const RootDir, SessPrefix: string; const Profiles: TProfileList; const Names: TStrArr;
  const Stages: TStageList; const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  var Acp: TAcpHelper; TimeoutS, MaxTurns, MaxFiles, MaxClaims, MaxFileBytes: Integer;
  var TextErr: string; var Flushed, SessSeq: Integer; out ReportMD, Status: string;
  out RunFailed: Boolean);
procedure NoteTier0Of(const TierRes: TReviewTier0Result; Ms: Int64; var MxRun: TPhasedMatrixRun);

implementation

uses
  jsonparser, DateUtils, kpcommon, kpharnessinvoke, kpsecuretemp, kpphasedreportcomment, kpsqlitero,
  kpphasedlog, kpphasedrefusal, kptier0state, kpphasedcheck, kpphasedrunstate, kpphasedusage, kpphasedcall,
  kpphasedladder, kpphasedoutcome, kpphasedhistory, kpphasedstage1;

function NowPassID: string;
begin
  Result := FormatDateTime('yyyymmdd"T"hhnnss"Z"', LocalTimeToUniversal(Now));
end;

const
  PhasedVerdictNoAnswer = 'sem veredito';

type
  TPhasedMatrixOutcome = record
    ReportMD: string;
    Status: string;
    RunFailed: Boolean;
    HarnessRan: Boolean;
  end;

procedure MatrixPerFilePromptKeys(const Run: TPhasedMatrixRun; const FileName, Scanner, DiffText,
  PriorText: string; MaxClaims: Integer; out Names, Values: TStrArr);
begin
  if Run.Mode = pmmBase then
  begin
    Names := ['base_ref', 'repo', 'title', 'base_sha', 'head_sha', 'file', 'scanner', 'diff',
      'max_claims', 'prior_claims'];
    Values := [Run.SubjectRef, Run.Repo, Run.Title, Run.BaseSHA, Run.HeadSHA, FileName, Scanner,
      DiffText, IntToStr(MaxClaims), PriorText];
  end
  else
  begin
    Names := ['pr', 'repo', 'title', 'file', 'scanner', 'diff', 'max_claims', 'prior_claims'];
    Values := [Run.SubjectRef, Run.Repo, Run.Title, FileName, Scanner, DiffText, IntToStr(MaxClaims),
      PriorText];
  end;
end;

procedure MatrixPerClaimPromptKeys(const Run: TPhasedMatrixRun; const Claim: TClaim;
  const EvidenceNote, PriorText: string; out Names, Values: TStrArr);
begin
  if Run.Mode = pmmBase then
  begin
    Names := ['base_ref', 'repo', 'title', 'base_sha', 'head_sha', 'file', 'claim_loc',
      'claim_severity', 'claim_text', 'evidence_note', 'prior_verdicts'];
    Values := [Run.SubjectRef, Run.Repo, Run.Title, Run.BaseSHA, Run.HeadSHA,
      ClaimFileOf(Claim.Loc), Claim.Loc, Claim.Severity, Claim.Text, EvidenceNote, PriorText];
  end
  else
  begin
    Names := ['pr', 'repo', 'title', 'file', 'claim_loc', 'claim_severity', 'claim_text',
      'evidence_note', 'prior_verdicts'];
    Values := [Run.SubjectRef, Run.Repo, Run.Title, ClaimFileOf(Claim.Loc), Claim.Loc,
      Claim.Severity, Claim.Text, EvidenceNote, PriorText];
  end;
end;

procedure CtxFlushLog(var C: TAskCtx);
begin
  if C.Log = nil then
    Exit;
  while C.LogShown < C.Log.Count do
  begin
    Write(StdErr, C.Log[C.LogShown] + LineEnding);
    Flush(StdErr);
    Inc(C.LogShown);
  end;
end;

procedure CtxAddTokens(var C: TAskCtx; const R: TCallResult);
begin
  if R.UsageKnown then
  begin
    Inc(C.UsageCalls);
    Inc(C.SumPrompt, R.PromptTok);
    Inc(C.SumCached, R.CachedTok);
    Inc(C.SumComp, R.CompTok);
  end;
  if (R.Denied <> '') and (C.DeniedAll <> nil) then
    C.DeniedAll.Add(R.Denied);
end;

function CtxStatus(const C: TAskCtx): string;
begin
  if (C.OkCalls = 0) and (C.FailCalls > 0) and (C.ConsentDenied = C.FailCalls) then
    Result := 'external_not_authorized'
  else if (C.OkCalls = 0) and (C.FailCalls > 0) then
    Result := 'failed'
  else if C.FailCalls > 0 then
    Result := 'partial'
  else if C.OkCalls = 0 then
    Result := 'nothing_asked'
  else
    Result := 'ok';
end;

function CtxTokenLine(const C: TAskCtx): string;
begin
  if C.UsageCalls = 0 then
    Result := 'n/d (o transporte não informou uso)'
  else
    Result := 'prompt=' + IntToStr(C.SumPrompt) + ' cache=' + IntToStr(C.SumCached) + ' saída=' +
      IntToStr(C.SumComp) + ' (' + IntToStr(C.UsageCalls) + ' chamadas com uso)';
end;

{ The receipt block every subject ends its report with. }
function CtxReceipt(const C: TAskCtx; const Transport, MatrixPath: string): string;
begin
  Result := '- **transport:** ' + Transport + LineEnding + '- **matrix:** ' + MatrixPath + LineEnding;
end;

function CtxCallsBlock(const C: TAskCtx): string;
begin
  Result := '- **harness_calls_ok:** ' + IntToStr(C.OkCalls) + ' | **failed:** ' + IntToStr(C.FailCalls) +
    LineEnding + '- **tokens (soma das chamadas):** ' + CtxTokenLine(C) + LineEnding +
    '- **harness_calls:**' + LineEnding + C.Log.Text;
  if C.DeniedAll.Count > 0 then
    Result := Result + '- **permission_denied (read-only policy, no human present):**' + LineEnding +
      '  - ' + StringReplace(Trim(C.DeniedAll.Text), LineEnding, LineEnding + '  - ', [rfReplaceAll]) +
      LineEnding;
end;

{ Every row of Scope, in matrix order, on ONE item (the issue, or one finding). A row that does
  not apply is logged and skipped. Later rows see the earlier answers ({prior_answers}) and may
  continue the same session. The answers come back in Ids/Texts. }
procedure AskRows(var C: TAskCtx; const Stages: TStageList; const Scope, ItemLabel, Target: string;
  const KeyNames, KeyValues: array of string; const GatePaths: TStrArr; const GateText: string;
  out Ids, Texts: TStrArr);
var
  si, i, n: Integer;
  StageNames: TStrArr;
  StageModel, Used, Own, PriorText, ItemSess, Prompt, SkillErr: string;
  StTimeout, StTurns, FmtUnused: Integer;
  Res: TCallResult;
  Gate: TClaim;
  Ok: Boolean;
  Names2, Values2: TStrArr;
begin
  SetLength(Ids, 0);
  SetLength(Texts, 0);
  ItemSess := '';
  FmtUnused := 0;
  Gate.Loc := '';
  Gate.Severity := '';
  Gate.Text := GateText;
  Gate.FileIdx := -1;
  for si := 0 to High(Stages) do
  begin
    if Stages[si].Scope <> Scope then
      Continue;
    if Scope = 'per_item' then
      Ok := ItemStageApplies(Stages[si], GatePaths)
    else
      Ok := StageApplies(Stages[si], '', 0, Gate, True);
    if not Ok then
    begin
      C.Log.Add('  - ' + Stages[si].Id + ' ' + ItemLabel + ': não se aplica (when)');
      CtxFlushLog(C);
      Continue;
    end;
    ResolveStage(Stages[si], C.Names, C.GlobalModel, C.TimeoutS, C.MaxTurns, StageNames, StageModel,
      StTimeout, StTurns);
    PriorText := '';
    for i := 0 to High(Ids) do
      PriorText := PriorText + '### ' + Ids[i] + LineEnding + Texts[i] + LineEnding;
    if PriorText = '' then
      PriorText := '(no earlier answer)' + LineEnding;
    n := Length(KeyNames);
    SetLength(Names2, n + 1);
    SetLength(Values2, n + 1);
    for i := 0 to n - 1 do
    begin
      Names2[i] := KeyNames[i];
      Values2[i] := KeyValues[i];
    end;
    Names2[n] := 'prior_answers';
    Values2[n] := PriorText;
    CtxFlushLog(C);
    Write(StdErr, '  … ' + Stages[si].Id + ' ' + ItemLabel + LineEnding);
    Flush(StdErr);
    if not PromptForStage(Stages[si], Target, Names2, Values2, Prompt, SkillErr) then
    begin
      C.Log.Add('  - ' + Stages[si].Id + ' ' + ItemLabel + ': ' + SkillErr);
      Inc(C.FailCalls);
      Exit;
    end;
    if RunLadder(Stages[si].Id + ' ' + ItemLabel, StageNames, C.Profiles, C.Acp, C.AllowExternal, C.RootDir,
      Prompt, StageModel, Stages[si].Effort, Stages[si].ExecProfile,
      Stages[si].Session, ItemSess, '', C.SessPrefix, StTimeout, StTurns, C.SessSeq, C.Log, Res, Used, Own,
      laAny, FmtUnused) then
    begin
      Inc(C.OkCalls);
      CtxFlushLog(C);
      CtxAddTokens(C, Res);
      ItemSess := Own;
      SetLength(Ids, Length(Ids) + 1);
      SetLength(Texts, Length(Texts) + 1);
      Ids[High(Ids)] := Stages[si].Id;
      Texts[High(Texts)] := Trim(Res.Text);
    end
    else
    begin
      Inc(C.FailCalls);
      if Res.ConsentDenied then
        Inc(C.ConsentDenied);
      CtxFlushLog(C);
      CtxAddTokens(C, Res);
    end;
  end;
end;

function ResolveTransport(out Transport, Err: string): Boolean;
begin
  Err := '';
  Transport := LowerCase(Trim(KpGetenv('KP_HARNESS_TRANSPORT')));
  if Transport = '' then
    Transport := 'acp';
  Result := (Transport = 'acp') or (Transport = 'exec');
  if not Result then
    Err := 'KP_HARNESS_TRANSPORT deve ser acp ou exec (recebido: ' + Transport + ')';
end;

{ Provisional upstream timeouts for the ladder. 900s covers a cold local load
  (measured 252s on the first call, 2026-10-06). An operator export wins.
  Shrink only after a measured distribution; the intended band is 270–300s. }
procedure EnsureZeroStreamTimeouts;
const
  Provisional = '900s';
begin
  if Trim(KpGetenv('ZERO_RESPONSE_HEADER_TIMEOUT')) = '' then
    KpSetEnv('ZERO_RESPONSE_HEADER_TIMEOUT', Provisional);
  if Trim(KpGetenv('ZERO_STREAM_IDLE_TIMEOUT')) = '' then
    KpSetEnv('ZERO_STREAM_IDLE_TIMEOUT', Provisional);
end;

{ ladder = ordered harness profiles; local/external comes from the profile's baseUrl }
function SetupLadder(var Opt: TPhasedOptions; out Profiles: TProfileList; out Names: TStrArr;
  out Err: string): Boolean;
var
  Combined: string;
  Code: Integer;
begin
  Err := '';
  EnsureZeroStreamTimeouts;
  if InvokeHarnessRaw(['providers', 'list', '--json'], 30000, Combined, Code) and (Code = 0) then
    Profiles := ParseProviderProfiles(Combined)
  else
    SetLength(Profiles, 0);
  Result := LadderProfileNames(Opt, Profiles, Names, Err);
  if Result and not Opt.AllowExternal then
    Opt.AllowExternal := EnvTruthy('KP_REVIEW_LADDER_ALLOW_EXTERNAL');
end;

{ Acp = nil for the exec transport. No silent fallback: a missing helper or an agent that
  cannot start is an error the caller reports. }
function StartTransport(const Transport, RepoDir, Argv0: string; out Acp: TAcpHelper;
  out Info, Err: string): Boolean;
var
  HelperBin: string;
begin
  Acp := nil;
  Info := '';
  Err := '';
  Result := True;
  if Transport <> 'acp' then
  begin
    Info := 'transporte: exec';
    Exit;
  end;
  HelperBin := LocateAcpHelper(RepoDir, Argv0);
  if HelperBin = '' then
  begin
    Err := 'kp-acp não encontrado (compile go/kp-acp ou defina KP_ACP_BIN); ' +
      'KP_HARNESS_TRANSPORT=exec usa o transporte exec';
    Exit(False);
  end;
  Acp := TAcpHelper.Create;
  if not Acp.Start(HelperBin, Err) then
  begin
    FreeAndNil(Acp);
    Exit(False);
  end;
  Info := 'transporte: acp (agente: ' + Acp.AgentArgv + ')';
end;

function ParsePrepChangedFiles(A: TJSONArray): TChangedFiles;
var
  i: Integer;
  O: TJSONObject;
begin
  SetLength(Result, 0);
  if A = nil then
    Exit;
  for i := 0 to A.Count - 1 do
  begin
    if not (A.Items[i] is TJSONObject) then
      Continue;
    O := TJSONObject(A.Items[i]);
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)].Status := O.Get('status', '');
    Result[High(Result)].Filename := O.Get('filename', '');
  end;
end;

function ParseIsolatedFiles(Data: TJSONData): TIsolatedFiles;
var
  A: TJSONArray;
  O: TJSONObject;
  i: Integer;
begin
  SetLength(Result, 0);
  if not (Data is TJSONArray) then
    Exit;
  A := TJSONArray(Data);
  for i := 0 to A.Count - 1 do
  begin
    if not (A.Items[i] is TJSONObject) then
      Continue;
    O := TJSONObject(A.Items[i]);
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)].Path := O.Get('path', '');
    Result[High(Result)].Reason := O.Get('reason', '');
  end;
end;

{ Path and reason come from git and land in a report that can become a PR comment.
  Collapse controls, then turn a backtick into an apostrophe so it cannot close the
  code span that wraps the path. }
function FormatIsolatedFiles(const Files: TIsolatedFiles): string;
var
  i: Integer;
  PathLine, ReasonLine: string;
begin
  Result := '';
  if Length(Files) = 0 then
    Exit;
  Result := '- **isolated_files:**' + LineEnding;
  for i := 0 to High(Files) do
  begin
    PathLine := StringReplace(SanitizeOneLine(Files[i].Path, 1024), '`', '''', [rfReplaceAll]);
    ReasonLine := StringReplace(SanitizeOneLine(Files[i].Reason, 1024), '`', '''', [rfReplaceAll]);
    Result := Result + '  - `' + PathLine + '` — ' + ReasonLine + LineEnding;
  end;
end;

function WriteBaseModeReceipt(const Opt: TPhasedOptions; const RepoDir, Argv0, RootDir,
  RepoIdentity, BaseSHA, HeadSHA, StartedAt, PrepBin, CodeReviewBin, CodeReviewCov, CljTier0Cov,
  PhasedLLMCov: string; const PrepJSONPath: string; out Detail: string): Boolean;
var
  Bin, Finished, ToolCR, ToolClj, ToolPhased: string;
  Code: Integer;
begin
  Detail := '';
  if Trim(Opt.ReceiptPath) = '' then
    Exit(True);
  Bin := LocateGoBinary('kp-base-receipt', 'KP_BASE_RECEIPT_BIN', RepoDir, Argv0);
  if Bin = '' then
  begin
    Detail := 'kp-base-receipt não encontrado (compile go/kp-base-receipt ou defina KP_BASE_RECEIPT_BIN)';
    Exit(False);
  end;
  Finished := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"', LocalTimeToUniversal(Now));
  if (CodeReviewCov = 'completed') or (CodeReviewCov = 'failed') then
    ToolCR := 'kp-code-review|' + CodeReviewCov + '|' + CodeReviewBin + '|fpc'
  else
    ToolCR := 'kp-code-review|not_applicable||';
  if CljTier0Cov <> '' then
    ToolClj := 'kp-review-clj-tier0|' + CljTier0Cov + '||fpc'
  else
    ToolClj := 'kp-review-clj-tier0|not_applicable||';
  if PhasedLLMCov <> '' then
    ToolPhased := 'kp-review-phased|' + PhasedLLMCov + '||fpc'
  else
    ToolPhased := 'kp-review-phased|not_applicable||';
  if Trim(PrepJSONPath) <> '' then
    Result := RunCapture(Bin, [
      'write', '--out', Opt.ReceiptPath,
      '--repo', RepoIdentity,
      '--base-sha', BaseSHA,
      '--head-sha', HeadSHA,
      '--scope', 'diff',
      '--started', StartedAt,
      '--finished', Finished,
      '--instructions-root', RootDir,
      '--repo-dir', RepoDir,
      '--diff-json', PrepJSONPath,
      '--tool', 'kp-diff-prep|completed|' + PrepBin + '|dev',
      '--tool', ToolCR,
      '--tool', ToolClj,
      '--tool', ToolPhased
    ], 60000, Detail, Code) and (Code = 0)
  else
    Result := RunCapture(Bin, [
      'write', '--out', Opt.ReceiptPath,
      '--repo', RepoIdentity,
      '--base-sha', BaseSHA,
      '--head-sha', HeadSHA,
      '--scope', 'diff',
      '--started', StartedAt,
      '--finished', Finished,
      '--instructions-root', RootDir,
      '--repo-dir', RepoDir,
      '--tool', 'kp-diff-prep|completed|' + PrepBin + '|dev',
      '--tool', ToolCR,
      '--tool', ToolClj,
      '--tool', ToolPhased
    ], 60000, Detail, Code) and (Code = 0);
end;

procedure AddUnansweredItem(var U: TUnansweredList; const Stage, Target, Reason: string);
var
  k: Integer;
begin
  k := Length(U);
  SetLength(U, k + 1);
  U[k].Stage := Stage;
  U[k].Target := Target;
  U[k].Reason := Reason;
  if U[k].Reason = '' then
    U[k].Reason := 'harness_error';
end;

procedure ExecutePhasedMatrixStages(const MxRun: TPhasedMatrixRun; const Opt: TPhasedOptions;
  const RootDir, SessPrefix: string; const Profiles: TProfileList; const Names: TStrArr;
  const Stages: TStageList; const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  var Acp: TAcpHelper; TimeoutS, MaxTurns, MaxFiles, MaxClaims, MaxFileBytes: Integer;
  var TextErr: string; var Flushed, SessSeq: Integer; out ReportMD, Status: string;
  out RunFailed: Boolean);
var
  i, j, si, ci, UsageCalls, LogShown, FilesTaken, Dropped, OkCalls, FailCalls, FormatErrors,
    ConsentDenied, Confirmed, Refuted, Unverif, InDiffCount, OutDiffCount, Tmp, StTimeout, StTurns,
    SumPrompt, SumCached, SumComp: Integer;
  ClosedFormat: Boolean;
  StageNames, FileSess, ClaimSess, VerdictProf, VerdictStage: TStrArr;
  Log, SkipLog, DeniedAll: TStringList;
  Claims, All: TClaims;
  Verdicts: array of TVerdict;
  Claim, Swap: TClaim;
  Verdict: TVerdict;
  Res: TCallResult;
  NoClaim: TClaim;
  ClaimHist: TStrArr;
  Used, Own, Reason, Body, PriorText, TokLine, StageModel, EvidenceNote, Prompt, SkillErr: string;
  Chosen, FamErr, FamilyTable, PriorKind, NewKind, ConfirmerName: string;
  MxNames, MxValues: TStrArr;
  Excess: TClaims;
  Extras: TPhasedReportExtras;
  CapLine: string;
  NoCallModel: TCallModel;
  Scanner: string;
  ModelVerdict: TVerdict;
  Unanswered: TUnansweredList;
  ProbeNames: TStrArr;
  ProbeFmt: Integer;

  procedure AddOpinion(Idx: Integer; const Stage, Prof, Kind, Note: string; const M: TCallModel);
  var
    k: Integer;
  begin
    if Idx > High(Extras.Opinions) then
      SetLength(Extras.Opinions, Idx + 1);
    k := Length(Extras.Opinions[Idx]);
    SetLength(Extras.Opinions[Idx], k + 1);
    Extras.Opinions[Idx][k].Stage := Stage;
    { the profile that answered, by name: "(ativo)" is resolved }
    if (Prof = '(ativo)') and (ActiveProfileName(Profiles) <> '') then
      Extras.Opinions[Idx][k].Profile := ActiveProfileName(Profiles)
    else
      Extras.Opinions[Idx][k].Profile := Prof;
    Extras.Opinions[Idx][k].Kind := Kind;
    Extras.Opinions[Idx][k].Note := Copy(Note, 1, 8192);
    Extras.Opinions[Idx][k].Model := M;
  end;

  { "<stage> (<perfil>; modelo: …)" of one opinion, for the markdown }
  function OpinionHead(const O: TOpinion): string;
  var
    P: string;
  begin
    P := O.Profile;
    if P = '' then
      P := 'sem perfil';
    Result := O.Stage + ' (' + P + '; ' + PhasedModelText(O.Model.ModelSource, O.Model.ModelAlias,
      O.Model.ProxyJoin, O.Model.ModelsResponded) + ')';
  end;

  procedure FlushLog;
  begin
    if Log = nil then Exit;
    while LogShown < Log.Count do
    begin
      Write(StdErr, Log[LogShown] + LineEnding);
      Flush(StdErr);
      Inc(LogShown);
    end;
  end;

  procedure Ask(const What: string);
  begin
    if Length(TextErr) > Flushed then
    begin
      Write(StdErr, Copy(TextErr, Flushed + 1, MaxInt));
      Flush(StdErr);
      Flushed := Length(TextErr);
    end;
    FlushLog;
    Write(StdErr, '  … ' + What + LineEnding);
    Flush(StdErr);
  end;

  function ScannerFor(const Name: string): string;
  var
    k: Integer;
  begin
    Result := '(sem evidência do scanner determinístico para este arquivo)';
    for k := 0 to High(ScanNames) do
      if ScanNames[k] = Name then
        Exit(ScanTexts[k]);
  end;

  procedure AddClaimQ(Idx: Integer; Answered: Boolean; const Why: string);
  var
    k: Integer;
  begin
    if Idx > High(Extras.ClaimQs) then
      SetLength(Extras.ClaimQs, Idx + 1);
    k := Length(Extras.ClaimQs[Idx]);
    SetLength(Extras.ClaimQs[Idx], k + 1);
    Extras.ClaimQs[Idx][k].Applied := True;
    Extras.ClaimQs[Idx][k].Answered := Answered;
    Extras.ClaimQs[Idx][k].Reason := Why;
  end;

  { 5.25, contract 1: the error inside stage 2 still writes the report (status error, run_error) }
  procedure WriteErrorReport;
  var
    k, C, R, U: Integer;
  begin
    C := 0;
    R := 0;
    U := 0;
    for k := 0 to High(All) do
      if (k <= High(Verdicts)) and (Verdicts[k].Kind = 'CONFIRMED') then
        Inc(C)
      else if (k <= High(Verdicts)) and (Verdicts[k].Kind = 'REFUTED') then
        Inc(R)
      else
        Inc(U);
    Extras.Unanswered := Unanswered;
    { 5.27: the elapsed seconds of the run, as in the report of a run that ends normally }
    GRunElapsedS := PhasedElapsedMs div 1000;
    RecordPhasedHistory(MxRun.Mode, MxRun.Repo, 'error', ComputeOutcome('error', Unanswered, U, Length(Extras.Capped),
      Extras.Skipped, Length(MxRun.Isolated)), Extras, TextErr);
    WritePhasedStage2Report(Opt, MxRun, 'error', FilesTaken, C, R, U, FormatErrors, All, Verdicts, VerdictProf,
      VerdictStage, Extras, TextErr);
  end;

  procedure AddTokens;
  begin
    if Res.UsageKnown then
    begin
      Inc(UsageCalls);
      Inc(SumPrompt, Res.PromptTok);
      Inc(SumCached, Res.CachedTok);
      Inc(SumComp, Res.CompTok);
    end;
    if (Res.Denied <> '') and (DeniedAll <> nil) then
      DeniedAll.Add(Res.Denied);
  end;

begin
  RunFailed := False;
  Status := '';
  ReportMD := '';
  { the family table of the installed KP (Run*Core loaded it), never RootDir's (keen-platypus#465) }
  FamilyTable := GFamilyTable;
  LogShown := 0;
  UsageCalls := 0;
  NoClaim.Loc := '';
  NoClaim.Severity := '';
  NoClaim.Text := '';
  NoClaim.FileIdx := -1;
  SetLength(FileSess, Length(Diffs));
  Extras.Stage2Ran := True;
  Extras.Skipped := nil;
  Extras.Capped := nil;
  Extras.Opinions := nil;
  Extras.ClaimQs := nil;
  Extras.Unanswered := nil;
  Extras.ChronicRuns := 0;
  Extras.ChronicReason := '';
  Extras.ChronicHint := '';
  NoCallModel.ModelRequested := '';
  NoCallModel.ModelAlias := '';
  NoCallModel.ModelSource := 'alias';
  NoCallModel.ProxyJoin := 'off';
  NoCallModel.ModelsResponded := nil;
  NoCallModel.ProvidersResponded := nil;
  Log := TStringList.Create;
  { the entry refused without a table (5.12); a direct call with no table logs nothing here }
  if FamilyTable <> '' then
    Log.Add('  - tabela de famílias: ' + GFamilyTablePath);
  SkipLog := TStringList.Create;
  DeniedAll := TStringList.Create;
  GCalls := nil;
  GCallsOn := True;
  Unanswered := nil;
  try
    { 5.24, contract 3: one cheap call to the first profile of the global ladder, through the same
      gates (table, consent, redaction, breaker, budget); out of calls[] and of every counter }
    GProbe.Result := 'off';
    if Length(Names) > 0 then
    begin
      GProbe.Profile := Names[0];
      if GProbe.Profile = '' then
        GProbe.Profile := '(ativo)';
    end;
    if (Length(Names) > 0) and (KpGetenv('KP_REVIEW_PHASED_PROBE') <> '0') then
    begin
      SetLength(ProbeNames, 1);
      ProbeNames[0] := Names[0];
      ProbeFmt := 0;
      GLadderProbe := True;
      GCallsOn := False;
      try
        if RunLadder('sonda', ProbeNames, Profiles, Acp, Opt.AllowExternal, RootDir, PhasedProbePrompt, Opt.Model,
          '', '', 'new', '', '', SessPrefix, TimeoutS, MaxTurns, SessSeq, Log, Res, Used, Own, laAny, ProbeFmt) then
          GProbe.Result := 'ok'
        else if GLastCallMade then
        begin
          GProbe.Result := 'failed';
          GProbe.Cls := Res.Failure;
        end
        else
          GProbe.Result := 'skipped';
        if GLastCallMade then
          GProbe.Secs := Res.Secs;
      finally
        GLadderProbe := False;
        GCallsOn := True;
      end;
      FlushLog;
    end;

    OkCalls := 0;
    FailCalls := 0;
    FormatErrors := 0;
    ConsentDenied := 0;
    FilesTaken := 0;
    SumPrompt := 0;
    SumCached := 0;
    SumComp := 0;
    SetLength(All, 0);

    { Stage 2: every per_file row of the matrix, on every reviewable file }
    TextErr := TextErr + LineEnding +
      '=== kp-review-phased: Estágio 2 — perguntas por arquivo (matriz: ' + MxRun.MatrixPath + ') ===' +
      LineEnding;
    Extras.Skipped := PlanStage2Files(Diffs, MaxFiles, MaxFileBytes);
    for i := 0 to High(Diffs) do
    begin
      Reason := '';
      for j := 0 to High(Extras.Skipped) do
        if Extras.Skipped[j].Idx = i then
          Reason := Extras.Skipped[j].Reason;
      if Reason <> '' then
      begin
        SkipLog.Add('  - ' + Diffs[i].Name + ': ' + Reason);
        Continue;
      end;
      Inc(FilesTaken);
      for si := 0 to High(Stages) do
      begin
        if Stages[si].Scope <> 'per_file' then
          Continue;
        if not StageApplies(Stages[si], Diffs[i].Name, CountClaimsFor(All, i), NoClaim, False) then
        begin
          Log.Add('  - ' + Stages[si].Id + ' ' + Diffs[i].Name + ': não se aplica (when)');
          FlushLog;
          Continue;
        end;
        ResolveStage(Stages[si], Names, Opt.Model, TimeoutS, MaxTurns, StageNames, StageModel,
          StTimeout, StTurns);
        PriorText := PriorClaimsText(All, i);
        Ask(Stages[si].Id + ' ' + Diffs[i].Name);
        MatrixPerFilePromptKeys(MxRun, Diffs[i].Name, ScannerFor(Diffs[i].Name), Diffs[i].Text,
          PriorText, MaxClaims, MxNames, MxValues);
        if not PromptForStage(Stages[si], Diffs[i].Name, MxNames, MxValues, Prompt, SkillErr) then
        begin
          TextErr := TextErr + 'kp-review-phased: ' + SkillErr + LineEnding;
          Log.Add('  - ' + Stages[si].Id + ' ' + Diffs[i].Name + ': ' + SkillErr);
          Status := 'error';
          RunFailed := True;
          WriteErrorReport;
          Exit;
        end;
        if RunLadder(Stages[si].Id + ' ' + Diffs[i].Name, StageNames, Profiles, Acp, Opt.AllowExternal,
          RootDir, Prompt, StageModel,
          Stages[si].Effort, Stages[si].ExecProfile, Stages[si].Session, FileSess[i], '', SessPrefix, StTimeout, StTurns,
          SessSeq, Log, Res, Used, Own, laClaims, FormatErrors) then
        begin
          FlushLog;
          AddTokens;
          FileSess[i] := Own;
          Claims := ParseClaimsCapped(Res.Text, MaxClaims, Dropped, Excess);
          Inc(OkCalls);
          if Dropped > 0 then
            Log.Add('  - ' + Stages[si].Id + ' ' + Diffs[i].Name + ': ' + IntToStr(Dropped) +
              ' alegação(ões) descartada(s): localização inválida (esperado file:line, linha com até 9 dígitos) ou sem corpo');
          if Length(Excess) > 0 then
          begin
            for j := 0 to High(Excess) do
            begin
              Excess[j].FileIdx := i;
              Excess[j].Stage := Stages[si].Id;
              Excess[j].Profile := Used;
            end;
            Log.Add(PerAnswerCapLine(Stages[si].Id, Diffs[i].Name, Length(Excess), MaxClaims));
            AddPerAnswerCapped(Extras.Capped, Excess, Stages[si].Id, Diffs[i].Name);
          end;
          for j := 0 to High(Claims) do
          begin
            Claims[j].FileIdx := i;
            Claims[j].Stage := Stages[si].Id;
            Claims[j].Profile := Used;
            { a later row may raise again what an earlier one already raised on this file }
            if not HasClaim(All, Claims[j]) then
            begin
              SetLength(All, Length(All) + 1);
              All[High(All)] := Claims[j];
            end;
          end;
        end
        else
        begin
          Inc(FailCalls);
          if Res.ConsentDenied then
            Inc(ConsentDenied);
          AddUnansweredItem(Unanswered, Stages[si].Id, Diffs[i].Name, Res.Reason);
          FlushLog;
          AddTokens;
        end;
      end;
    end;

    { highest severity first, then cap the validation budget }
    for i := 1 to High(All) do
    begin
      Swap := All[i];
      j := i - 1;
      while (j >= 0) and (SeverityRank(All[j].Severity) < SeverityRank(Swap.Severity)) do
      begin
        All[j + 1] := All[j];
        Dec(j);
      end;
      All[j + 1] := Swap;
    end;
    DropCappedAlreadyKept(Extras.Capped, All);
    CapLine := ApplyTotalClaimCap(All, MaxClaims, Extras.Capped);
    if CapLine <> '' then
      SkipLog.Add(CapLine);

    InDiffCount := 0;
    OutDiffCount := 0;
    for ci := 0 to High(All) do
    begin
      All[ci].OutOfDiff := ClaimIsOutOfDiff(All[ci].Loc, All[ci].FileIdx, Diffs);
      if All[ci].OutOfDiff then
        Inc(OutDiffCount)
      else
        Inc(InDiffCount);
    end;

    { Stage 3: every per_claim row, on every claim. Deterministic combination, no scoring:
      any REFUTED refutes; CONFIRMED needs every row to confirm; anything else is unverified. }
    TextErr := TextErr + LineEnding +
      '=== kp-review-phased: Estágio 3 — validação por alegação (matriz) ===' + LineEnding;
    SetLength(Verdicts, Length(All));
    SetLength(VerdictProf, Length(All));
    SetLength(VerdictStage, Length(All));
    SetLength(ClaimSess, Length(All));
    SetLength(ClaimHist, Length(All));
    SetLength(Extras.Opinions, Length(All));
    SetLength(Extras.ClaimQs, Length(All));
    for ci := 0 to High(All) do
    begin
      Claim := All[ci];
      Verdicts[ci].Kind := '';
      Verdicts[ci].Loc := '';
      Verdicts[ci].Note := '';
      { the code of the claimed line goes in the prompt in every transport (keen-platypus#466); the
        deterministic check reads the same excerpt (keen-platypus#473) }
      EvidenceNote := ClaimEvidenceNote(Claim, Diffs, Opt.DiffOnly);
      for si := 0 to High(Stages) do
      begin
        if Stages[si].Scope <> 'per_claim' then
          Continue;
        if not StageApplies(Stages[si], Diffs[Claim.FileIdx].Name, 0, Claim, True) then
        begin
          Log.Add('  - ' + Stages[si].Id + ' ' + Claim.Loc + ': não se aplica (when)');
          FlushLog;
          Continue;
        end;
        ResolveStage(Stages[si], Names, Opt.Model, TimeoutS, MaxTurns, StageNames, StageModel,
          StTimeout, StTurns);
        if Stages[si].RequireDifferentFamily then
        begin
          PriorKind := Verdicts[ci].Kind;
          ConfirmerName := VerdictProf[ci];
          if ConfirmerName = '(ativo)' then
            ConfirmerName := ActiveProfileName(Profiles);
          if not SecondOpinionDecisionAt(Stages[si].Profile, PriorKind, ConfirmerName, FamilyTable,
            Profiles, Opt.AllowExternal, Chosen, NewKind, FamErr) then
          begin
            Verdicts[ci].Kind := NewKind;
            if FamErr <> '' then
            begin
              { the second opinion that refused without calling is an opinion too (contract 3) }
              AddOpinion(ci, Stages[si].Id, '', 'unverifiable', FamErr, NoCallModel);
              Verdicts[ci].Note := FamErr;
              Log.Add('  - ' + Stages[si].Id + ' ' + Claim.Loc + ': ' + FamErr +
                '; veredito não confirmado');
            end
            else
              Log.Add('  - ' + Stages[si].Id + ' ' + Claim.Loc + ': pulado (sem confirmação anterior)');
            FlushLog;
            Continue;
          end;
          Verdicts[ci].Kind := NewKind;
          SetLength(StageNames, 1);
          StageNames[0] := Chosen;
        end;
        PriorText := ClaimHist[ci];
        if PriorText = '' then
          PriorText := '(no earlier verdict)' + LineEnding;
        Ask(Stages[si].Id + ' ' + Claim.Loc);
        MatrixPerClaimPromptKeys(MxRun, Claim, EvidenceNote, PriorText, MxNames, MxValues);
        if not PromptForStage(Stages[si], Claim.Loc, MxNames, MxValues, Prompt, SkillErr) then
        begin
          TextErr := TextErr + 'kp-review-phased: ' + SkillErr + LineEnding;
          Log.Add('  - ' + Stages[si].Id + ' ' + Claim.Loc + ': ' + SkillErr);
          Status := 'error';
          RunFailed := True;
          WriteErrorReport;
          Exit;
        end;
        if RunLadder(Stages[si].Id + ' ' + Claim.Loc, StageNames, Profiles, Acp, Opt.AllowExternal, RootDir,
          Prompt, StageModel, Stages[si].Effort, Stages[si].ExecProfile,
          Stages[si].Session, ClaimSess[ci], FileSess[Claim.FileIdx], SessPrefix, StTimeout, StTurns,
          SessSeq, Log, Res, Used, Own, laVerdict, FormatErrors) then
        begin
          FlushLog;
          AddTokens;
          AddClaimQ(ci, True, '');
          ClaimSess[ci] := Own;
          Verdict := ParseVerdict(Res.Text);
          { the opinion is the model's answer as given (5.11, contract 6); the check changes only the
            claim's verdict, whose note says why }
          ModelVerdict := Verdict;
          if Claim.FileIdx >= 0 then
            Scanner := ScannerFor(Diffs[Claim.FileIdx].Name)
          else
            Scanner := '';
          if (Verdict.Kind = 'CONFIRMED') and
            DeterministicCheckOverturns(Claim, Diffs, Opt.DiffOnly, Scanner, Verdict.Note) then
          begin
            Verdict.Kind := 'REFUTED';
            Verdict.Note := 'evidência determinística contradiz o veredito';
          end;
          AddOpinion(ci, Stages[si].Id, Used, OpinionKindOf(ModelVerdict.Kind, False), ModelVerdict.Note,
            GLastCallModel);
          if Verdict.Kind = '' then
            ClaimHist[ci] := ClaimHist[ci] + Stages[si].Id + ': (no parseable verdict)' + LineEnding
          else
            ClaimHist[ci] := ClaimHist[ci] + Stages[si].Id + ': VERDICT|' + Verdict.Kind + '|' +
              Verdict.Loc + '|' + Verdict.Note + LineEnding;
          if Verdict.Kind = 'REFUTED' then
          begin
            Verdicts[ci] := Verdict;
            VerdictProf[ci] := Used;
            VerdictStage[ci] := Stages[si].Id;
            Break;
          end
          else if Verdict.Kind = 'CONFIRMED' then
          begin
            if (Verdicts[ci].Kind <> 'UNVERIFIABLE') and (Verdicts[ci].Kind <> 'UNPARSEABLE') then
            begin
              Verdicts[ci] := Verdict;
              VerdictProf[ci] := Used;
              VerdictStage[ci] := Stages[si].Id;
            end;
          end
          else
          begin
            if Verdict.Kind = 'UNVERIFIABLE' then
              Verdicts[ci].Kind := 'UNVERIFIABLE'
            else
              Verdicts[ci].Kind := 'UNPARSEABLE';
            Verdicts[ci].Note := Verdict.Note;
            VerdictProf[ci] := Used;
            VerdictStage[ci] := Stages[si].Id;
          end;
        end
        else
        begin
          FlushLog;
          AddTokens;
          AddUnansweredItem(Unanswered, Stages[si].Id, 'claim-' + IntToStr(ci + 1), Res.Reason);
          AddClaimQ(ci, False, Unanswered[High(Unanswered)].Reason);
          Verdicts[ci].Kind := 'UNVERIFIABLE';
          Verdicts[ci].Note := PhasedVerdictNoAnswer + ': ' + Copy(Res.ErrMsg, 1, 100);
          ClaimHist[ci] := ClaimHist[ci] + Stages[si].Id + ': (call failed)' + LineEnding;
          if GLastCallMade then
            AddOpinion(ci, Stages[si].Id, GLastCallProfile, 'call_failed', Verdicts[ci].Note, GLastCallModel);
        end;
      end;
    end;

    Confirmed := 0;
    Refuted := 0;
    Unverif := 0;
    for ci := 0 to High(All) do
      if Verdicts[ci].Kind = 'CONFIRMED' then
        Inc(Confirmed)
      else if Verdicts[ci].Kind = 'REFUTED' then
        Inc(Refuted)
      else
        Inc(Unverif);

    if (OkCalls = 0) and (FailCalls > 0) and (ConsentDenied = FailCalls) then
      Status := 'external_not_authorized'
    else if (OkCalls = 0) and (FailCalls > 0) then
      Status := Stage1RunStatus('failed')  { 5.36: with stage 1 complete, a partial result }
    else if FailCalls > 0 then
      Status := 'partial'
    else if OkCalls = 0 then
      Status := 'nothing_reviewed'
    else
      Status := 'ok';

    if UsageCalls = 0 then
      TokLine := 'n/d (o transporte não informou uso)'
    else
      TokLine := 'prompt=' + IntToStr(SumPrompt) + ' cache=' + IntToStr(SumCached) + ' saída=' +
        IntToStr(SumComp) + ' (' + IntToStr(UsageCalls) + ' chamadas com uso)';

    { 5.25: the outcome goes to the history before the stdout is built; the autodiagnosis only informs }
    Extras.Unanswered := Unanswered;
    RecordPhasedHistory(MxRun.Mode, MxRun.Repo, Status, ComputeOutcome(Status, Unanswered, Unverif, Length(Extras.Capped),
      Extras.Skipped, Length(MxRun.Isolated)), Extras, TextErr);

    { report }
    GRunElapsedS := PhasedElapsedMs div 1000;
    Body := MxRun.ReportHeading + LineEnding + LineEnding +
      '- **pass_id:** ' + MxRun.PassID + LineEnding +
      MxRun.SubjectBullet +
      '- **grounding:** ' + MxRun.Grounding + LineEnding +
      FormatIsolatedFiles(MxRun.Isolated) +
      '- **round_trip:** re-run the same command after fixes land; do not treat pass 1 as final.' +
      LineEnding + LineEnding +
      MxRun.PrLineExtra +
      ResultMarker + LineEnding + LineEnding +
      '- **status:** ' + Status + LineEnding +
      '- **transport:** ' + MxRun.Transport + LineEnding +
      '- **matrix:** ' + MxRun.MatrixPath + LineEnding +
      '- **harness_calls_ok:** ' + IntToStr(OkCalls) + ' | **failed:** ' + IntToStr(FailCalls) +
      ' | **format_errors:** ' + IntToStr(FormatErrors) + LineEnding +
      '- **tokens (soma das chamadas):** ' + TokLine + LineEnding +
      '- **claims:** ' + IntToStr(Length(All)) + ' (in_diff ' + IntToStr(InDiffCount) + ', out_of_diff ' +
      IntToStr(OutDiffCount) + ', confirmed ' + IntToStr(Confirmed) + ', refuted ' + IntToStr(Refuted) +
      ', unverified ' + IntToStr(Unverif) + ')' + LineEnding +
      '- **counters:** files_reviewed=' + IntToStr(FilesTaken) + ' claims=' + IntToStr(Length(All)) +
      ' validated=' + IntToStr(Confirmed + Refuted + Unverif) + ' refuted=' + IntToStr(Refuted) +
      ' consent_skipped=' + IntToStr(ConsentDenied) + ' calls_failed=' + IntToStr(FailCalls) + LineEnding +
      PhasedRunLines(Tier0StdoutLine(MxRun.Tier0State, MxRun.Tier0Cause), Unanswered) + ChronicStdoutLine(Extras) +
      '- **harness_calls:**' + LineEnding + Log.Text;
    if SkipLog.Count > 0 then
      Body := Body + '- **skipped:**' + LineEnding + SkipLog.Text;
    if DeniedAll.Count > 0 then
      Body := Body + '- **permission_denied (read-only policy, no human present):**' + LineEnding +
        '  - ' + StringReplace(Trim(DeniedAll.Text), LineEnding, LineEnding + '  - ', [rfReplaceAll]) +
        LineEnding;
    Body := Body + LineEnding + '### Confirmed' + LineEnding + LineEnding;
    Tmp := 0;
    for ci := 0 to High(All) do
      if Verdicts[ci].Kind = 'CONFIRMED' then
      begin
        Inc(Tmp);
        Body := Body + '- **[' + All[ci].Severity + ']** `' + All[ci].Loc + '` — ' + All[ci].Text +
          ClaimOutOfDiffSuffix(All[ci]) + LineEnding + '  - evidência: ' + Verdicts[ci].Note + ' (perfil: ' +
          VerdictProf[ci] + ', pergunta: ' + VerdictStage[ci] + ')' + LineEnding;
      end;
    ClosedFormat := (OkCalls = 0) and (FailCalls > ConsentDenied) and (Length(All) = 0) and (FormatErrors > 0);
    if Tmp = 0 then
      if ClosedFormat then
        Body := Body + 'sem resposta válida no contrato.' + LineEnding
      else
        Body := Body + 'nenhuma alegação confirmada.' + LineEnding;
    Body := Body + LineEnding + '### Refuted' + LineEnding + LineEnding;
    Tmp := 0;
    for ci := 0 to High(All) do
      if Verdicts[ci].Kind = 'REFUTED' then
      begin
        Inc(Tmp);
        Body := Body + '- `' + All[ci].Loc + '` — ' + All[ci].Text + ClaimOutOfDiffSuffix(All[ci]) +
          LineEnding + '  - refutada: ' + Verdicts[ci].Note + LineEnding;
        { a confirmation and a refutation: both answers, each with its model and source; the KP keeps
          refuted (ADR-0015) and does not resolve the divergence (keen-platypus#465) }
        for j := 0 to High(Extras.Opinions[ci]) do
          if Extras.Opinions[ci][j].Kind = 'confirmed' then
          begin
            for i := 0 to High(Extras.Opinions[ci]) do
              if Extras.Opinions[ci][i].Kind = 'confirmed' then
                Body := Body + '  - divergência: ' + OpinionHead(Extras.Opinions[ci][i]) + ' confirmou: ' +
                  Extras.Opinions[ci][i].Note + LineEnding;
            for i := 0 to High(Extras.Opinions[ci]) do
              if Extras.Opinions[ci][i].Kind = 'refuted' then
                Body := Body + '  - divergência: ' + OpinionHead(Extras.Opinions[ci][i]) + ' refutou: ' +
                  Extras.Opinions[ci][i].Note + LineEnding;
            Break;
          end;
      end;
    if (Tmp = 0) and not ClosedFormat then
      Body := Body + 'nenhuma.' + LineEnding;
    Body := Body + LineEnding + '### Unverified' + LineEnding + LineEnding;
    Tmp := 0;
    for ci := 0 to High(All) do
      if (Verdicts[ci].Kind <> 'CONFIRMED') and (Verdicts[ci].Kind <> 'REFUTED') then
      begin
        Inc(Tmp);
        Body := Body + '- **[' + All[ci].Severity + ']** `' + All[ci].Loc + '` — ' + All[ci].Text +
          ClaimOutOfDiffSuffix(All[ci]) + LineEnding;
        if Copy(Verdicts[ci].Note, 1, Length(PhasedVerdictNoAnswer)) = PhasedVerdictNoAnswer then
          Body := Body + '  - ' + Verdicts[ci].Note + LineEnding
        else if Verdicts[ci].Kind = 'UNVERIFIABLE' then
          Body := Body + '  - sem evidência: ' + Verdicts[ci].Note + LineEnding
        else
          Body := Body + '  - sem veredito parseável do harness (tratada como não verificada)' +
            LineEnding;
      end;
    if (Tmp = 0) and not ClosedFormat then
      Body := Body + 'nenhuma.' + LineEnding;

    ReportMD := Body;
    if (Status = 'failed') or (Status = 'external_not_authorized') then
      RunFailed := True;
    { skipped_by_cap is the number of cut claims; it used to get the format drops of the last answer,
      and stack garbage when no stage 2 call succeeded (keen-platypus#464) }
    WritePhasedStage2Report(Opt, MxRun, Status, FilesTaken, Confirmed, Refuted, Unverif, FormatErrors, All,
      Verdicts, VerdictProf, VerdictStage, Extras, TextErr);
  finally
    Log.Free;
    SkipLog.Free;
    DeniedAll.Free;
    GCallsOn := False;
    GCalls := nil;
  end;
end;


{ Pre-PR local mode: diff Opt.Base...HEAD via kp-diff-prep; no gh (#233). }
{ 5.28, contract 5: the state of the tier-0 goes to the run (report, stdout), to the log and to its outcome }
procedure NoteTier0Of(const TierRes: TReviewTier0Result; Ms: Int64; var MxRun: TPhasedMatrixRun);
begin
  Tier0State(TierRes, MxRun.Tier0State, MxRun.Tier0Cause);
  PhasedLogTier0(MxRun.Tier0State, MxRun.Tier0Cause, Ms);
  PhasedLogNoteTier0(MxRun.Tier0State);
end;

end.
