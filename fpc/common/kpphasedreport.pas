unit kpphasedreport;

{$mode objfpc}{$H+}

{ The phased JSON report (PHASED_REVIEW_REPORT_SCHEMA.md) and the baseline comparison.
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, kpphasedclaims, kpphasedargs, kpphaseddiff, kpphasedmatrix, kpphasedrunstate,
  kpphasedoutcome;

type
  TIsolatedFile = record
    Path, Reason: string;
  end;
  TIsolatedFiles = array of TIsolatedFile;

  TPhasedMatrixRun = record
    Mode: TPhasedMatrixMode;
    SubjectRef: string;
    Repo, Title, Grounding, PassID, MatrixPath, Transport: string;
    BaseSHA, HeadSHA: string;
    DiffLen: Integer;
    ReportHeading: string;
    SubjectBullet: string;
    PrLineExtra: string;
    Isolated: TIsolatedFiles;
    ScannerSignals: TSignals;  { 5.25: the classified scanner findings of stage 1 }
    Tier0State, Tier0Cause: string;  { 5.28: the tier-0 of the run ('' = not reached) }
  end;

  { report fields that exist only when stage 2 ran }
  TPhasedReportExtras = record
    Stage2Ran: Boolean;
    Skipped: TSkippedFiles;
    Capped: TCappedClaims;
    Opinions: array of TOpinions;  { per claim, same index as All }
    ClaimQs: array of TClaimQuestions;  { 5.25: per claim, same index as All }
    Unanswered: TUnansweredList;        { 5.25 }
    ChronicRuns: Integer;               { 5.25: 0 = the autodiagnosis did not fire }
    ChronicReason, ChronicHint: string;
    Stage2Omitted: Integer;             { 5.45 (D5.45-33): files of stage 2 left out of a batch answer }
  end;


function ComparableBody(const Full: string): string;
function CompareBaselineReport(const BaselinePath, NewBody: string;
  out Msg: string): Boolean;
function BuildPhasedReviewReportJSON(const MxRun: TPhasedMatrixRun; const Status: string;
  FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr): string;
{ counters.skipped_by_cap is Length(Extras.Capped) when stage 2 ran (keen-platypus#464) }
function BuildPhasedReviewReportJSONEx(const MxRun: TPhasedMatrixRun; const Status: string;
  FilesReviewed, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr; const Extras: TPhasedReportExtras): string;
{ the line field of a claim location: the text after its last ':', or 1 }
function ClaimLineField(const Loc: string): string;
procedure WritePhasedReviewReportIfRequested(const Opt: TPhasedOptions; const MxRun: TPhasedMatrixRun;
  const Status: string; FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified,
  FormatErrors: Integer; const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr; const Chronic: TPhasedReportExtras; var TextErr: string);
procedure WritePhasedStage2Report(const Opt: TPhasedOptions; const MxRun: TPhasedMatrixRun;
  const Status: string; FilesReviewed, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict; const VerdictProf, VerdictStage: TStrArr;
  const Extras: TPhasedReportExtras; var TextErr: string);
procedure MatrixPerFilePromptKeys(const Run: TPhasedMatrixRun; const FileName, Scanner, DiffText,
  PriorText: string; MaxClaims: Integer; out Names, Values: TStrArr);
procedure MatrixBatchPerFilePromptKeys(const Run: TPhasedMatrixRun; const FileList, DiffBlock, ScanBlock,
  PriorBlock: string; MaxClaims: Integer; out Names, Values: TStrArr);
procedure MatrixPerClaimPromptKeys(const Run: TPhasedMatrixRun; const Claim: TClaim;
  const EvidenceNote, PriorText: string; out Names, Values: TStrArr);

implementation

uses
  fpjson, jsonparser, DateUtils, kpreviewtier0, kpsecuretemp, kpjsonutf8, kpsqlitero, kpphasedlog,
  kpphasedrefusal, kptier0state, kpphasedusage, kpphasedladder, kpphasedstage1, kpphasedredaction,
  kpphasedsyntaxcheck, kpphasedspend;

function ComparableBody(const Full: string): string;
var
  P: Integer;
  SL: TStringList;
  i: Integer;
begin
  Result := Full;
  P := Pos(ResultMarker, Result);
  if P > 0 then
    Result := Copy(Result, P, MaxInt);
  SL := TStringList.Create;
  try
    SL.Text := Result;
    Result := '';
    { pass_id, and the 5.24 lines that change on every run (time per tier, budget; 5.44: the per-call cap) }
    for i := 0 to SL.Count - 1 do
      if (Copy(SL[i], 1, 14) <> '- **pass_id:**') and (Copy(SL[i], 1, 7) <> '- tier ') and
        (Copy(SL[i], 1, Length('- orçamento: ')) <> '- orçamento: ') and
        (Copy(SL[i], 1, Length('- teto por chamada: ')) <> '- teto por chamada: ') and
        (Copy(SL[i], 1, Length('- maior gasto do prazo: ')) <> '- maior gasto do prazo: ') and
        (Copy(SL[i], 1, Length('- tier-0: ')) <> '- tier-0: ') and
        (Copy(SL[i], 1, Length('- autodiagnóstico: ')) <> '- autodiagnóstico: ') and
        (Copy(SL[i], 1, Length('- **outcome_stages:** ')) <> '- **outcome_stages:** ') and
        (Pos('paralelo: P=', SL[i]) = 0) and (Pos(' lote ', SL[i]) = 0) then
        Result := Result + Trim(SL[i]) + LineEnding;
  finally
    SL.Free;
  end;
  Result := Trim(Result);
end;

function CompareBaselineReport(const BaselinePath, NewBody: string; out Msg: string): Boolean;
var
  SL: TStringList;
begin
  Msg := '';
  Result := True;
  if BaselinePath = '' then
    Exit;
  if not FileExists(BaselinePath) then
  begin
    Msg := 'baseline-report: arquivo não encontrado: ' + BaselinePath;
    Exit(False);
  end;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(BaselinePath);
    if ComparableBody(SL.Text) = ComparableBody(NewBody) then
      Msg := 'round-trip: baseline igual (mesmo corpo do relatório — as correções podem não estar refletidas ainda)'
    else
      Msg := 'round-trip: baseline mudou';
  finally
    SL.Free;
  end;
end;

function NormalizeReportSeverity(const S: string): string;
var
  U: string;
begin
  U := UpperCase(Trim(S));
  if (U = 'HIGH') or (U = 'CRITICAL') then
    Exit('HIGH');
  if U = 'LOW' then
    Exit('LOW');
  Result := 'MEDIUM';
end;

function ReportVerdictLabel(const Kind: string): string;
begin
  if Kind = 'CONFIRMED' then
    Result := 'confirmed'
  else if Kind = 'REFUTED' then
    Result := 'refuted'
  else
    Result := 'unverified';
end;

function ClaimLineField(const Loc: string): string;
var
  P: Integer;
begin
  P := LastDelimiter(':', Loc);
  if P > 0 then
    Result := Copy(Loc, P + 1, MaxInt)
  else
    Result := '1';
end;

function HeadShaForReport(const Head: string): string;
var
  H: string;
begin
  H := LowerCase(Trim(Head));
  if Length(H) = 40 then
    Exit(H);
  Result := '0000000000000000000000000000000000000000';
end;

function BuildReportCore(const MxRun: TPhasedMatrixRun; const Status: string;
  FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr; const Extras: TPhasedReportExtras): string; forward;

{ the report of a run in which stage 2 did not run (tier0_only); the chronic fields come in Chronic }
procedure WritePhasedReviewReportIfRequested(const Opt: TPhasedOptions; const MxRun: TPhasedMatrixRun;
  const Status: string; FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified,
  FormatErrors: Integer; const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr; const Chronic: TPhasedReportExtras; var TextErr: string);
var
  JsonText, Err: string;
  NoStage2: TPhasedReportExtras;
begin
  if Trim(Opt.JsonOutPath) = '' then
    Exit;
  NoStage2.Stage2Ran := False;
  NoStage2.Skipped := nil;
  NoStage2.Capped := nil;
  NoStage2.Opinions := nil;
  NoStage2.ClaimQs := nil;
  NoStage2.Unanswered := nil;
  NoStage2.ChronicRuns := Chronic.ChronicRuns;
  NoStage2.ChronicReason := Chronic.ChronicReason;
  NoStage2.ChronicHint := Chronic.ChronicHint;
  JsonText := BuildReportCore(MxRun, Status, FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified,
    FormatErrors, All, Verdicts, VerdictProf, VerdictStage, NoStage2);
  if not Stage1WriteReportFile(Opt.JsonOutPath, JsonText, Err) then
    TextErr := TextErr + 'kp-review-phased: --json-out: ' + Err + LineEnding;
end;

{ the report of a run in which stage 2 ran: skipped_by_cap = Length(Extras.Capped) }
procedure WritePhasedStage2Report(const Opt: TPhasedOptions; const MxRun: TPhasedMatrixRun;
  const Status: string; FilesReviewed, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict; const VerdictProf, VerdictStage: TStrArr;
  const Extras: TPhasedReportExtras; var TextErr: string);
var
  JsonText, Err: string;
begin
  if Trim(Opt.JsonOutPath) = '' then
    Exit;
  JsonText := BuildPhasedReviewReportJSONEx(MxRun, Status, FilesReviewed, Confirmed, Refuted, Unverified,
    FormatErrors, All, Verdicts, VerdictProf, VerdictStage, Extras);
  if not Stage1WriteReportFile(Opt.JsonOutPath, JsonText, Err) then
    TextErr := TextErr + 'kp-review-phased: --json-out: ' + Err + LineEnding;
end;

function StrArrJson(const A: TStrArr): TJSONArray;
var
  i: Integer;
begin
  Result := TJSONArray.Create;
  for i := 0 to High(A) do
    Result.Add(KpJsonStr(SanitizeOneLine(A[i], ModelValueMax)));
end;

{ the model fields of a call (Full) or of an opinion }
procedure AddCallModelFields(Item: TJSONObject; const M: TCallModel; Full: Boolean);
begin
  if Full then
    Item.Add('model_requested', KpJsonStr(SanitizeOneLine(M.ModelRequested, ModelValueMax)));
  Item.Add('models_responded', StrArrJson(M.ModelsResponded));
  Item.Add('model_source', KpJsonStr(M.ModelSource));
  Item.Add('model_alias', KpJsonStr(SanitizeOneLine(M.ModelAlias, ModelValueMax)));
  if Full then
  begin
    Item.Add('proxy_join', KpJsonStr(M.ProxyJoin));
    Item.Add('providers_responded', StrArrJson(M.ProvidersResponded));
  end;
end;

{ signals[], unanswered[] (stage 2) and outcome of every written report (5.25) }
procedure AddSignalsAndOutcome(Root: TJSONObject; const MxRun: TPhasedMatrixRun; const Status: string;
  SkippedByCap, Unverified: Integer; const All: TClaims; const Verdicts: array of TVerdict;
  const Extras: TPhasedReportExtras);
var
  Arr, Rs: TJSONArray;
  Item, Ch: TJSONObject;
  i: Integer;
  Kind, St, Why: string;
  Qs: TClaimQuestions;
  O: TOutcome;
  Capped: Integer;

  procedure AddSignal(const Id, Source, Stage, Tool, Rule, F, L, Sev, State, Reason: string);
  begin
    Item := TJSONObject.Create;
    Item.Add('id', KpJsonStr(Id));
    Item.Add('source', KpJsonStr(Source));
    Item.Add('stage', KpJsonStr(SanitizeOneLine(Stage, 64)));
    Item.Add('tool', KpJsonStr(SanitizeOneLine(Tool, ModelValueMax)));
    Item.Add('rule', KpJsonStr(SanitizeOneLine(Rule, ModelValueMax)));
    Item.Add('file', KpJsonStr(F));
    Item.Add('line', KpJsonStr(Copy(L, 1, 64)));
    Item.Add('severity', KpJsonStr(Sev));
    Item.Add('state', KpJsonStr(State));
    if State = 'not_evaluated' then
      Item.Add('reason', KpJsonStr(Reason));
    Arr.Add(Item);
  end;

begin
  Arr := TJSONArray.Create;
  for i := 0 to High(All) do
  begin
    if i <= High(Verdicts) then
      Kind := Verdicts[i].Kind
    else
      Kind := '';
    if i <= High(Extras.ClaimQs) then
      Qs := Extras.ClaimQs[i]
    else
      Qs := nil;
    ClaimSignalState(Kind, Qs, St, Why);
    AddSignal('claim-' + IntToStr(i + 1), 'llm', All[i].Stage, All[i].Profile, '', ClaimFileOf(All[i].Loc),
      ClaimLineField(All[i].Loc), NormalizeReportSeverity(All[i].Severity), St, Why);
  end;
  for i := 0 to High(Extras.Capped) do
    AddSignal('capped-' + IntToStr(i + 1), 'llm', Extras.Capped[i].Claim.Stage, Extras.Capped[i].Claim.Profile, '',
      ClaimFileOf(Extras.Capped[i].Claim.Loc), ClaimLineField(Extras.Capped[i].Claim.Loc),
      NormalizeReportSeverity(Extras.Capped[i].Claim.Severity), 'not_evaluated', 'claim_cap');
  for i := 0 to High(MxRun.ScannerSignals) do
  begin
    AddSignal(MxRun.ScannerSignals[i].Id, 'scanner', MxRun.ScannerSignals[i].Stage, MxRun.ScannerSignals[i].Tool,
      MxRun.ScannerSignals[i].Rule, MxRun.ScannerSignals[i].FilePath, MxRun.ScannerSignals[i].Line,
      MxRun.ScannerSignals[i].Severity, MxRun.ScannerSignals[i].State, MxRun.ScannerSignals[i].Reason);
    { 5.28, contract 5: the tier-0 judges the manifest of the scanners; the state of the signal stays }
    if MxRun.Tier0State <> '' then
      Item.Add('tier0', KpJsonStr(MxRun.Tier0State));
  end;
  Root.Add('signals', Arr as TJSONData);
  if Extras.Stage2Ran then
  begin
    Arr := TJSONArray.Create;
    for i := 0 to High(Extras.Unanswered) do
    begin
      Item := TJSONObject.Create;
      Item.Add('stage', KpJsonStr(SanitizeOneLine(Extras.Unanswered[i].Stage, 64)));
      Item.Add('target', KpJsonStr(Extras.Unanswered[i].Target));
      Item.Add('reason', KpJsonStr(Extras.Unanswered[i].Reason));
      Arr.Add(Item);
    end;
    Root.Add('unanswered', Arr as TJSONData);
    Capped := Length(Extras.Capped);
  end
  else
    Capped := SkippedByCap;
  O := ComputeOutcome(Status, Extras.Unanswered, Unverified, Capped, Extras.Skipped, Length(MxRun.Isolated));
  Stage1AdjustOutcome(O);
  Item := TJSONObject.Create;
  Item.Add('conclusive', O.Conclusive);
  if O.Reason = '' then
    Item.Add('reason', TJSONNull.Create as TJSONData)
  else
    Item.Add('reason', KpJsonStr(O.Reason));
  Rs := TJSONArray.Create;
  for i := 0 to High(O.Reasons) do
    Rs.Add(KpJsonStr(O.Reasons[i]));
  Item.Add('reasons', Rs as TJSONData);
  if (Extras.ChronicRuns >= 2) and (Extras.ChronicReason <> '') then
  begin
    Ch := TJSONObject.Create;
    Ch.Add('runs', Extras.ChronicRuns);
    Ch.Add('reason', KpJsonStr(Extras.ChronicReason));
    Ch.Add('hint', KpJsonStr(Extras.ChronicHint));
    Item.Add('chronic', Ch as TJSONData);
  end;
  if MxRun.Tier0State <> '' then
  begin
    Ch := TJSONObject.Create;
    Ch.Add('state', KpJsonStr(MxRun.Tier0State));
    if MxRun.Tier0Cause <> '' then
      Ch.Add('cause', KpJsonStr(MxRun.Tier0Cause));
    Ch.Add('effect', KpJsonStr(Tier0Effect(MxRun.Tier0State)));
    Item.Add('tier0', Ch as TJSONData);
  end;
  Stage1AddOutcome(Item, Status, O);
  Root.Add('outcome', Item as TJSONData);
end;

{ tiers[], probe, budget and reserve_used of the run in course (5.24); only inside the stage-2 run }
procedure AddPhasedRunFields(Root: TJSONObject);
var
  Arr: TJSONArray;
  Item: TJSONObject;
  Order: TStrArr;
  i, j, c, k, sec: Integer;
  Seen: Boolean;
  BrCls: string;
  Top: TTopCall;
begin
  Order := nil;
  for i := 0 to High(GTierCalls) do
  begin
    Seen := False;
    for j := 0 to High(Order) do
      if Order[j] = GTierCalls[i].Profile then
        Seen := True;
    if not Seen then
    begin
      SetLength(Order, Length(Order) + 1);
      Order[High(Order)] := GTierCalls[i].Profile;
    end;
  end;
  Arr := TJSONArray.Create;
  for j := 0 to High(Order) do
  begin
    c := 0;
    k := 0;
    sec := 0;
    for i := 0 to High(GTierCalls) do
      if GTierCalls[i].Profile = Order[j] then
      begin
        Inc(c);
        if GTierCalls[i].Ok then
          Inc(k);
        Inc(sec, GTierCalls[i].Secs);
      end;
    Item := TJSONObject.Create;
    Item.Add('profile', KpJsonStr(SanitizeOneLine(Order[j], ModelValueMax)));
    Item.Add('calls', c);
    Item.Add('ok', k);
    Item.Add('secs', sec);
    if BreakerIsOpen(Order[j], BrCls) then
    begin
      Item.Add('breaker', KpJsonStr('open'));
      Item.Add('breaker_class', KpJsonStr(BrCls));
    end
    else
      Item.Add('breaker', KpJsonStr('closed'));
    Arr.Add(Item);
  end;
  Root.Add('tiers', Arr as TJSONData);
  if GProbe.Result <> '' then
  begin
    Item := TJSONObject.Create;
    Item.Add('profile', KpJsonStr(SanitizeOneLine(GProbe.Profile, ModelValueMax)));
    Item.Add('result', KpJsonStr(GProbe.Result));
    Item.Add('secs', GProbe.Secs);
    if GProbe.Result = 'failed' then
    begin
      if GProbe.Cls = '' then
        Item.Add('class', KpJsonStr('harness_error'))
      else
        Item.Add('class', KpJsonStr(GProbe.Cls));
    end;
    Root.Add('probe', Item as TJSONData);
  end;
  if GBudgetMs > 0 then
  begin
    Item := TJSONObject.Create;
    Item.Add('deadline_s', GBudgetDeadlineS);
    Item.Add('pct', GBudgetPct);
    Item.Add('budget_s', GBudgetMs div 1000);
    Item.Add('elapsed_s', GRunElapsedS);
    Item.Add('exhausted', GBudgetExhausted);
    { 5.44: the per-call cap; with a budget both caps are at least 1 s }
    Item.Add('call_cap_s', PhasedCallCapS(False));
    Item.Add('probe_cap_s', PhasedCallCapS(True));
    Item.Add('capped_calls', GCappedCalls);
    Item.Add('retried_calls', GRetriedCalls);
    if GPhasedParallel >= 1 then
      Item.Add('parallel', GPhasedParallel);
    { 5.36 contract 10: stage 1 and the LLM apart, when the LLM budget started after stage 1 }
    if PhasedLlmStarted and (GStage1S >= 0) then
    begin
      Item.Add('stage1_s', GStage1S);
      Item.Add('llm_elapsed_s', GLlmElapsedS);
    end;
    { #553: which call spent the budget, only when the budget or the per-call cap cut something }
    Top := PhasedTopCall;
    if Top.Found then
      Item.Add('top_call', TopCallJson(Top) as TJSONData);
    Root.Add('budget', Item as TJSONData);
  end;
  Arr := TJSONArray.Create;
  for i := 0 to High(GReserveUsed) do
    Arr.Add(KpJsonStr(SanitizeOneLine(GReserveUsed[i], ModelValueMax)));
  Root.Add('reserve_used', Arr as TJSONData);
end;

function BuildReportCore(const MxRun: TPhasedMatrixRun; const Status: string;
  FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr; const Extras: TPhasedReportExtras): string;
var
  Root, CountersObj, OpItem: TJSONObject;
  ClaimsArr, TiersArr, OpArr: TJSONArray;
  Item, KpObj: TJSONObject;
  ci, i: Integer;
  TierSet: TStringList;
  PrVal: string;
  Evidence, Refutation: string;
begin
  Root := TJSONObject.Create;
  try
    Root.Add('schema_version', KpJsonStr('1.0'));
    Root.Add('pass_id', KpJsonStr(MxRun.PassID));
    Root.Add('repo', KpJsonStr(LowerCase(Trim(MxRun.Repo))));
    if MxRun.Mode = pmmPr then
      PrVal := MxRun.SubjectRef
    else
      PrVal := '';
    if PrVal <> '' then
      Root.Add('pr', KpJsonStr(PrVal))
    else
      Root.Add('pr', TJSONNull.Create as TJSONData);
    if (MxRun.Mode = pmmBase) and (Trim(MxRun.SubjectRef) <> '') then
      Root.Add('base_ref', KpJsonStr(MxRun.SubjectRef))
    else
      Root.Add('base_ref', TJSONNull.Create as TJSONData);
    Root.Add('head_sha', KpJsonStr(HeadShaForReport(MxRun.HeadSHA)));
    Root.Add('status', KpJsonStr(Status));
    CountersObj := TJSONObject.Create;
    CountersObj.Add('files_reviewed', FilesReviewed);
    CountersObj.Add('claims', Length(All));
    CountersObj.Add('confirmed', Confirmed);
    CountersObj.Add('refuted', Refuted);
    CountersObj.Add('unverified', Unverified);
    { the claims cut by KP_REVIEW_PHASED_MAX_CLAIMS, never the format drops (keen-platypus#464) }
    if Extras.Stage2Ran then
      CountersObj.Add('skipped_by_cap', Length(Extras.Capped))
    else
      CountersObj.Add('skipped_by_cap', SkippedByCap);
    CountersObj.Add('format_errors', FormatErrors);
    { keen-platypus#533: the syntax claims the KP refuted or could not check against the real file }
    CountersObj.Add('redaction_artifacts', CountRedactionArtifacts(Verdicts));
    CountersObj.Add('syntax_false_positives', CountSyntaxFalsePositives(Verdicts));
    CountersObj.Add('syntax_unchecked', CountSyntaxUnchecked(Verdicts));
    Root.Add('counters', CountersObj as TJSONData);
    ClaimsArr := TJSONArray.Create;
    for i := 0 to High(MxRun.Isolated) do
    begin
      Item := TJSONObject.Create;
      Item.Add('path', KpJsonStr(MxRun.Isolated[i].Path));
      Item.Add('reason', KpJsonStr(MxRun.Isolated[i].Reason));
      ClaimsArr.Add(Item);
    end;
    Root.Add('isolated_files', ClaimsArr as TJSONData);
    TierSet := TStringList.Create;
    try
      TierSet.Sorted := True;
      TierSet.Duplicates := dupIgnore;
      for i := 0 to High(VerdictStage) do
        if Trim(VerdictStage[i]) <> '' then
          TierSet.Add(VerdictStage[i]);
      for i := 0 to High(VerdictProf) do
        if Trim(VerdictProf[i]) <> '' then
          TierSet.Add(VerdictProf[i]);
      if Trim(MxRun.Transport) <> '' then
        TierSet.Add(MxRun.Transport);
      TiersArr := TJSONArray.Create;
      for i := 0 to TierSet.Count - 1 do
        TiersArr.Add(KpJsonStr(TierSet[i]));
      Root.Add('tiers_used', TiersArr as TJSONData);
    finally
      TierSet.Free;
    end;
    ClaimsArr := TJSONArray.Create;
    for ci := 0 to High(All) do
    begin
      Item := TJSONObject.Create;
      Item.Add('id', KpJsonStr('claim-' + IntToStr(ci + 1)));
      Item.Add('severity', KpJsonStr(NormalizeReportSeverity(All[ci].Severity)));
      Item.Add('file', KpJsonStr(ClaimFileOf(All[ci].Loc)));
      Item.Add('line', KpJsonStr(ClaimLineField(All[ci].Loc)));
      Item.Add('in_diff', not All[ci].OutOfDiff);
      if ci <= High(Verdicts) then
      begin
        Item.Add('verdict', KpJsonStr(ReportVerdictLabel(Verdicts[ci].Kind)));
        Evidence := '';
        Refutation := '';
        if Verdicts[ci].Kind = 'CONFIRMED' then
          Evidence := Verdicts[ci].Note
        else if Verdicts[ci].Kind = 'REFUTED' then
          if Verdicts[ci].KpCheck <> '' then
          begin
            Evidence := Verdicts[ci].Note;
            Refutation := Verdicts[ci].KpReason;
          end
          else
            Refutation := Verdicts[ci].Note;
        if Verdicts[ci].KpCheck <> '' then
        begin
          KpObj := TJSONObject.Create;
          KpObj.Add('kind', KpJsonStr(Verdicts[ci].KpCheck));
          KpObj.Add('reason', KpJsonStr(Verdicts[ci].KpReason));
          Item.Add('kp_check', KpObj as TJSONData);
        end;
      end
      else
      begin
        Item.Add('verdict', KpJsonStr('unverified'));
        Evidence := '';
        Refutation := '';
      end;
      Item.Add('claim', KpJsonStr(All[ci].Text));
      Item.Add('evidence', KpJsonStr(Evidence));
      Item.Add('refutation', KpJsonStr(Refutation));
      if ci <= High(VerdictStage) then
        Item.Add('tier', KpJsonStr(VerdictStage[ci]))
      else
        Item.Add('tier', KpJsonStr(''));
      if ci <= High(VerdictProf) then
        Item.Add('profile', KpJsonStr(VerdictProf[ci]))
      else
        Item.Add('profile', KpJsonStr(''));
      if Extras.Stage2Ran then
      begin
        OpArr := TJSONArray.Create;
        if ci <= High(Extras.Opinions) then
          for i := 0 to High(Extras.Opinions[ci]) do
          begin
            OpItem := TJSONObject.Create;
            OpItem.Add('stage', KpJsonStr(Extras.Opinions[ci][i].Stage));
            OpItem.Add('profile', KpJsonStr(SanitizeOneLine(Extras.Opinions[ci][i].Profile, ModelValueMax)));
            AddCallModelFields(OpItem, Extras.Opinions[ci][i].Model, False);
            OpItem.Add('kind', KpJsonStr(Extras.Opinions[ci][i].Kind));
            OpItem.Add('note', KpJsonStr(Extras.Opinions[ci][i].Note));
            OpArr.Add(OpItem);
          end;
        Item.Add('opinions', OpArr as TJSONData);
      end;
      ClaimsArr.Add(Item as TJSONData);
    end;
    Root.Add('claims', ClaimsArr as TJSONData);
    if Extras.Stage2Ran then
    begin
      { the files stage 2 left out, a sibling of isolated_files: the pipeline counts any isolated
        file as incomplete coverage, and a lockfile-only PR must still be able to come out clean }
      ClaimsArr := TJSONArray.Create;
      for i := 0 to High(Extras.Skipped) do
      begin
        Item := TJSONObject.Create;
        Item.Add('path', KpJsonStr(Extras.Skipped[i].Path));
        Item.Add('reason', KpJsonStr(Extras.Skipped[i].Reason));
        Item.Add('code', KpJsonStr(Extras.Skipped[i].Code));
        ClaimsArr.Add(Item as TJSONData);
      end;
      Root.Add('skipped_files', ClaimsArr as TJSONData);
      ClaimsArr := TJSONArray.Create;
      for i := 0 to High(Extras.Capped) do
      begin
        Item := TJSONObject.Create;
        Item.Add('severity', KpJsonStr(NormalizeReportSeverity(Extras.Capped[i].Claim.Severity)));
        Item.Add('file', KpJsonStr(ClaimFileOf(Extras.Capped[i].Claim.Loc)));
        Item.Add('line', KpJsonStr(ClaimLineField(Extras.Capped[i].Claim.Loc)));
        Item.Add('claim', KpJsonStr(Extras.Capped[i].Claim.Text));
        Item.Add('cap', KpJsonStr(Extras.Capped[i].Cap));
        if Extras.Capped[i].Cap = 'per_answer' then
        begin
          Item.Add('stage', KpJsonStr(Extras.Capped[i].Stage));
          Item.Add('source_file', KpJsonStr(Extras.Capped[i].SourceFile));
        end;
        ClaimsArr.Add(Item as TJSONData);
      end;
      Root.Add('capped_claims', ClaimsArr as TJSONData);
    end;
    if GCallsOn and (Length(GCalls) > 0) then
    begin
      ClaimsArr := TJSONArray.Create;
      for i := 0 to High(GCalls) do
      begin
        Item := TJSONObject.Create;
        Item.Add('label', KpJsonStr(GCalls[i].LabelText));
        Item.Add('secs', GCalls[i].Secs);
        Item.Add('skill_loaded', GCalls[i].SkillLoaded);
        Item.Add('profile', KpJsonStr(GCalls[i].Profile));
        Item.Add('session_id', KpJsonStr(GCalls[i].SessionId));
        AddCallModelFields(Item, GCalls[i].Model, True);
        Item.Add('usage_source', KpJsonStr(GCalls[i].UsageSource));
        if GCalls[i].UsageSource <> 'none' then
        begin
          Item.Add('prompt_tokens', GCalls[i].PromptTok);
          Item.Add('completion_tokens', GCalls[i].CompTok);
          Item.Add('cached_tokens', GCalls[i].CachedTok);
          Item.Add('total_tokens', GCalls[i].TotalTok);
        end;
        Item.Add('ok', GCalls[i].Ok);
        if GCalls[i].FileCount > 1 then
          Item.Add('files', GCalls[i].FileCount);
        if (not GCalls[i].Ok) and (GCalls[i].Failure <> '') then
          Item.Add('failure', KpJsonStr(GCalls[i].Failure));
        ClaimsArr.Add(Item);
      end;
      Root.Add('calls', ClaimsArr as TJSONData);
    end;
    if GCallsOn then
      AddPhasedRunFields(Root);
    AddSignalsAndOutcome(Root, MxRun, Status, SkippedByCap, Unverified, All, Verdicts, Extras);
    { ASCII only, with \u escapes from the UTF-8 bytes: always valid UTF-8 (keen-platypus#464) }
    Result := KpJsonAsciiText(Root);
  finally
    Root.Free;
  end;
end;

function BuildPhasedReviewReportJSON(const MxRun: TPhasedMatrixRun; const Status: string;
  FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr): string;
var
  NoStage2: TPhasedReportExtras;
begin
  NoStage2.Stage2Ran := False;
  NoStage2.Skipped := nil;
  NoStage2.Capped := nil;
  NoStage2.Opinions := nil;
  NoStage2.ClaimQs := nil;
  NoStage2.Unanswered := nil;
  NoStage2.ChronicRuns := 0;
  NoStage2.ChronicReason := '';
  NoStage2.ChronicHint := '';
  Result := BuildReportCore(MxRun, Status, FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified,
    FormatErrors, All, Verdicts, VerdictProf, VerdictStage, NoStage2);
end;

function BuildPhasedReviewReportJSONEx(const MxRun: TPhasedMatrixRun; const Status: string;
  FilesReviewed, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr; const Extras: TPhasedReportExtras): string;
begin
  Result := BuildReportCore(MxRun, Status, FilesReviewed, 0, Confirmed, Refuted, Unverified,
    FormatErrors, All, Verdicts, VerdictProf, VerdictStage, Extras);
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

procedure MatrixBatchPerFilePromptKeys(const Run: TPhasedMatrixRun; const FileList, DiffBlock, ScanBlock,
  PriorBlock: string; MaxClaims: Integer; out Names, Values: TStrArr);
begin
  if Run.Mode = pmmBase then
  begin
    Names := ['base_ref', 'repo', 'title', 'base_sha', 'head_sha', 'file', 'scanner', 'diff',
      'max_claims', 'prior_claims'];
    Values := [Run.SubjectRef, Run.Repo, Run.Title, Run.BaseSHA, Run.HeadSHA, FileList, ScanBlock,
      DiffBlock, IntToStr(MaxClaims), PriorBlock];
  end
  else
  begin
    Names := ['pr', 'repo', 'title', 'file', 'scanner', 'diff', 'max_claims', 'prior_claims'];
    Values := [Run.SubjectRef, Run.Repo, Run.Title, FileList, ScanBlock, DiffBlock, IntToStr(MaxClaims),
      PriorBlock];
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

end.
