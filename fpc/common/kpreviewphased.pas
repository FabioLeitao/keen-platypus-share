unit kpreviewphased;

{$mode objfpc}{$H+}

{ kp-review-phased: phased PR review where EVERY LLM call goes through the harness
  (keen-platypus#247: one stage = N real harness calls, never a raw HTTP request).

  The harness (kpharnessinvoke: KP_HARNESS_CMD, default zero) owns the connection, the
  credentials and the code-review skill; this unit only builds the question of each
  stage, picks the provider profile per call (ZERO_PROVIDER) and checks the answer.
  It never assembles the harness argv by hand and never pastes the skill text.

  Stages (all local, deterministic, except the two LLM ones):
    1   kp-code-review per changed file            (scanner evidence)
    1.5 tier-0 CLJ                                 (kpreviewtier0)
    2   CANDIDATES: one harness call per changed file, answer = CLAIM lines
    3   VALIDATE:   one harness call per claim, answer = one VERDICT line
                    (separates reasoning from proof, keen-platypus#8)  }

interface

uses
  Classes, SysUtils, kpphasedclaims, kpphasedargs, kpphasedprofiles, kpphaseddiff, kpphasedcheck,
  kpphasedmatrix, kpphasedrunstate, kpphasedusage, kpphasedcall, kpphasedladder, kpphasedoutcome,
  kpphasedreport, kpphasedhistory, kpphasedrun, kpphasedpr, kpphasedissue;

const
  ExitPhasedFail = kpphasedargs.ExitPhasedFail;
  ExitPhasedUsage = kpphasedargs.ExitPhasedUsage;
  GroundingFull = kpphasedargs.GroundingFull;
  GroundingDiffOnly = kpphasedargs.GroundingDiffOnly;
  ResultMarker = kpphasedargs.ResultMarker;

type
  TStrArr = kpphasedclaims.TStrArr;
  TPhasedOptions = kpphasedargs.TPhasedOptions;
  TProfileInfo = kpphasedprofiles.TProfileInfo;
  TProfileList = kpphasedprofiles.TProfileList;
  TFileDiff = kpphaseddiff.TFileDiff;
  TFileDiffs = kpphaseddiff.TFileDiffs;
  THunkRange = kpphaseddiff.THunkRange;
  THunkRanges = kpphaseddiff.THunkRanges;
  TClaim = kpphasedclaims.TClaim;
  TClaims = kpphasedclaims.TClaims;
  TVerdict = kpphasedclaims.TVerdict;
  TLineNos = kpphasedcheck.TLineNos;
  TDurationsMs = kpphasedcheck.TDurationsMs;
  TStage = kpphasedmatrix.TStage;
  TStageList = kpphasedmatrix.TStageList;
  TCallResult = kpphasedcall.TCallResult;
  TSessionPlan = kpphasedmatrix.TSessionPlan;

function PhasedUsage: string;
function ParsePhasedArgs(const Args: array of string): TPhasedOptions;
function IsPositiveInt(const S: string): Boolean;
function IsRepoSlug(const S: string): Boolean;
function SanitizeOneLine(const S: string; MaxLen: Integer): string;
function NormalizeClaimLoc(const Loc: string): string;
function TildeFence(const Values: array of string): string;
function BaseUrlHost(const BaseUrl: string): string;
function HostIsLocal(const Host: string): Boolean;
function ParseProviderProfiles(const JsonText: string): TProfileList;
function ProfileIsExternal(const Name: string; const Profiles: TProfileList): Boolean;
function LadderProfileNames(const Opt: TPhasedOptions; const Profiles: TProfileList;
  out Names: TStrArr; out Err: string): Boolean;
function SplitDiffByFile(const Diff: string): TFileDiffs;
function ParseNewSideHunkRanges(const FileDiff: string): THunkRanges;
function ClaimPrimaryLine(const Loc: string): Integer;
function ClaimLineInDiffHunks(const LineNo: Integer; const Ranges: THunkRanges): Boolean;
function ClaimIsInDiff(const Loc: string; const FileDiff: string): Boolean;
function ClaimIsOutOfDiff(const Loc: string; FileIdx: Integer; const Diffs: TFileDiffs): Boolean;
function DiffFileSkipReason(const Name, Text: string; MaxBytes: Integer): string;
function IsSafeSkillName(const S: string): Boolean;
function IsSafeSessionId(const S: string): Boolean;
function ParseHarnessEvents(const Raw: string; ExitCode: Integer): TCallResult;
function PhasedExecArgs(const PromptFile, Cwd, Model, Effort: string;
  const Sess: TSessionPlan; MaxTurns: Integer; const Tools: string = ''): TStrArr;
function PlanSession(const Mode, LastOwn, ParentFile, NewId: string): TSessionPlan;
procedure ResolveStage(const St: TStage; const LadderNames: TStrArr; const GlobalModel: string;
  GlobalTimeoutS, GlobalTurns: Integer; out Names: TStrArr; out Model: string;
  out TimeoutS, Turns: Integer);
function StageApplies(const St: TStage; const FileName: string; PriorClaims: Integer;
  const Claim: TClaim; PerClaim: Boolean): Boolean;
function ItemStageApplies(const St: TStage; const Paths: TStrArr): Boolean;
function IsOpenPortLine(const Line: string): Boolean;
function CountClaimsFor(const All: TClaims; FileIdx: Integer): Integer;
function PriorClaimsText(const All: TClaims; FileIdx: Integer): string;
function ExpandTemplate(const Tpl: string; const Names, Values: array of string): string;
function LoadSkillBody(const RepoRoot, Skill: string; out Body, Err: string): Boolean;
function BuildStagePrompt(const St: TStage; const Target, SkillBody: string;
  const Names, Values: array of string): string;
function ParseStageMatrix(const JsonText: string; out Stages: TStageList;
  out Err: string): Boolean;
function LoadStageMatrix(const Path: string; out Stages: TStageList;
  out Err: string): Boolean;
function CheckMatrixSubject(const Stages: TStageList; const Subject: string; out Err: string): Boolean;
function ParseClaims(const Text: string; MaxClaims: Integer): TClaims;
function ParseClaimsEx(const Text: string; MaxClaims: Integer; out Dropped: Integer): TClaims;
function ClaimFileOf(const Loc: string): string;
function AnswerSaysNoClaims(const Text: string): Boolean;
function ParseVerdict(const Text: string): TVerdict;
function ModelFamily(const Model, FamilyTable: string): string;
function ActiveProfileName(const Profiles: TProfileList): string;
function ConfirmedContradictsEvidence(const Note, Evidence: string): Boolean;
{ ---- keen-platypus#473 (docs/desenho/5.11.md) ---- }
function NoteDurationsMs(const Note: string): TDurationsMs;
function DurationMissing(const Note, Code: string): Boolean;
function CitedLines(const Note: string): TLineNos;
function CitedLineNo(const Note: string): string;
function ConfirmedContradictsExcerpt(const Note, Excerpt: string; First, Last: Integer): Boolean;
function SelectDifferentFamily(const Confirmer, FamilyTable: string; const Profiles: TProfileList;
  AllowExternal: Boolean; out Chosen, Err: string): Boolean;
function SecondOpinionDecision(const PriorKind, Confirmer, FamilyTable: string;
  const Profiles: TProfileList; AllowExternal: Boolean;
  out Chosen, Kind, Note: string): Boolean;

type
  TLadderAnswer = kpphasedladder.TLadderAnswer;
const
  laAny = kpphasedladder.laAny;
  laVerdict = kpphasedladder.laVerdict;
  laClaims = kpphasedladder.laClaims;

{ laAny accepts any non-empty harness answer. laVerdict and laClaims are the
  format_error contracts: a miss climbs the ladder instead of counting as a review. }
function AnswerMeetsContract(Answer: TLadderAnswer; const Text: string;
  out Why: string; out Dropped: Integer): Boolean;
function RunVerdictLadder(const Names: TStrArr; const Profiles: TProfileList;
  const Cwd, Prompt, SessPrefix: string; TimeoutS, MaxTurns: Integer; Log: TStringList;
  out Res: TCallResult; out UsedProfile: string; var FormatErrors: Integer): Boolean;
{ ---- 5.24 (keen-platypus#498): breaker per profile, round budget, tier-1 probe ---- }
const
  PhasedProbePrompt = kpphasedrun.PhasedProbePrompt;

type
  TBreakerEntry = kpphasedrunstate.TBreakerEntry;
  TBreakerStates = kpphasedrunstate.TBreakerStates;
  TPhasedClockFn = kpphasedrunstate.TPhasedClockFn;
  TTierCall = kpphasedrunstate.TTierCall;
  TTierCalls = kpphasedrunstate.TTierCalls;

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
{ test seams: the clock (nil = GetTickCount64) and a budget armed now, without RunPhased }
procedure SetPhasedClock(Fn: TPhasedClockFn);
procedure SetPhasedBudgetMs(Ms: Int64);
{ clears the breaker, the budget and the tier records (RunPhased does it; tests restore with it) }
procedure ResetPhasedRunState;
function PhasedBreakerStates: TBreakerStates;
function PhasedTierCalls: TTierCalls;
{ the "- tier <perfil>: ..." lines, in the order of each profile's first call }
function FormatTierLines(const Calls: TTierCalls; const Br: TBreakerStates): TStrArr;
{ one question through the ladder on the exec transport, without resetting the run state (tests) }
function RunPhasedLadder(const StageLabel: string; const Names: TStrArr; const Profiles: TProfileList;
  const Cwd, Prompt: string; TimeoutS: Integer; Log: TStringList; out Res: TCallResult;
  out UsedProfile: string): Boolean;
function SeverityRank(const Sev: string): Integer;
function ComparableBody(const Full: string): string;
function CompareBaselineReport(const BaselinePath, NewBody: string;
  out Msg: string): Boolean;

type
  TPhasedMatrixMode = kpphasedmatrix.TPhasedMatrixMode;
const
  pmmPr = kpphasedmatrix.pmmPr;
  pmmBase = kpphasedmatrix.pmmBase;
type
  TSignal = kpphasedoutcome.TSignal;
  TSignals = kpphasedoutcome.TSignals;
  TClaimQuestion = kpphasedoutcome.TClaimQuestion;
  TClaimQuestions = kpphasedoutcome.TClaimQuestions;
  TIsolatedFile = kpphasedreport.TIsolatedFile;
  TIsolatedFiles = kpphasedreport.TIsolatedFiles;
  TPhasedMatrixRun = kpphasedreport.TPhasedMatrixRun;
  TSkippedFile = kpphaseddiff.TSkippedFile;
  TSkippedFiles = kpphaseddiff.TSkippedFiles;
  TCappedClaim = kpphasedclaims.TCappedClaim;
  TCappedClaims = kpphasedclaims.TCappedClaims;
  TSessionUsage = kpphasedusage.TSessionUsage;
  TProxyRow = kpphasedusage.TProxyRow;
  TProxyRows = kpphasedusage.TProxyRows;
  TCallModel = kpphasedusage.TCallModel;
  TCallRecord = kpphasedusage.TCallRecord;
  TCallRecords = kpphasedusage.TCallRecords;
  TUnanswered = kpphasedrunstate.TUnanswered;
  TUnansweredList = kpphasedrunstate.TUnansweredList;
  TOpinion = kpphasedoutcome.TOpinion;
  TOpinions = kpphasedoutcome.TOpinions;
  TPhasedReportExtras = kpphasedreport.TPhasedReportExtras;
  TOutcome = kpphasedoutcome.TOutcome;

function RunPhased(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
function BuildPhasedReviewReportJSON(const MxRun: TPhasedMatrixRun; const Status: string;
  FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr): string;
{ counters.skipped_by_cap is Length(Extras.Capped) when stage 2 ran (keen-platypus#464) }
function BuildPhasedReviewReportJSONEx(const MxRun: TPhasedMatrixRun; const Status: string;
  FilesReviewed, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr; const Extras: TPhasedReportExtras): string;
function DiffFileSkip(const Name, Text: string; MaxBytes: Integer; out Code: string): string;
function PlanStage2Files(const Diffs: TFileDiffs; MaxFiles, MaxFileBytes: Integer): TSkippedFiles;
function ParseClaimsCapped(const Text: string; MaxClaims: Integer; out Dropped: Integer;
  out Excess: TClaims): TClaims;
function PerAnswerCapLine(const StageId, FileName: string; N, MaxClaims: Integer): string;
procedure AddPerAnswerCapped(var Capped: TCappedClaims; const Excess: TClaims;
  const StageId, FileName: string);
procedure DropCappedAlreadyKept(var Capped: TCappedClaims; const All: TClaims);
function ApplyTotalClaimCap(var All: TClaims; MaxClaims: Integer; var Capped: TCappedClaims): string;
{ ---- keen-platypus#465 ---- }
{ KP_HARNESS_SESSION_EVENTS with {session} replaced; False (Why says it, or '' when off) when no path }
function SessionEventsPathFor(const SessionId: string; out Path, Why: string): Boolean;
function SessionEventsSize(const Path: string): Int64;
{ keen-platypus#476 item 4: opens the session store without following a link (O_NOFOLLOW) and checks
  the open descriptor (fstat), so no swap between the check and the open is read }
function OpenRegularNoFollow(const Path: string; out Fd: Longint; out Size: Int64; out Why: string): Boolean;
function ReadSessionUsage(const Path: string; Offset: Int64): TSessionUsage;
{ session tokens replace the transport's, never add to them; returns usage_source }
function MergeCallUsage(const U: TSessionUsage; var Res: TCallResult): string;
function ResolveCallModel(const SessionModels: TStrArr; ProxyConfigured, ProxyMarkOk: Boolean;
  const ProxyResult: string; const ProxyModels, ProxyProviders: TStrArr;
  const StageModel, ProfileModel: string): TCallModel;
function ProxyJoinRows(const Rows: TProxyRows; TStart, TEnd: Double; HaveTokens: Boolean;
  PromptTok, CompTok: Int64; out Models, Providers: TStrArr): string;
function ProxyBaseUrlMatches(const ProfileUrl, ProxyUrl: string): Boolean;
function ProxyConfiguredFor(const ProfileName: string; const Profiles: TProfileList): Boolean;
function ProxyReadMark(const DbPath: string; out MaxId: Int64; out Err: string): Boolean;
function ProxyReadRows(const DbPath, UaPrefix: string; AfterId: Int64; out Rows: TProxyRows;
  out Err: string): Boolean;
procedure SetPhasedFamilyTable(const Table: string);
procedure SetPhasedCliRun(On: Boolean);
function ValidateFamilyTable(const Table: string; out Reason: string): Boolean;
function LoadInstalledFamilyTable(const RepoDir, Argv0: string; out Path, Reason: string): string;
function SelectSecondOpinion(const StageProfile, Confirmer, FamilyTable: string;
  const Profiles: TProfileList; AllowExternal: Boolean; out Chosen, Err: string): Boolean;
function OpinionKindOf(const VerdictKind: string; CallFailed: Boolean): string;
{ ---- keen-platypus#466 ---- }
{ the numbered new-side lines of FileDiff around [FirstLine, LastLine]; '' when the diff shows none }
function ClaimCodeExcerpt(const FileDiff: string; FirstLine, LastLine: Integer): string;
{ "19" or "19-25" after the last ':' of the location, the first line read as ClaimPrimaryLine }
procedure ClaimLineRange(const Loc: string; out First, Last: Integer);
{ the {evidence_note} of the per-claim stages: excerpt and diff of the claim's file }
function ClaimEvidenceNote(const Claim: TClaim; const Diffs: TFileDiffs; DiffOnly: Boolean): string;
{ the note the deterministic check reads: exactly the text of before 5.6 }
function ClaimDetEvidenceNote(const Claim: TClaim; const Diffs: TFileDiffs; DiffOnly: Boolean): string;
{ contract 5 of 5.11: whether the deterministic check turns a CONFIRMED with this note into REFUTED }
function DeterministicCheckOverturns(const Claim: TClaim; const Diffs: TFileDiffs; DiffOnly: Boolean;
  const Scanner, Note: string): Boolean;
procedure MatrixPerClaimPromptKeys(const Run: TPhasedMatrixRun; const Claim: TClaim;
  const EvidenceNote, PriorText: string; out Names, Values: TStrArr);
function FormatIsolatedFiles(const Files: TIsolatedFiles): string;
procedure ArmTrustedReviewConfig(const Repo, Ref: string);
procedure DisarmTrustedReviewConfig;
{ ---- 5.25 (keen-platypus#499): signals, outcome and the autodiagnosis of a chronic inconclusive ---- }
{ the state of a claim's signal from its combined verdict and its per_claim questions (contract 2) }
procedure ClaimSignalState(const VerdictKind: string; const Qs: TClaimQuestions; out State, Reason: string);
{ outcome.conclusive/reason/reasons, in the precedence of contract 3 }
function ComputeOutcome(const Status: string; const Unanswered: TUnansweredList; Unverified, CappedCount: Integer;
  const Skipped: TSkippedFiles; IsolatedCount: Integer): TOutcome;
{ the signals of the classified scanner findings of a review manifest (findings[]) }
function ScannerSignalsFromManifest(const ManifestJSON: string): TSignals;
function DefaultHistoryPath(const XdgStateHome, Home: string): string;
{ the history file of KP_REVIEW_PHASED_HISTORY; '' = off }
function HistoryPathFromEnv: string;
{ 5.27, contract 3: the history path for a platform; outside UNIX the history is off, as with 'off' }
function HistoryPathFor(IsUnix: Boolean; const Setting, XdgStateHome, Home: string): string;
{ the line field of a claim location: the text after its last ':', or 1 }
function ClaimLineField(const Loc: string): string;
{ 5.27 (tests): the elapsed seconds the report of the run shows }
function PhasedRunElapsedS: Int64;
function HistoryLine(const At, Mode, Repo: string; Conclusive: Boolean; const Reason: string): string;
{ appends one line (one write, O_NOFOLLOW, dir 0700, file 0600, rotated past 1 MiB); False + Why on failure }
function AppendHistoryLine(const Path, Line: string; out Why: string): Boolean;
{ the last lines of the history (at most its final 64 KiB) }
function ReadHistoryTail(const Path: string): TStrArr;
{ KP_REVIEW_PHASED_CHRONIC_N: 2..50, anything else 3 }
function ParseChronicN(const S: string): Integer;
{ the last N lines are all valid, not conclusive and for the same reason }
function DetectChronic(const Lines: TStrArr; N: Integer; out Reason: string): Boolean;
function ChronicHint(const Reason: string): string;

implementation

uses
  fpjson, jsonparser, DateUtils, kpcommon, kpreviewtier0, kpsecuretemp, kpsqlitero, kpphasedlog,
  kpphasedrefusal, kpphasedstage1;

procedure DisarmTrustedReviewConfig;
begin
  kpphasedpr.DisarmTrustedReviewConfig;
end;

procedure ArmTrustedReviewConfig(const Repo, Ref: string);
begin
  kpphasedpr.ArmTrustedReviewConfig(Repo, Ref);
end;

function CallFailureClass(const ErrMsg: string; Code: Integer; Clipped: Boolean): string;
begin
  Result := kpphasedrunstate.CallFailureClass(ErrMsg, Code, Clipped);
end;

function FailureClassIsPermanent(const Cls: string): Boolean;
begin
  Result := kpphasedrunstate.FailureClassIsPermanent(Cls);
end;

function ParseBreakerN(const S: string): Integer;
begin
  Result := kpphasedrunstate.ParseBreakerN(S);
end;

function BreakerStep(var E: TBreakerEntry; const Event: string; N: Integer): Boolean;
begin
  Result := kpphasedrunstate.BreakerStep(E, Event, N);
end;

function BudgetMs(const DeadlineS, Pct: string): Int64;
begin
  Result := kpphasedrunstate.BudgetMs(DeadlineS, Pct);
end;

function EffectiveTimeoutS(StageS: Integer; RemainingMs: Int64; out Clipped: Boolean): Integer;
begin
  Result := kpphasedrunstate.EffectiveTimeoutS(StageS, RemainingMs, Clipped);
end;

procedure SetPhasedClock(Fn: TPhasedClockFn);
begin
  kpphasedrunstate.SetPhasedClock(Fn);
end;

procedure SetPhasedBudgetMs(Ms: Int64);
begin
  kpphasedrunstate.SetPhasedBudgetMs(Ms);
end;

procedure ResetPhasedRunState;
begin
  kpphasedrunstate.ResetPhasedRunState;
end;

function PhasedBreakerStates: TBreakerStates;
begin
  Result := kpphasedrunstate.PhasedBreakerStates;
end;

function PhasedTierCalls: TTierCalls;
begin
  Result := kpphasedrunstate.PhasedTierCalls;
end;

function FormatTierLines(const Calls: TTierCalls; const Br: TBreakerStates): TStrArr;
begin
  Result := kpphasedrunstate.FormatTierLines(Calls, Br);
end;

function PhasedUsage: string;
begin
  Result := kpphasedargs.PhasedUsage;
end;

function ParsePhasedArgs(const Args: array of string): TPhasedOptions;
begin
  Result := kpphasedargs.ParsePhasedArgs(Args);
end;

function IsPositiveInt(const S: string): Boolean;
begin
  Result := kpphasedargs.IsPositiveInt(S);
end;

function IsRepoSlug(const S: string): Boolean;
begin
  Result := kpphasedargs.IsRepoSlug(S);
end;

function SanitizeOneLine(const S: string; MaxLen: Integer): string;
begin
  Result := kpphasedclaims.SanitizeOneLine(S, MaxLen);
end;

function NormalizeClaimLoc(const Loc: string): string;
begin
  Result := kpphasedclaims.NormalizeClaimLoc(Loc);
end;

function ClaimFileOf(const Loc: string): string;
begin
  Result := kpphasedclaims.ClaimFileOf(Loc);
end;

function TildeFence(const Values: array of string): string;
begin
  Result := kpphasedclaims.TildeFence(Values);
end;

function BaseUrlHost(const BaseUrl: string): string;
begin
  Result := kpphasedprofiles.BaseUrlHost(BaseUrl);
end;

function HostIsLocal(const Host: string): Boolean;
begin
  Result := kpphasedprofiles.HostIsLocal(Host);
end;

function ParseProviderProfiles(const JsonText: string): TProfileList;
begin
  Result := kpphasedprofiles.ParseProviderProfiles(JsonText);
end;

function ActiveProfileName(const Profiles: TProfileList): string;
begin
  Result := kpphasedprofiles.ActiveProfileName(Profiles);
end;

function ProfileIsExternal(const Name: string; const Profiles: TProfileList): Boolean;
begin
  Result := kpphasedprofiles.ProfileIsExternal(Name, Profiles);
end;

function LadderProfileNames(const Opt: TPhasedOptions; const Profiles: TProfileList;
  out Names: TStrArr; out Err: string): Boolean;
begin
  Result := kpphasedprofiles.LadderProfileNames(Opt, Profiles, Names, Err);
end;

function SplitDiffByFile(const Diff: string): TFileDiffs;
begin
  Result := kpphaseddiff.SplitDiffByFile(Diff);
end;

function ParseNewSideHunkRanges(const FileDiff: string): THunkRanges;
begin
  Result := kpphaseddiff.ParseNewSideHunkRanges(FileDiff);
end;

function ClaimPrimaryLine(const Loc: string): Integer;
begin
  Result := kpphaseddiff.ClaimPrimaryLine(Loc);
end;

function ClaimLineInDiffHunks(const LineNo: Integer; const Ranges: THunkRanges): Boolean;
begin
  Result := kpphaseddiff.ClaimLineInDiffHunks(LineNo, Ranges);
end;

function ClaimIsInDiff(const Loc: string; const FileDiff: string): Boolean;
begin
  Result := kpphaseddiff.ClaimIsInDiff(Loc, FileDiff);
end;

function ClaimIsOutOfDiff(const Loc: string; FileIdx: Integer; const Diffs: TFileDiffs): Boolean;
begin
  Result := kpphaseddiff.ClaimIsOutOfDiff(Loc, FileIdx, Diffs);
end;

function DiffFileSkipReason(const Name, Text: string; MaxBytes: Integer): string;
begin
  Result := kpphaseddiff.DiffFileSkipReason(Name, Text, MaxBytes);
end;

function DiffFileSkip(const Name, Text: string; MaxBytes: Integer; out Code: string): string;
begin
  Result := kpphaseddiff.DiffFileSkip(Name, Text, MaxBytes, Code);
end;

function PlanStage2Files(const Diffs: TFileDiffs; MaxFiles, MaxFileBytes: Integer): TSkippedFiles;
begin
  Result := kpphaseddiff.PlanStage2Files(Diffs, MaxFiles, MaxFileBytes);
end;

function IsSafeSkillName(const S: string): Boolean;
begin
  Result := kpphasedmatrix.IsSafeSkillName(S);
end;

function ExpandTemplate(const Tpl: string; const Names, Values: array of string): string;
begin
  Result := kpphasedmatrix.ExpandTemplate(Tpl, Names, Values);
end;

function LoadSkillBody(const RepoRoot, Skill: string; out Body, Err: string): Boolean;
begin
  Result := kpphasedmatrix.LoadSkillBody(RepoRoot, Skill, Body, Err);
end;

function BuildStagePrompt(const St: TStage; const Target, SkillBody: string;
  const Names, Values: array of string): string;
begin
  Result := kpphasedmatrix.BuildStagePrompt(St, Target, SkillBody, Names, Values);
end;

procedure ResolveStage(const St: TStage; const LadderNames: TStrArr; const GlobalModel: string;
  GlobalTimeoutS, GlobalTurns: Integer; out Names: TStrArr; out Model: string;
  out TimeoutS, Turns: Integer);
begin
  kpphasedmatrix.ResolveStage(St, LadderNames, GlobalModel, GlobalTimeoutS, GlobalTurns, Names, Model, TimeoutS, Turns);
end;

function StageApplies(const St: TStage; const FileName: string; PriorClaims: Integer;
  const Claim: TClaim; PerClaim: Boolean): Boolean;
begin
  Result := kpphasedmatrix.StageApplies(St, FileName, PriorClaims, Claim, PerClaim);
end;

function CountClaimsFor(const All: TClaims; FileIdx: Integer): Integer;
begin
  Result := kpphasedclaims.CountClaimsFor(All, FileIdx);
end;

function PriorClaimsText(const All: TClaims; FileIdx: Integer): string;
begin
  Result := kpphasedclaims.PriorClaimsText(All, FileIdx);
end;

function ParseStageMatrix(const JsonText: string; out Stages: TStageList;
  out Err: string): Boolean;
begin
  Result := kpphasedmatrix.ParseStageMatrix(JsonText, Stages, Err);
end;

function CheckMatrixSubject(const Stages: TStageList; const Subject: string; out Err: string): Boolean;
begin
  Result := kpphasedmatrix.CheckMatrixSubject(Stages, Subject, Err);
end;

function LoadStageMatrix(const Path: string; out Stages: TStageList;
  out Err: string): Boolean;
begin
  Result := kpphasedmatrix.LoadStageMatrix(Path, Stages, Err);
end;

function IsSafeSessionId(const S: string): Boolean;
begin
  Result := kpphasedmatrix.IsSafeSessionId(S);
end;

function PlanSession(const Mode, LastOwn, ParentFile, NewId: string): TSessionPlan;
begin
  Result := kpphasedmatrix.PlanSession(Mode, LastOwn, ParentFile, NewId);
end;

function ParseHarnessEvents(const Raw: string; ExitCode: Integer): TCallResult;
begin
  Result := kpphasedcall.ParseHarnessEvents(Raw, ExitCode);
end;

function SeverityRank(const Sev: string): Integer;
begin
  Result := kpphasedclaims.SeverityRank(Sev);
end;

function ParseClaims(const Text: string; MaxClaims: Integer): TClaims;
begin
  Result := kpphasedclaims.ParseClaims(Text, MaxClaims);
end;

function ParseClaimsEx(const Text: string; MaxClaims: Integer; out Dropped: Integer): TClaims;
begin
  Result := kpphasedclaims.ParseClaimsEx(Text, MaxClaims, Dropped);
end;

function ParseClaimsCapped(const Text: string; MaxClaims: Integer; out Dropped: Integer;
  out Excess: TClaims): TClaims;
begin
  Result := kpphasedclaims.ParseClaimsCapped(Text, MaxClaims, Dropped, Excess);
end;

function AnswerSaysNoClaims(const Text: string): Boolean;
begin
  Result := kpphasedclaims.AnswerSaysNoClaims(Text);
end;

function ModelFamily(const Model, FamilyTable: string): string;
begin
  Result := kpphasedprofiles.ModelFamily(Model, FamilyTable);
end;

function NoteDurationsMs(const Note: string): TDurationsMs;
begin
  Result := kpphasedcheck.NoteDurationsMs(Note);
end;

function CitedLines(const Note: string): TLineNos;
begin
  Result := kpphasedcheck.CitedLines(Note);
end;

function ConfirmedContradictsExcerpt(const Note, Excerpt: string; First, Last: Integer): Boolean;
begin
  Result := kpphasedcheck.ConfirmedContradictsExcerpt(Note, Excerpt, First, Last);
end;

function CitedLineNo(const Note: string): string;
begin
  Result := kpphasedcheck.CitedLineNo(Note);
end;

function DurationMissing(const Note, Code: string): Boolean;
begin
  Result := kpphasedcheck.DurationMissing(Note, Code);
end;

function ConfirmedContradictsEvidence(const Note, Evidence: string): Boolean;
begin
  Result := kpphasedcheck.ConfirmedContradictsEvidence(Note, Evidence);
end;

function SelectDifferentFamily(const Confirmer, FamilyTable: string; const Profiles: TProfileList;
  AllowExternal: Boolean; out Chosen, Err: string): Boolean;
begin
  Result := kpphasedprofiles.SelectDifferentFamily(Confirmer, FamilyTable, Profiles, AllowExternal, Chosen, Err);
end;

function SecondOpinionDecision(const PriorKind, Confirmer, FamilyTable: string;
  const Profiles: TProfileList; AllowExternal: Boolean;
  out Chosen, Kind, Note: string): Boolean;
begin
  Result := kpphasedprofiles.SecondOpinionDecision(PriorKind, Confirmer, FamilyTable, Profiles, AllowExternal, Chosen, Kind, Note);
end;

function ParseVerdict(const Text: string): TVerdict;
begin
  Result := kpphasedclaims.ParseVerdict(Text);
end;

function ComparableBody(const Full: string): string;
begin
  Result := kpphasedreport.ComparableBody(Full);
end;

function CompareBaselineReport(const BaselinePath, NewBody: string; out Msg: string): Boolean;
begin
  Result := kpphasedreport.CompareBaselineReport(BaselinePath, NewBody, Msg);
end;

function PhasedExecArgs(const PromptFile, Cwd, Model, Effort: string;
  const Sess: TSessionPlan; MaxTurns: Integer; const Tools: string = ''): TStrArr;
begin
  Result := kpphasedcall.PhasedExecArgs(PromptFile, Cwd, Model, Effort, Sess, MaxTurns, Tools);
end;

function AnswerMeetsContract(Answer: TLadderAnswer; const Text: string;
  out Why: string; out Dropped: Integer): Boolean;
begin
  Result := kpphasedladder.AnswerMeetsContract(Answer, Text, Why, Dropped);
end;

function RunVerdictLadder(const Names: TStrArr; const Profiles: TProfileList;
  const Cwd, Prompt, SessPrefix: string; TimeoutS, MaxTurns: Integer; Log: TStringList;
  out Res: TCallResult; out UsedProfile: string; var FormatErrors: Integer): Boolean;
begin
  Result := kpphasedladder.RunVerdictLadder(Names, Profiles, Cwd, Prompt, SessPrefix, TimeoutS, MaxTurns, Log, Res, UsedProfile, FormatErrors);
end;

function RunPhasedLadder(const StageLabel: string; const Names: TStrArr; const Profiles: TProfileList;
  const Cwd, Prompt: string; TimeoutS: Integer; Log: TStringList; out Res: TCallResult;
  out UsedProfile: string): Boolean;
begin
  Result := kpphasedladder.RunPhasedLadder(StageLabel, Names, Profiles, Cwd, Prompt, TimeoutS, Log, Res, UsedProfile);
end;

procedure MatrixPerClaimPromptKeys(const Run: TPhasedMatrixRun; const Claim: TClaim;
  const EvidenceNote, PriorText: string; out Names, Values: TStrArr);
begin
  kpphasedrun.MatrixPerClaimPromptKeys(Run, Claim, EvidenceNote, PriorText, Names, Values);
end;

function ItemStageApplies(const St: TStage; const Paths: TStrArr): Boolean;
begin
  Result := kpphasedmatrix.ItemStageApplies(St, Paths);
end;

function IsOpenPortLine(const Line: string): Boolean;
begin
  Result := kpphasedissue.IsOpenPortLine(Line);
end;

function FormatIsolatedFiles(const Files: TIsolatedFiles): string;
begin
  Result := kpphasedrun.FormatIsolatedFiles(Files);
end;

function ClaimLineField(const Loc: string): string;
begin
  Result := kpphasedreport.ClaimLineField(Loc);
end;

function PerAnswerCapLine(const StageId, FileName: string; N, MaxClaims: Integer): string;
begin
  Result := kpphasedclaims.PerAnswerCapLine(StageId, FileName, N, MaxClaims);
end;

procedure AddPerAnswerCapped(var Capped: TCappedClaims; const Excess: TClaims;
  const StageId, FileName: string);
begin
  kpphasedclaims.AddPerAnswerCapped(Capped, Excess, StageId, FileName);
end;

procedure DropCappedAlreadyKept(var Capped: TCappedClaims; const All: TClaims);
begin
  kpphasedclaims.DropCappedAlreadyKept(Capped, All);
end;

function ApplyTotalClaimCap(var All: TClaims; MaxClaims: Integer; var Capped: TCappedClaims): string;
begin
  Result := kpphasedclaims.ApplyTotalClaimCap(All, MaxClaims, Capped);
end;

function SessionEventsPathFor(const SessionId: string; out Path, Why: string): Boolean;
begin
  Result := kpphasedusage.SessionEventsPathFor(SessionId, Path, Why);
end;

function OpenRegularNoFollow(const Path: string; out Fd: Longint; out Size: Int64; out Why: string): Boolean;
begin
  Result := kpphasedusage.OpenRegularNoFollow(Path, Fd, Size, Why);
end;

function SessionEventsSize(const Path: string): Int64;
begin
  Result := kpphasedusage.SessionEventsSize(Path);
end;

function ReadSessionUsage(const Path: string; Offset: Int64): TSessionUsage;
begin
  Result := kpphasedusage.ReadSessionUsage(Path, Offset);
end;

function MergeCallUsage(const U: TSessionUsage; var Res: TCallResult): string;
begin
  Result := kpphasedcall.MergeCallUsage(U, Res);
end;

function ResolveCallModel(const SessionModels: TStrArr; ProxyConfigured, ProxyMarkOk: Boolean;
  const ProxyResult: string; const ProxyModels, ProxyProviders: TStrArr;
  const StageModel, ProfileModel: string): TCallModel;
begin
  Result := kpphasedusage.ResolveCallModel(SessionModels, ProxyConfigured, ProxyMarkOk, ProxyResult, ProxyModels, ProxyProviders, StageModel, ProfileModel);
end;

function ProxyJoinRows(const Rows: TProxyRows; TStart, TEnd: Double; HaveTokens: Boolean;
  PromptTok, CompTok: Int64; out Models, Providers: TStrArr): string;
begin
  Result := kpphasedusage.ProxyJoinRows(Rows, TStart, TEnd, HaveTokens, PromptTok, CompTok, Models, Providers);
end;

function ProxyBaseUrlMatches(const ProfileUrl, ProxyUrl: string): Boolean;
begin
  Result := kpphasedusage.ProxyBaseUrlMatches(ProfileUrl, ProxyUrl);
end;

function ProxyConfiguredFor(const ProfileName: string; const Profiles: TProfileList): Boolean;
begin
  Result := kpphasedusage.ProxyConfiguredFor(ProfileName, Profiles);
end;

function ProxyReadMark(const DbPath: string; out MaxId: Int64; out Err: string): Boolean;
begin
  Result := kpphasedusage.ProxyReadMark(DbPath, MaxId, Err);
end;

function ProxyReadRows(const DbPath, UaPrefix: string; AfterId: Int64; out Rows: TProxyRows;
  out Err: string): Boolean;
begin
  Result := kpphasedusage.ProxyReadRows(DbPath, UaPrefix, AfterId, Rows, Err);
end;

procedure SetPhasedFamilyTable(const Table: string);
begin
  kpphasedprofiles.SetPhasedFamilyTable(Table);
end;

procedure SetPhasedCliRun(On: Boolean);
begin
  kpphasedprofiles.SetPhasedCliRun(On);
end;

function ValidateFamilyTable(const Table: string; out Reason: string): Boolean;
begin
  Result := kpphasedprofiles.ValidateFamilyTable(Table, Reason);
end;

function LoadInstalledFamilyTable(const RepoDir, Argv0: string; out Path, Reason: string): string;
begin
  Result := kpphasedprofiles.LoadInstalledFamilyTable(RepoDir, Argv0, Path, Reason);
end;

function SelectSecondOpinion(const StageProfile, Confirmer, FamilyTable: string;
  const Profiles: TProfileList; AllowExternal: Boolean; out Chosen, Err: string): Boolean;
begin
  Result := kpphasedprofiles.SelectSecondOpinion(StageProfile, Confirmer, FamilyTable, Profiles, AllowExternal, Chosen, Err);
end;

function OpinionKindOf(const VerdictKind: string; CallFailed: Boolean): string;
begin
  Result := kpphasedoutcome.OpinionKindOf(VerdictKind, CallFailed);
end;

function ClaimCodeExcerpt(const FileDiff: string; FirstLine, LastLine: Integer): string;
begin
  Result := kpphaseddiff.ClaimCodeExcerpt(FileDiff, FirstLine, LastLine);
end;

procedure ClaimLineRange(const Loc: string; out First, Last: Integer);
begin
  kpphaseddiff.ClaimLineRange(Loc, First, Last);
end;

function ClaimEvidenceNote(const Claim: TClaim; const Diffs: TFileDiffs; DiffOnly: Boolean): string;
begin
  Result := kpphasedcheck.ClaimEvidenceNote(Claim, Diffs, DiffOnly);
end;

function ClaimDetEvidenceNote(const Claim: TClaim; const Diffs: TFileDiffs; DiffOnly: Boolean): string;
begin
  Result := kpphasedcheck.ClaimDetEvidenceNote(Claim, Diffs, DiffOnly);
end;

function DeterministicCheckOverturns(const Claim: TClaim; const Diffs: TFileDiffs; DiffOnly: Boolean;
  const Scanner, Note: string): Boolean;
begin
  Result := kpphasedcheck.DeterministicCheckOverturns(Claim, Diffs, DiffOnly, Scanner, Note);
end;

function BuildPhasedReviewReportJSON(const MxRun: TPhasedMatrixRun; const Status: string;
  FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr): string;
begin
  Result := kpphasedreport.BuildPhasedReviewReportJSON(MxRun, Status, FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified, FormatErrors, All, Verdicts, VerdictProf, VerdictStage);
end;

function BuildPhasedReviewReportJSONEx(const MxRun: TPhasedMatrixRun; const Status: string;
  FilesReviewed, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr; const Extras: TPhasedReportExtras): string;
begin
  Result := kpphasedreport.BuildPhasedReviewReportJSONEx(MxRun, Status, FilesReviewed, Confirmed, Refuted, Unverified, FormatErrors, All, Verdicts, VerdictProf, VerdictStage, Extras);
end;

procedure ClaimSignalState(const VerdictKind: string; const Qs: TClaimQuestions; out State, Reason: string);
begin
  kpphasedoutcome.ClaimSignalState(VerdictKind, Qs, State, Reason);
end;

function ComputeOutcome(const Status: string; const Unanswered: TUnansweredList; Unverified, CappedCount: Integer;
  const Skipped: TSkippedFiles; IsolatedCount: Integer): TOutcome;
begin
  Result := kpphasedoutcome.ComputeOutcome(Status, Unanswered, Unverified, CappedCount, Skipped, IsolatedCount);
end;

function ScannerSignalsFromManifest(const ManifestJSON: string): TSignals;
begin
  Result := kpphasedoutcome.ScannerSignalsFromManifest(ManifestJSON);
end;

function DefaultHistoryPath(const XdgStateHome, Home: string): string;
begin
  Result := kpphasedhistory.DefaultHistoryPath(XdgStateHome, Home);
end;

function HistoryPathFor(IsUnix: Boolean; const Setting, XdgStateHome, Home: string): string;
begin
  Result := kpphasedhistory.HistoryPathFor(IsUnix, Setting, XdgStateHome, Home);
end;

function PhasedRunElapsedS: Int64;
begin
  Result := kpphasedrunstate.PhasedRunElapsedS;
end;

function HistoryPathFromEnv: string;
begin
  Result := kpphasedhistory.HistoryPathFromEnv;
end;

function HistoryLine(const At, Mode, Repo: string; Conclusive: Boolean; const Reason: string): string;
begin
  Result := kpphasedhistory.HistoryLine(At, Mode, Repo, Conclusive, Reason);
end;

function AppendHistoryLine(const Path, Line: string; out Why: string): Boolean;
begin
  Result := kpphasedhistory.AppendHistoryLine(Path, Line, Why);
end;

function ReadHistoryTail(const Path: string): TStrArr;
begin
  Result := kpphasedhistory.ReadHistoryTail(Path);
end;

function ParseChronicN(const S: string): Integer;
begin
  Result := kpphasedhistory.ParseChronicN(S);
end;

function DetectChronic(const Lines: TStrArr; N: Integer; out Reason: string): Boolean;
begin
  Result := kpphasedhistory.DetectChronic(Lines, N, Reason);
end;

function ChronicHint(const Reason: string): string;
begin
  Result := kpphasedhistory.ChronicHint(Reason);
end;

function RunPhased(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  Flushed: Integer;
  Pre: TPhasedOptions;
  Entry, LogWhy, LogLine: string;
begin
  Flushed := 0;
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := False;
  LogLine := '';
  ResetNoToolsTiers;
  ResetPhasedRunState;
  Stage1Reset;
  StartPhasedBudget;
  GSkillAbort := '';
  SetPhasedFamilyTable('');
  GFamilyTablePath := '';
  GFamilyTableWhy := '';
  SetPhasedCliRun(True);
  Pre := ParsePhasedArgs(Args);
  try
    { the dispatcher says which command was typed; explicit flags win }
    if (not Pre.UsageError) and (Pre.Issue = '') and (Pre.PR = '') and (Pre.Base = '') and
      (KpGetenv('KP_INVOKED_AS') = 'kp-validate-phased') then
      Entry := 'ports'
    else if (not Pre.UsageError) and ((Pre.Issue <> '') or ((Pre.PR = '') and (Pre.Base = '') and
      (KpGetenv('KP_INVOKED_AS') = 'kp-issue-triage'))) then
      Entry := 'issue'
    else if (not Pre.UsageError) and (Pre.Base <> '') then
      Entry := 'base'
    else
      Entry := 'pr';
    { 5.28, contract 1: the caller asked for the log; without it there is no run }
    if not PhasedRunOpenLog(Args, Entry, @PhasedElapsedMs, LogLine, LogWhy) then
    begin
      TextErr := 'kp-review-phased: --log-dir: ' + LogWhy + LineEnding;
      ExitCode := ExitPhasedUsage;
      Exit(False);
    end;
    if (not Pre.UsageError) and (Pre.Issue <> '') and (Pre.PR <> '') then
    begin
      TextErr := LogLine + 'kp-review-phased: --pr e --issue são excludentes' + LineEnding;
      ExitCode := ExitPhasedUsage;
      SetPhasedRefusal(RefUsageError, '--issue');
      Exit(False);
    end;
    if Entry = 'ports' then
      Result := RunPortsCore(Args, Argv0, TextOut, TextErr, ExitCode, Flushed)
    else if Entry = 'issue' then
      Result := RunIssueCore(Args, Argv0, TextOut, TextErr, ExitCode, Flushed)
    else if Entry = 'base' then
      Result := RunBaseCore(Args, Argv0, TextOut, TextErr, ExitCode, Flushed)
    else
      Result := RunPhasedCore(Args, Argv0, TextOut, TextErr, ExitCode, Flushed);
    TextErr := LogLine + Copy(TextErr, Flushed + 1, MaxInt);
  finally
    Stage1PrefixOut(TextOut);
    Stage1Finish;
    PhasedRunFinish(ExitCode, Pre.UsageError, Pre.UsageArg, TextOut, TextErr);
    SetPhasedCliRun(False);
  end;
end;

end.
