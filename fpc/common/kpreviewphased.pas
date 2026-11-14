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
  Classes, SysUtils, kpreviewgrounding;

const
  ExitPhasedFail = 1;
  ExitPhasedUsage = 2;
  GroundingFull = 'full';
  GroundingDiffOnly = 'diff_only';
  ResultMarker = '## Phased result';

type
  TStrArr = array of string;

  TPhasedOptions = record
    Help: Boolean;
    UsageError: Boolean;
    UsageMsg: string;
    PR: string;
    Base: string;     { kp-review-phased pre-PR local diff (--base REF) }
    Repo: string;
    Model: string;
    Provider: string;
    ProviderExplicit: Boolean;
    PassID: string;
    BaselineReport: string;
    AllowExternal: Boolean;
    DiffOnly: Boolean;
    Issue: string;      { kp-issue-triage subject }
    ScanPath: string;
    Target: string;     { kp-validate-phased: the host to recon (positional) }
    Finding: string;    { kp-validate-phased: assess exactly this open-port line, no recon (TUI judge) }
    AnswerOnly: Boolean; { kp-validate-phased: print only the answers, for a caller that shows them }
    ReceiptPath: string; { kp-review-phased --base: optional JSON run receipt (#233) }
    JsonOutPath: string; { machine-readable phased report for TUI (#288) }
  end;

  TProfileInfo = record
    Name: string;
    BaseUrl: string;
    Model: string;
    Active: Boolean;
  end;
  TProfileList = array of TProfileInfo;

  TFileDiff = record
    Name: string;
    Text: string;
  end;
  TFileDiffs = array of TFileDiff;

  THunkRange = record
    Start: Integer;  { new-side hunk start line (c in @@ -a,b +c,d @@) }
    Count: Integer;  { new-side line count d; 0 = no new lines in that hunk }
  end;
  THunkRanges = array of THunkRange;

  TClaim = record
    Loc: string;
    Severity: string;
    Text: string;
    FileIdx: Integer;   { index of the file diff whose stage raised it; -1 unknown }
    OutOfDiff: Boolean; { claim line falls outside every new-side hunk of that file's diff }
  end;
  TClaims = array of TClaim;

  TVerdict = record
    Kind: string;
    Loc: string;
    Note: string;
  end;

  { one row of the question matrix: WHAT is asked, with WHICH skill / model / profile }
  TStage = record
    Id: string;
    Scope: string;      { per_file | per_claim }
    Skill: string;      { slash-skill loaded by the harness ("/code-review"); '' = none }
    Profile: string;    { harness profile for this row; '' = the ladder }
    Model: string;      { -m for this row; '' = --model / harness default }
    Answer: string;     { claims | verdict }
    Effort: string;     { -r for this row (low|medium|high...); '' = harness default }
    ExecProfile: string; { exec transport only: balanced|fast|thorough; '' = omit }
    Session: string;    { new | continue | fork (see PlanSession) }
    MaxTurns: Integer;  { 0 = KP_REVIEW_PHASED_MAX_TURNS }
    TimeoutS: Integer;  { 0 = KP_REVIEW_PHASED_TIMEOUT }
    Prompt: string;     { template with {placeholders}; the skill line is added by code }
    { deterministic conditions ("when"): the row runs only if ALL that are set hold }
    WhenExts: string;      { file extensions, lowercase, comma list (".py,.go") }
    WhenPaths: string;     { substrings of the file path, any of, comma list }
    WhenMinSev: string;    { per_claim: minimum severity of the claim }
    WhenMinPrior: Integer; { per_file: claims already raised on this file by earlier rows }
    WhenClaimHas: string;  { per_claim: substrings of the claim text, any of, comma list }
    RequireDifferentFamily: Boolean; { second opinion: another model family, never the confirmer }
  end;
  TStageList = array of TStage;

  { what one harness call reported (from the -o json event stream) }
  TCallResult = record
    Ok: Boolean;
    Text: string;
    Code: Integer;
    Secs: Integer;
    PromptTok: Integer;
    CachedTok: Integer;
    CompTok: Integer;
    ErrMsg: string;
    SessionId: string;  { session the answer belongs to (the harness's own id) }
    Note: string;       { something the transport could not honor, said out loud }
    UsageKnown: Boolean;
    ToolCount: Integer;
    Denied: string;     { permission requests refused by the read-only policy }
    ConsentDenied: Boolean; { no call was made: every tier was external and not authorized }
  end;

  TSessionPlan = record
    Init: string;
    Resume: string;
    Fork: string;
    Tag: string;
    Title: string;
    ExecProfile: string;
  end;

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
  const Sess: TSessionPlan; MaxTurns: Integer): TStrArr;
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
function SelectDifferentFamily(const Confirmer, FamilyTable: string; const Profiles: TProfileList;
  AllowExternal: Boolean; out Chosen, Err: string): Boolean;
function SecondOpinionDecision(const PriorKind, Confirmer, FamilyTable: string;
  const Profiles: TProfileList; AllowExternal: Boolean;
  out Chosen, Kind, Note: string): Boolean;

type
  TLadderAnswer = (laAny, laVerdict, laClaims);

{ laAny accepts any non-empty harness answer. laVerdict and laClaims are the
  format_error contracts: a miss climbs the ladder instead of counting as a review. }
function AnswerMeetsContract(Answer: TLadderAnswer; const Text: string;
  out Why: string; out Dropped: Integer): Boolean;
function RunVerdictLadder(const Names: TStrArr; const Profiles: TProfileList;
  const Cwd, Prompt, SessPrefix: string; TimeoutS, MaxTurns: Integer; Log: TStringList;
  out Res: TCallResult; out UsedProfile: string; var FormatErrors: Integer): Boolean;
function SeverityRank(const Sev: string): Integer;
function ComparableBody(const Full: string): string;
function CompareBaselineReport(const BaselinePath, NewBody: string;
  out Msg: string): Boolean;

type
  TPhasedMatrixMode = (pmmPr, pmmBase);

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
  end;

function RunPhased(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
function BuildPhasedReviewReportJSON(const MxRun: TPhasedMatrixRun; const Status: string;
  FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr): string;
function FormatIsolatedFiles(const Files: TIsolatedFiles): string;
procedure ArmTrustedReviewConfig(const Repo, Ref: string);
procedure DisarmTrustedReviewConfig;

implementation

uses
  fpjson, jsonparser, DateUtils, kpcommon, kpcodereview, kpharnessinvoke, kpharnessacp,
  kpreviewtier0, kpsecuretemp;

{ Ladder call durations for the optional phased-report `calls` array. Nil outside
  ExecutePhasedMatrixStages, so unit tests that build the JSON omit the field. }
var
  GCallDurations: TStringList;
  { Profiles that already returned "does not support tools" in this run. }
  GNoTools: TStringList;
  { Non-empty when a required skill file could not be embedded. }
  GSkillAbort: string;
  { Private dir holding the ruff config copied from the base ref. }
  GRuffConfigDir: string;
  GReviewConfigDir: string;
  GSecretConfigDir: string;

procedure DisarmTrustedReviewConfig;
begin
  KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_TRUST', '');
  KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_RC', '');
  KpSetEnv('KP_CODE_REVIEW_BANDIT_TRUST', '');
  KpSetEnv('KP_CODE_REVIEW_BANDIT_INI', '');
  KpSetEnv('KP_CODE_REVIEW_SECRET_TRUST', '');
  KpSetEnv('KP_CODE_REVIEW_SECRET_READY', '');
  KpSetEnv('KP_CODE_REVIEW_GITLEAKS_CONFIG', '');
  KpSetEnv('KP_CODE_REVIEW_GITLEAKS_IGNORE', '');
  KpSetEnv('KP_CODE_REVIEW_SEMGREP_EXCLUDES', '');
  KpSetEnv('KP_CODE_REVIEW_SEMGREP_NEGATION', '');
  if GReviewConfigDir <> '' then
  begin
    RemovePrivateTempDir(GReviewConfigDir);
    GReviewConfigDir := '';
  end;
  if GSecretConfigDir <> '' then
  begin
    RemovePrivateTempDir(GSecretConfigDir);
    GSecretConfigDir := '';
  end;
end;

{ Neutral gitleaks files and no semgrep excludes when there is no base ref.
  A hex ref copies the base files. Failure leaves TRUST set and READY unset. }
procedure ArmTrustedSecretConfig(const Repo, Ref: string);
const
  NeutralToml = 'title = "kp-base"' + LineEnding + '[extend]' + LineEnding +
    'useDefault = true' + LineEnding;
var
  Cfg, Ign, Excl, Dir, Err: string;
  Neg: Boolean;
begin
  KpSetEnv('KP_CODE_REVIEW_SECRET_TRUST', '1');
  if Trim(Ref) <> '' then
  begin
    if not MaterializeTrustedSecretConfig(Repo, Ref, Cfg, Ign, Excl, Dir, Neg) then
      Exit;
    GSecretConfigDir := Dir;
    KpSetEnv('KP_CODE_REVIEW_SECRET_READY', '1');
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_CONFIG', Cfg);
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_IGNORE', Ign);
    KpSetEnv('KP_CODE_REVIEW_SEMGREP_EXCLUDES', Excl);
    if Neg then
      KpSetEnv('KP_CODE_REVIEW_SEMGREP_NEGATION', '1');
    Exit;
  end;
  if not MakePrivateTempDir('kp-secret-config-', Dir, Err) then
    Exit;
  Cfg := IncludeTrailingPathDelimiter(Dir) + 'gitleaks.toml';
  Ign := IncludeTrailingPathDelimiter(Dir) + 'gitleaksignore';
  if not WritePrivateFileExclusive(Cfg, NeutralToml, Err) then
  begin
    RemovePrivateTempDir(Dir);
    Exit;
  end;
  if not WritePrivateFileExclusive(Ign, '', Err) then
  begin
    RemovePrivateTempDir(Dir);
    Exit;
  end;
  GSecretConfigDir := Dir;
  KpSetEnv('KP_CODE_REVIEW_SECRET_READY', '1');
  KpSetEnv('KP_CODE_REVIEW_GITLEAKS_CONFIG', Cfg);
  KpSetEnv('KP_CODE_REVIEW_GITLEAKS_IGNORE', Ign);
end;

procedure ArmTrustedReviewConfig(const Repo, Ref: string);
var
  Ini, RC, Dir, Err: string;
begin
  DisarmTrustedReviewConfig;
  KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_TRUST', '1');
  KpSetEnv('KP_CODE_REVIEW_BANDIT_TRUST', '1');
  ArmTrustedSecretConfig(Repo, Ref);
  { Trust stays on even when the ini is not written. RunCodeReview then
    skips bandit instead of letting it read a .bandit in the tree. }
  if Trim(Ref) = '' then
  begin
    if not MakePrivateTempDir('kp-review-config-', Dir, Err) then
      Exit;
    Ini := IncludeTrailingPathDelimiter(Dir) + 'bandit.ini';
    if not WritePrivateFileExclusive(Ini, '[bandit]' + LineEnding, Err) then
    begin
      RemovePrivateTempDir(Dir);
      Exit;
    end;
    GReviewConfigDir := Dir;
    KpSetEnv('KP_CODE_REVIEW_BANDIT_INI', Ini);
    Exit;
  end;
  if not MaterializeTrustedReviewConfig(Repo, Ref, Ini, RC, Dir) then
    Exit;
  GReviewConfigDir := Dir;
  KpSetEnv('KP_CODE_REVIEW_BANDIT_INI', Ini);
  if RC <> '' then
    KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_RC', RC);
end;

procedure DisarmTrustedRuffConfig;
begin
  KpSetEnv('KP_CODE_REVIEW_RUFF_TRUST', '');
  KpSetEnv('KP_CODE_REVIEW_RUFF_CONFIG', '');
  if GRuffConfigDir <> '' then
  begin
    RemovePrivateTempDir(GRuffConfigDir);
    GRuffConfigDir := '';
  end;
end;

procedure ArmTrustedRuffConfig(const Repo, Ref: string);
var
  Path, Dir: string;
begin
  DisarmTrustedRuffConfig;
  KpSetEnv('KP_CODE_REVIEW_RUFF_TRUST', '1');
  if Trim(Ref) = '' then
    Exit;
  if MaterializeTrustedRuffConfig(Repo, Ref, Path, Dir) then
  begin
    GRuffConfigDir := Dir;
    KpSetEnv('KP_CODE_REVIEW_RUFF_CONFIG', Path);
  end;
end;

procedure ResetNoToolsTiers;
begin
  if GNoTools = nil then
    GNoTools := TStringList.Create;
  GNoTools.Clear;
end;

function PhasedUsage: string;
begin
  Result :=
    'uso: kp-review-phased --pr NUMERO --repo OWNER/REPO [--provider ladder|<perfil do harness>] [--allow-external-tier]' +
    LineEnding +
    '     kp-review-phased --base REF [--repo OWNER/REPO] [--allow-external-tier]  (diff REF...HEAD no worktree, sem PR; issue #233)' +
    LineEnding +
    '     kp-issue-triage --issue NUMERO --repo OWNER/REPO [--scan-path PATH]  (mesmo binário; a issue é dado não confiável)' +
    LineEnding +
    '     kp-validate-phased ALVO [--finding LINHA] [--answer-only] [--provider ...] [--allow-external-tier]  (mesmo binário; a saída do recon é dado não confiável)' +
    LineEnding +
    '                       [--model MODELO] [--pass-id ID] [--baseline-report PATH]' + LineEnding +
    '                       [--diff-only] [--receipt PATH] [--json-out PATH]' + LineEnding +
    'KP_REVIEW_ROOT: checkout alvo (obrigatório para PR de outro repositório); origin deve bater com --repo, arquivos da PR presentes e HEAD = head da PR (falha fechada: repo_mismatch / checkout_missing / ref_mismatch). Sem a variável, o root é o diretório de instalação do KP.' +
    LineEnding +
    'Toda chamada de LLM passa pelo harness (KP_HARNESS_CMD); o perfil sai de ZERO_PROVIDER por chamada.' +
    LineEnding +
    'Escada: KP_REVIEW_LADDER_PROFILES=perfil1,perfil2 (vazio = perfil ativo do harness).' + LineEnding;
end;

function ParsePhasedArgs(const Args: array of string): TPhasedOptions;
var
  i: Integer;
  A, V: string;
begin
  Result.Help := False;
  Result.UsageError := False;
  Result.UsageMsg := '';
  Result.PR := '';
  Result.Base := '';
  Result.Repo := '';
  Result.Model := '';
  Result.Provider := 'ladder';
  Result.ProviderExplicit := False;
  Result.PassID := '';
  Result.BaselineReport := '';
  Result.AllowExternal := False;
  Result.DiffOnly := False;
  Result.Issue := '';
  Result.ScanPath := '';
  Result.Target := '';
  Result.Finding := '';
  Result.AnswerOnly := False;
  Result.ReceiptPath := '';
  Result.JsonOutPath := '';
  i := 0;
  while i <= High(Args) do
  begin
    A := Args[i];
    if (A = '--help') or (A = '-h') then
      Result.Help := True
    else if A = '--allow-external-tier' then
      Result.AllowExternal := True
    else if A = '--diff-only' then
      Result.DiffOnly := True
    else if A = '--answer-only' then
      Result.AnswerOnly := True
    else if (A = '--pr') or (A = '--base') or (A = '--issue') or (A = '--scan-path') or (A = '--finding') or
      (A = '--repo') or (A = '--model') or (A = '--provider') or (A = '--pass-id') or (A = '--baseline-report') or
      (A = '--receipt') or (A = '--json-out') then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.UsageMsg := 'kp-review-phased: ' + A + ' exige um valor';
        Exit;
      end;
      V := Args[i + 1];
      if A = '--pr' then
        Result.PR := V
      else if A = '--base' then
        Result.Base := V
      else if A = '--issue' then
        Result.Issue := V
      else if A = '--scan-path' then
        Result.ScanPath := V
      else if A = '--finding' then
        Result.Finding := V
      else if A = '--repo' then
        Result.Repo := V
      else if A = '--model' then
        Result.Model := V
      else if A = '--provider' then
      begin
        Result.Provider := V;
        Result.ProviderExplicit := True;
      end
      else if A = '--pass-id' then
        Result.PassID := V
      else if A = '--receipt' then
        Result.ReceiptPath := V
      else if A = '--json-out' then
        Result.JsonOutPath := V
      else
        Result.BaselineReport := V;
      Inc(i);
    end
    else if (A <> '') and (A[1] <> '-') and (Result.Target = '') then
      Result.Target := A
    else
    begin
      Result.UsageError := True;
      Result.UsageMsg := 'kp-review-phased: opção desconhecida: ' + A;
      Exit;
    end;
    Inc(i);
  end;
  if (not Result.UsageError) and (not Result.Help) then
  begin
    if (Result.Base <> '') and (Result.PR <> '') then
    begin
      Result.UsageError := True;
      Result.UsageMsg := 'kp-review-phased: --base e --pr são excludentes';
    end
    else if (Result.Base <> '') and (Result.Issue <> '') then
    begin
      Result.UsageError := True;
      Result.UsageMsg := 'kp-review-phased: --base e --issue são excludentes';
    end;
  end;
end;

function IsPositiveInt(const S: string): Boolean;
var
  i: Integer;
begin
  Result := (S <> '') and (S[1] in ['1'..'9']);
  if not Result then
    Exit;
  for i := 2 to Length(S) do
    if not (S[i] in ['0'..'9']) then
      Exit(False);
end;

{ OWNER/REPO exactly as GitHub allows it: one slash, both parts non-empty, only letters, digits, '.', '_' and '-'.
  The value is concatenated into the API path repos/<repo>/pulls/<n>/files, so nothing that could rewrite that path
  (a second slash, '..', '?', '#', a space) may pass. Existence is not checked here: the first gh call does that. }
function IsRepoSlug(const S: string): Boolean;
var
  i, Slash: Integer;
  RepoPart: string;
begin
  Result := False;
  Slash := Pos('/', S);
  if (Slash < 2) or (Slash = Length(S)) then
    Exit;
  RepoPart := Copy(S, Slash + 1, Length(S));
  if (Pos('/', RepoPart) > 0) or (RepoPart = '.') or (RepoPart = '..') then
    Exit;
  if S[1] in ['-', '.'] then
    Exit;
  for i := 1 to Length(S) do
    if (S[i] <> '/') and not (S[i] in ['A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-']) then
      Exit;
  Result := True;
end;

{ Text written by a third party (a PR or issue title) goes into the instruction part of a prompt: one line,
  no control characters, no double quote (the templates quote it), and a length cap that never cuts a
  UTF-8 sequence in half. }
function SanitizeOneLine(const S: string; MaxLen: Integer): string;
var
  i, k, n, need: Integer;
  b: Byte;
  C: Char;
  LastSpace: Boolean;
begin
  Result := '';
  LastSpace := True;
  for i := 1 to Length(S) do
  begin
    C := S[i];
    if (C < ' ') or (C = #127) or (C = ' ') then
    begin
      if not LastSpace then
        Result := Result + ' ';
      LastSpace := True;
    end
    else
    begin
      if C = '"' then
        C := '''';
      Result := Result + C;
      LastSpace := False;
    end;
  end;
  Result := Trim(Result);
  if (MaxLen > 0) and (Length(Result) > MaxLen) then
  begin
    Result := Copy(Result, 1, MaxLen);
    { drop a UTF-8 sequence the cut left incomplete: find its lead byte and count the bytes that follow it }
    k := Length(Result);
    n := 0;
    while (k > 0) and ((Ord(Result[k]) and $C0) = $80) and (n < 3) do
    begin
      Dec(k);
      Inc(n);
    end;
    if k > 0 then
    begin
      b := Ord(Result[k]);
      if b >= $F0 then
        need := 3
      else if b >= $E0 then
        need := 2
      else if b >= $C0 then
        need := 1
      else
        need := 0;
      if (need > 0) and (n < need) then
        SetLength(Result, k - 1);
    end;
  end;
end;

{ A claim location is produced by a model that has read untrusted text, and it reaches the skill line and the prompts of the
  next passes. It keeps its shape file:line (or file:first-last) and nothing rides on the line part; anything else is not a
  location and the claim is dropped (empty result). }
function NormalizeClaimLoc(const Loc: string): string;
var
  P, i, j: Integer;
  FileName, Rest: string;
begin
  Result := '';
  P := 0;
  for i := Length(Loc) downto 1 do
    if Loc[i] = ':' then
    begin
      P := i;
      Break;
    end;
  if P < 2 then
    Exit;
  FileName := Trim(Copy(Loc, 1, P - 1));
  Rest := Trim(Copy(Loc, P + 1, Length(Loc)));
  i := 1;
  while (i <= Length(Rest)) and (Rest[i] in ['0'..'9']) do
    Inc(i);
  { a line number has at most nine digits: a longer run is not a location }
  if (i = 1) or (i > 10) or (FileName = '') then
    Exit;
  Result := FileName + ':' + Copy(Rest, 1, i - 1);
  if (i < Length(Rest)) and (Rest[i] = '-') and (Rest[i + 1] in ['0'..'9']) then
  begin
    j := i + 1;
    while (j <= Length(Rest)) and (Rest[j] in ['0'..'9']) do
      Inc(j);
    if j - i - 1 > 9 then
      Exit('');
    Result := Result + '-' + Copy(Rest, i + 1, j - i - 1);
  end;
end;

{ The file of a claim location: everything before the LAST colon, the same split NormalizeClaimLoc makes. }
function ClaimFileOf(const Loc: string): string;
var
  i: Integer;
begin
  Result := '';
  for i := Length(Loc) downto 1 do
    if Loc[i] = ':' then
      Exit(Trim(Copy(Loc, 1, i - 1)));
end;

{ The fence that wraps untrusted text in a prompt: at least four tildes and always longer than the longest run of
  tildes in any value, so no line of the wrapped text can close it early. Templates write it as {fence}. }
function TildeFence(const Values: array of string): string;
var
  i, j, Run, Best: Integer;
begin
  Best := 3;
  for i := 0 to High(Values) do
  begin
    Run := 0;
    for j := 1 to Length(Values[i]) do
      if Values[i][j] = '~' then
      begin
        Inc(Run);
        if Run > Best then
          Best := Run;
      end
      else
        Run := 0;
  end;
  Result := StringOfChar('~', Best + 1);
end;

function BaseUrlHost(const BaseUrl: string): string;
var
  S: string;
  P: Integer;
begin
  S := Trim(BaseUrl);
  P := Pos('://', S);
  if P > 0 then
    S := Copy(S, P + 3, MaxInt);
  P := Pos('/', S);
  if P > 0 then
    S := Copy(S, 1, P - 1);
  P := Pos('@', S);
  if P > 0 then
    S := Copy(S, P + 1, MaxInt);
  if (S <> '') and (S[1] = '[') then
  begin
    P := Pos(']', S);
    if P > 0 then
      Exit(Copy(S, 2, P - 2));
  end;
  P := Pos(':', S);
  if P > 0 then
    S := Copy(S, 1, P - 1);
  Result := LowerCase(S);
end;

function HostIsLocal(const Host: string): Boolean;
var
  H, Extra: string;
  Parts: TStringList;
  A, B, i: Integer;
begin
  H := LowerCase(Trim(Host));
  Result := False;
  if H = '' then
    Exit;
  if (H = 'localhost') or (H = '::1') then
    Exit(True);
  if (Length(H) > 6) and (Copy(H, Length(H) - 5, 6) = '.local') then
    Exit(True);
  if (Length(H) > 4) and (Copy(H, Length(H) - 3, 4) = '.lan') then
    Exit(True);
  if (Length(H) > 8) and (Copy(H, Length(H) - 7, 8) = '.homelan') then
    Exit(True);
  Extra := ',' + LowerCase(KpGetenv('KP_REVIEW_LOCAL_HOSTS')) + ',';
  if Pos(',' + H + ',', StringReplace(Extra, ' ', '', [rfReplaceAll])) > 0 then
    Exit(True);
  Parts := TStringList.Create;
  try
    Parts.Delimiter := '.';
    Parts.StrictDelimiter := True;
    Parts.DelimitedText := H;
    if Parts.Count <> 4 then
      Exit;
    for i := 0 to 3 do
      if (Parts[i] = '') or (StrToIntDef(Parts[i], -1) < 0) or (StrToIntDef(Parts[i], 256) > 255) then
        Exit;
    A := StrToInt(Parts[0]);
    B := StrToInt(Parts[1]);
    Result := (A = 127) or (A = 10) or ((A = 192) and (B = 168)) or
      ((A = 172) and (B >= 16) and (B <= 31));
  finally
    Parts.Free;
  end;
end;

function ParseProviderProfiles(const JsonText: string): TProfileList;
var
  Start: Integer;
  Data: TJSONData;
  Arr: TJSONArray;
  Item: TJSONObject;
  i: Integer;
begin
  SetLength(Result, 0);
  Start := Pos('{', JsonText);
  if Start = 0 then
    Exit;
  Data := nil;
  try
    try
      Data := GetJSON(Copy(JsonText, Start, MaxInt));
    except
      Exit;
    end;
    if not (Data is TJSONObject) then
      Exit;
    Arr := TJSONObject(Data).Find('providers', jtArray) as TJSONArray;
    if Arr = nil then
      Exit;
    for i := 0 to Arr.Count - 1 do
    begin
      if not (Arr.Items[i] is TJSONObject) then
        Continue;
      Item := TJSONObject(Arr.Items[i]);
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)].Name := Item.Get('name', '');
      Result[High(Result)].BaseUrl := Item.Get('baseUrl', '');
      Result[High(Result)].Model := Item.Get('model', '');
      Result[High(Result)].Active := Item.Get('active', False);
    end;
  finally
    Data.Free;
  end;
end;

function FindProfile(const Name: string; const Profiles: TProfileList): Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to High(Profiles) do
    if (Name = '') and Profiles[i].Active then
      Exit(i)
    else if (Name <> '') and (Profiles[i].Name = Name) then
      Exit(i);
end;

function ActiveProfileName(const Profiles: TProfileList): string;
var
  Idx: Integer;
begin
  Idx := FindProfile('', Profiles);
  if Idx < 0 then
    Result := ''
  else
    Result := Profiles[Idx].Name;
end;

function ProfileIsExternal(const Name: string; const Profiles: TProfileList): Boolean;
var
  Idx: Integer;
begin
  { fail closed: a profile the harness did not report is treated as external }
  Idx := FindProfile(Name, Profiles);
  if Idx < 0 then
    Exit(True);
  Result := not HostIsLocal(BaseUrlHost(Profiles[Idx].BaseUrl));
end;

function LadderProfileNames(const Opt: TPhasedOptions; const Profiles: TProfileList;
  out Names: TStrArr; out Err: string): Boolean;
var
  Env, Tok: string;
  SL: TStringList;
  i: Integer;
begin
  SetLength(Names, 0);
  Err := '';
  Result := False;
  if Opt.Provider <> 'ladder' then
  begin
    if (Length(Profiles) > 0) and (FindProfile(Opt.Provider, Profiles) < 0) then
    begin
      Err := 'kp-review-phased: provider desconhecido: ' + Opt.Provider +
        ' (use ladder ou um perfil de "providers list" do harness)';
      Exit;
    end;
    SetLength(Names, 1);
    Names[0] := Opt.Provider;
    Exit(True);
  end;
  Env := Trim(KpGetenv('KP_REVIEW_LADDER_PROFILES'));
  if Env = '' then
  begin
    SetLength(Names, 1);
    Names[0] := '';
    Exit(True);
  end;
  SL := TStringList.Create;
  try
    SL.Delimiter := ',';
    SL.StrictDelimiter := True;
    SL.DelimitedText := StringReplace(Env, ' ', ',', [rfReplaceAll]);
    for i := 0 to SL.Count - 1 do
    begin
      Tok := Trim(SL[i]);
      if Tok = '' then
        Continue;
      if (Length(Profiles) > 0) and (FindProfile(Tok, Profiles) < 0) then
      begin
        Err := 'kp-review-phased: perfil da escada desconhecido: ' + Tok;
        Exit;
      end;
      SetLength(Names, Length(Names) + 1);
      Names[High(Names)] := Tok;
    end;
  finally
    SL.Free;
  end;
  if Length(Names) = 0 then
  begin
    SetLength(Names, 1);
    Names[0] := '';
  end;
  Result := True;
end;

function SplitDiffByFile(const Diff: string): TFileDiffs;
var
  SL: TStringList;
  i, P: Integer;
  Line, Cur, Name: string;
  Have: Boolean;

  procedure Flush;
  begin
    if not Have then
      Exit;
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)].Name := Name;
    Result[High(Result)].Text := Cur;
  end;

begin
  SetLength(Result, 0);
  SL := TStringList.Create;
  try
    SL.Text := Diff;
    Have := False;
    Cur := '';
    Name := '';
    for i := 0 to SL.Count - 1 do
    begin
      Line := SL[i];
      if Copy(Line, 1, 11) = 'diff --git ' then
      begin
        Flush;
        Have := True;
        Cur := '';
        P := Pos(' b/', Line);
        while (P > 0) and (Pos(' b/', Copy(Line, P + 1, MaxInt)) > 0) do
          P := P + Pos(' b/', Copy(Line, P + 1, MaxInt));
        if P > 0 then
          Name := Copy(Line, P + 3, MaxInt)
        else
          Name := Trim(Copy(Line, 12, MaxInt));
      end;
      if Have then
        Cur := Cur + Line + LineEnding;
    end;
    Flush;
  finally
    SL.Free;
  end;
end;

procedure ParsePlusHunkSide(const Line: string; out Start, Count: Integer);
var
  i, P, C, D: Integer;
begin
  Start := 0;
  Count := 0;
  P := Pos('+', Line);
  if (P = 0) or (Copy(Line, 1, 2) <> '@@') then
    Exit;
  i := P + 1;
  while (i <= Length(Line)) and (Line[i] = ' ') do
    Inc(i);
  C := 0;
  while (i <= Length(Line)) and (Line[i] in ['0'..'9']) do
  begin
    C := C * 10 + (Ord(Line[i]) - Ord('0'));
    Inc(i);
  end;
  if C < 1 then
    Exit;
  D := 1;
  if (i <= Length(Line)) and (Line[i] = ',') then
  begin
    Inc(i);
    D := 0;
    while (i <= Length(Line)) and (Line[i] in ['0'..'9']) do
    begin
      D := D * 10 + (Ord(Line[i]) - Ord('0'));
      Inc(i);
    end;
  end;
  Start := C;
  Count := D;
end;

function ParseNewSideHunkRanges(const FileDiff: string): THunkRanges;
var
  SL: TStringList;
  i, Start, Count: Integer;
begin
  SetLength(Result, 0);
  SL := TStringList.Create;
  try
    SL.Text := FileDiff;
    for i := 0 to SL.Count - 1 do
    begin
      ParsePlusHunkSide(SL[i], Start, Count);
      if Start < 1 then
        Continue;
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)].Start := Start;
      Result[High(Result)].Count := Count;
    end;
  finally
    SL.Free;
  end;
end;

function ClaimPrimaryLine(const Loc: string): Integer;
var
  P, i, Code, N: Integer;
  Rest: string;
begin
  Result := 0;
  P := 0;
  for i := Length(Loc) downto 1 do
    if Loc[i] = ':' then
    begin
      P := i;
      Break;
    end;
  if P < 2 then
    Exit;
  Rest := Trim(Copy(Loc, P + 1, MaxInt));
  i := 1;
  while (i <= Length(Rest)) and (Rest[i] in ['0'..'9']) do
    Inc(i);
  if i = 1 then
    Exit;
  Val(Copy(Rest, 1, i - 1), N, Code);
  if (Code <> 0) or (N < 1) then
    Exit;
  Result := N;
end;

function ClaimLineInDiffHunks(const LineNo: Integer; const Ranges: THunkRanges): Boolean;
var
  i, EndLine: Integer;
begin
  Result := False;
  if LineNo < 1 then
    Exit;
  for i := 0 to High(Ranges) do
  begin
    if Ranges[i].Count < 1 then
      Continue;
    EndLine := Ranges[i].Start + Ranges[i].Count - 1;
    if (LineNo >= Ranges[i].Start) and (LineNo <= EndLine) then
      Exit(True);
  end;
end;

function ClaimIsInDiff(const Loc: string; const FileDiff: string): Boolean;
var
  LineNo: Integer;
  Ranges: THunkRanges;
begin
  LineNo := ClaimPrimaryLine(Loc);
  if LineNo < 1 then
    Exit(False);
  Ranges := ParseNewSideHunkRanges(FileDiff);
  Result := ClaimLineInDiffHunks(LineNo, Ranges);
end;

function FindDiffByFileName(const Name: string; const Diffs: TFileDiffs): Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to High(Diffs) do
    if Diffs[i].Name = Name then
      Exit(i);
end;

function ClaimIsOutOfDiff(const Loc: string; FileIdx: Integer; const Diffs: TFileDiffs): Boolean;
var
  Cited: string;
  Di: Integer;
begin
  Cited := ClaimFileOf(Loc);
  if Cited = '' then
  begin
    if (FileIdx >= 0) and (FileIdx <= High(Diffs)) then
      Result := not ClaimIsInDiff(Loc, Diffs[FileIdx].Text)
    else
      Result := False;
    Exit;
  end;
  Di := FindDiffByFileName(Cited, Diffs);
  if Di < 0 then
    Exit(True);
  Result := not ClaimIsInDiff(Loc, Diffs[Di].Text);
end;

function ClaimOutOfDiffSuffix(const C: TClaim): string;
begin
  if C.OutOfDiff then
    Result := ' [fora do diff — pré-existente]'
  else
    Result := '';
end;

function EndsWithText(const S, Suffix: string): Boolean;
begin
  Result := (Length(S) >= Length(Suffix)) and
    SameText(Copy(S, Length(S) - Length(Suffix) + 1, Length(Suffix)), Suffix);
end;

function DiffFileSkipReason(const Name, Text: string; MaxBytes: Integer): string;
var
  Base: string;
begin
  Result := '';
  Base := ExtractFileName(StringReplace(Name, '/', DirectorySeparator, [rfReplaceAll]));
  if EndsWithText(Base, '.lock') or SameText(Base, 'package-lock.json') or
    SameText(Base, 'pnpm-lock.yaml') or SameText(Base, 'go.sum') or
    EndsWithText(Base, '.min.js') or EndsWithText(Base, '.min.css') then
    Exit('lockfile ou artefato gerado');
  if Pos('Binary files ', Text) > 0 then
    Exit('arquivo binário');
  if (MaxBytes > 0) and (Length(Text) > MaxBytes) then
    Exit('diff grande demais (' + IntToStr(Length(Text)) + ' bytes > ' + IntToStr(MaxBytes) + ')');
end;

function IsSafeSkillName(const S: string): Boolean;
var
  i: Integer;
begin
  Result := S <> '';
  for i := 1 to Length(S) do
    if not (S[i] in ['a'..'z', '0'..'9', '-', '_']) then
      Exit(False);
end;

{ single pass: a value is never re-scanned, so text inside a diff or a claim that looks
  like {claim_text} cannot inject or expand anything }
function ExpandTemplate(const Tpl: string; const Names, Values: array of string): string;
var
  i, j, k: Integer;
  Key: string;
  Found: Boolean;
begin
  Result := '';
  i := 1;
  while i <= Length(Tpl) do
  begin
    if Tpl[i] = '{' then
    begin
      j := i + 1;
      while (j <= Length(Tpl)) and (Tpl[j] in ['a'..'z', '_']) do
        Inc(j);
      if (j <= Length(Tpl)) and (Tpl[j] = '}') and (j > i + 1) then
      begin
        Key := Copy(Tpl, i + 1, j - i - 1);
        Found := False;
        for k := 0 to High(Names) do
          if Names[k] = Key then
          begin
            Result := Result + Values[k];
            Found := True;
            Break;
          end;
        if Found then
        begin
          i := j + 1;
          Continue;
        end;
      end;
    end;
    Result := Result + Tpl[i];
    Inc(i);
  end;
end;

function LoadSkillBody(const RepoRoot, Skill: string; out Body, Err: string): Boolean;
const
  MaxSkillBytes = 65536;
var
  Path: string;
  SL: TStringList;
begin
  Body := '';
  Err := '';
  if not IsSafeSkillName(Skill) then
  begin
    Err := 'skill exigida ausente ou com nome inseguro';
    Exit(False);
  end;
  Path := IncludeTrailingPathDelimiter(RepoRoot) + 'skills' + DirectorySeparator + Skill +
    DirectorySeparator + 'SKILL.md';
  if not FileExists(Path) then
  begin
    Err := 'skill exigida ausente: ' + Skill;
    Exit(False);
  end;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Body := SL.Text;
  finally
    SL.Free;
  end;
  if Length(Body) > MaxSkillBytes then
  begin
    Body := '';
    Err := 'skill exigida grande demais: ' + Skill;
    Exit(False);
  end;
  if Trim(Body) = '' then
  begin
    Err := 'skill exigida vazia: ' + Skill;
    Exit(False);
  end;
  Body := StringReplace(Body, '</skill-body>', '</skill-body-escaped>', [rfReplaceAll]);
  Result := True;
end;

function BuildStagePrompt(const St: TStage; const Target, SkillBody: string;
  const Names, Values: array of string): string;
begin
  { ACP and exec do not expand /<skill>. The body is the activation, and it is
    not optional (keen-platypus#389). }
  Result := '/' + St.Skill + ' ' + Target + LineEnding + LineEnding +
    '<skill-body>' + LineEnding + SkillBody + LineEnding + '</skill-body>' + LineEnding + LineEnding;
  { {fence} is replaced BEFORE the untrusted values are expanded, so the single-pass rule of ExpandTemplate holds }
  Result := Result + ExpandTemplate(StringReplace(St.Prompt, '{fence}', TildeFence(Values), [rfReplaceAll]), Names, Values);
end;

function PromptForStage(const St: TStage; const Target: string;
  const Names, Values: array of string; out Prompt, Err: string): Boolean;
var
  Body: string;
begin
  Prompt := '';
  if GSkillAbort <> '' then
  begin
    Err := GSkillAbort;
    Exit(False);
  end;
  if not LoadSkillBody(ResolveRepoRoot(ParamStr(0)), St.Skill, Body, Err) then
  begin
    GSkillAbort := Err;
    Exit(False);
  end;
  Prompt := BuildStagePrompt(St, Target, Body, Names, Values);
  Result := True;
end;

function WhenList(Obj: TJSONObject; const Key: string): string;
var
  D: TJSONData;
  A: TJSONArray;
  i: Integer;
begin
  Result := '';
  D := Obj.Find(Key);
  if D = nil then
    Exit;
  if D.JSONType = jtString then
    Exit(D.AsString);
  if D.JSONType = jtArray then
  begin
    A := TJSONArray(D);
    for i := 0 to A.Count - 1 do
    begin
      if i > 0 then
        Result := Result + ',';
      Result := Result + A.Items[i].AsString;
    end;
  end;
end;

function ListHasSubstr(const List, Hay: string): Boolean;
var
  SL: TStringList;
  i: Integer;
  T: string;
begin
  Result := False;
  SL := TStringList.Create;
  try
    SL.Delimiter := ',';
    SL.StrictDelimiter := True;
    SL.DelimitedText := List;
    for i := 0 to SL.Count - 1 do
    begin
      T := Trim(SL[i]);
      if (T <> '') and (Pos(T, LowerCase(Hay)) > 0) then
        Exit(True);
    end;
  finally
    SL.Free;
  end;
end;

function ListHasExact(const List, Item: string): Boolean;
var
  SL: TStringList;
  i: Integer;
begin
  Result := False;
  SL := TStringList.Create;
  try
    SL.Delimiter := ',';
    SL.StrictDelimiter := True;
    SL.DelimitedText := List;
    for i := 0 to SL.Count - 1 do
      if (Trim(SL[i]) <> '') and (Trim(SL[i]) = Item) then
        Exit(True);
  finally
    SL.Free;
  end;
end;

{ Per-row settings win over the run-wide ones: profile, model, timeout, turns. }
procedure ResolveStage(const St: TStage; const LadderNames: TStrArr; const GlobalModel: string;
  GlobalTimeoutS, GlobalTurns: Integer; out Names: TStrArr; out Model: string;
  out TimeoutS, Turns: Integer);
begin
  if St.Profile <> '' then
  begin
    SetLength(Names, 1);
    Names[0] := St.Profile;
  end
  else
    Names := LadderNames;
  Model := St.Model;
  if Model = '' then
    Model := GlobalModel;
  TimeoutS := St.TimeoutS;
  if TimeoutS <= 0 then
    TimeoutS := GlobalTimeoutS;
  Turns := St.MaxTurns;
  if Turns <= 0 then
    Turns := GlobalTurns;
end;

{ Deterministic gate of a matrix row: no model decides whether a question is asked. }
function StageApplies(const St: TStage; const FileName: string; PriorClaims: Integer;
  const Claim: TClaim; PerClaim: Boolean): Boolean;
begin
  Result := False;
  if (St.WhenExts <> '') and
    not ListHasExact(St.WhenExts, LowerCase(ExtractFileExt(StringReplace(FileName, '/', DirectorySeparator, [rfReplaceAll])))) then
    Exit;
  if (St.WhenPaths <> '') and not ListHasSubstr(St.WhenPaths, FileName) then
    Exit;
  if PerClaim then
  begin
    if (St.WhenMinSev <> '') and (SeverityRank(Claim.Severity) < SeverityRank(St.WhenMinSev)) then
      Exit;
    if (St.WhenClaimHas <> '') and not ListHasSubstr(St.WhenClaimHas, Claim.Text) then
      Exit;
  end
  else if (St.WhenMinPrior > 0) and (PriorClaims < St.WhenMinPrior) then
    Exit;
  Result := True;
end;

function HasClaim(const All: TClaims; const C: TClaim): Boolean;
var
  k: Integer;
begin
  Result := False;
  for k := 0 to High(All) do
    if (All[k].FileIdx = C.FileIdx) and (All[k].Loc = C.Loc) and (All[k].Text = C.Text) then
      Exit(True);
end;

function CountClaimsFor(const All: TClaims; FileIdx: Integer): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(All) do
    if All[i].FileIdx = FileIdx then
      Inc(Result);
end;

{ what earlier rows raised on this file, fed to the next question }
function PriorClaimsText(const All: TClaims; FileIdx: Integer): string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(All) do
    if All[i].FileIdx = FileIdx then
      Result := Result + 'CLAIM|' + All[i].Loc + '|' + All[i].Severity + '|' + All[i].Text + LineEnding;
  if Result = '' then
    Result := '(nothing raised so far)' + LineEnding;
end;

function ParseStageMatrix(const JsonText: string; out Stages: TStageList;
  out Err: string): Boolean;
var
  Data: TJSONData;
  Arr: TJSONArray;
  Item, WhenObj: TJSONObject;
  i: Integer;
  St: TStage;
begin
  SetLength(Stages, 0);
  Err := '';
  Result := False;
  Data := nil;
  try
    try
      Data := GetJSON(JsonText);
    except
      on E: Exception do
      begin
        Err := 'matriz de perguntas: JSON inválido: ' + E.Message;
        Exit;
      end;
    end;
    if not (Data is TJSONObject) then
    begin
      Err := 'matriz de perguntas: esperado um objeto JSON';
      Exit;
    end;
    Arr := TJSONObject(Data).Find('stages', jtArray) as TJSONArray;
    if (Arr = nil) or (Arr.Count = 0) then
    begin
      Err := 'matriz de perguntas: "stages" ausente ou vazio';
      Exit;
    end;
    for i := 0 to Arr.Count - 1 do
    begin
      if not (Arr.Items[i] is TJSONObject) then
      begin
        Err := 'matriz de perguntas: stages[' + IntToStr(i) + '] não é objeto';
        Exit;
      end;
      Item := TJSONObject(Arr.Items[i]);
      St.Id := Item.Get('id', '');
      St.Scope := Item.Get('scope', '');
      St.Skill := Item.Get('skill', '');
      St.Profile := Item.Get('profile', '');
      St.Model := Item.Get('model', '');
      St.Answer := Item.Get('answer', '');
      St.Effort := Item.Get('effort', '');
      St.ExecProfile := Item.Get('exec_profile', '');
      St.Session := Item.Get('session', 'new');
      St.MaxTurns := Item.Get('max_turns', 0);
      St.TimeoutS := Item.Get('timeout_s', 0);
      St.Prompt := Item.Get('prompt', '');
      St.WhenExts := '';
      St.WhenPaths := '';
      St.WhenMinSev := '';
      St.WhenMinPrior := 0;
      St.WhenClaimHas := '';
      St.RequireDifferentFamily := Item.Get('require_different_family', False);
      WhenObj := Item.Find('when', jtObject) as TJSONObject;
      if WhenObj <> nil then
      begin
        St.WhenExts := LowerCase(WhenList(WhenObj, 'file_ext'));
        St.WhenPaths := LowerCase(WhenList(WhenObj, 'path_contains'));
        St.WhenMinSev := UpperCase(WhenObj.Get('min_severity', ''));
        St.WhenMinPrior := WhenObj.Get('min_prior_claims', 0);
        St.WhenClaimHas := LowerCase(WhenList(WhenObj, 'claim_text_contains'));
      end;
      if (St.ExecProfile <> '') and (St.ExecProfile <> 'balanced') and
        (St.ExecProfile <> 'fast') and (St.ExecProfile <> 'thorough') then
      begin
        Err := 'matriz de perguntas: stages[' + IntToStr(i) + '] exec_profile inválido';
        Exit;
      end;
      if St.Id = '' then
      begin
        Err := 'matriz de perguntas: stages[' + IntToStr(i) + '] sem "id"';
        Exit;
      end;
      if (St.Scope <> 'per_file') and (St.Scope <> 'per_claim') and (St.Scope <> 'per_item') and
        (St.Scope <> 'per_finding') then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": scope deve ser per_file, per_claim, per_item ou per_finding';
        Exit;
      end;
      if ((St.Scope = 'per_file') and (St.Answer <> 'claims')) or
        ((St.Scope = 'per_claim') and (St.Answer <> 'verdict')) or
        ((St.Scope = 'per_item') and (St.Answer <> 'report')) or
        ((St.Scope = 'per_finding') and (St.Answer <> 'report')) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": per_file responde "claims", per_claim "verdict", per_item e per_finding "report"';
        Exit;
      end;
      if (St.WhenMinSev <> '') and (SeverityRank(St.WhenMinSev) = 0) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": when.min_severity inválido';
        Exit;
      end;
      if St.WhenMinPrior < 0 then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": when.min_prior_claims negativo';
        Exit;
      end;
      if (St.Scope = 'per_file') and ((St.WhenMinSev <> '') or (St.WhenClaimHas <> '')) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": min_severity e claim_text_contains só valem em per_claim';
        Exit;
      end;
      if (St.Scope = 'per_item') and ((St.WhenMinSev <> '') or (St.WhenClaimHas <> '') or (St.WhenMinPrior > 0)) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": per_item só aceita file_ext e path_contains no when';
        Exit;
      end;
      if (St.Scope = 'per_finding') and ((St.WhenMinSev <> '') or (St.WhenMinPrior > 0) or
        (St.WhenExts <> '') or (St.WhenPaths <> '')) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": per_finding só aceita claim_text_contains no when (o texto do achado)';
        Exit;
      end;
      if (St.Scope = 'per_claim') and (St.WhenMinPrior > 0) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": min_prior_claims só vale em per_file';
        Exit;
      end;
      if (St.Session <> 'new') and (St.Session <> 'continue') and (St.Session <> 'fork') then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": session deve ser new, continue ou fork';
        Exit;
      end;
      if (St.Effort <> '') and not IsSafeSkillName(St.Effort) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": effort inválido';
        Exit;
      end;
      if Trim(St.Skill) = '' then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": skill exigida ausente';
        Exit;
      end;
      if not IsSafeSkillName(St.Skill) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": nome de skill inválido';
        Exit;
      end;
      if Trim(St.Prompt) = '' then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": prompt vazio';
        Exit;
      end;
      SetLength(Stages, Length(Stages) + 1);
      Stages[High(Stages)] := St;
    end;
    Result := True;
  finally
    Data.Free;
  end;
end;

{ a matrix belongs to one subject: pr rows are per_file and per_claim, issue rows are per_item }
function CheckMatrixSubject(const Stages: TStageList; const Subject: string; out Err: string): Boolean;
var
  i: Integer;
  Want: string;
begin
  Err := '';
  Result := True;
  for i := 0 to High(Stages) do
  begin
    if Subject = 'issue' then
      Want := 'per_item'
    else if Subject = 'ports' then
      Want := 'per_finding'
    else
      Want := '';
    if ((Want <> '') and (Stages[i].Scope <> Want)) or
      (((Subject = 'pr') or (Subject = 'base')) and
      ((Stages[i].Scope = 'per_item') or (Stages[i].Scope = 'per_finding'))) then
    begin
      Err := 'matriz de perguntas: a linha "' + Stages[i].Id + '" (scope ' + Stages[i].Scope +
        ') não pertence ao assunto ' + Subject + ' (KP_REVIEW_MATRIX aponta para a matriz de outro assunto?)';
      Exit(False);
    end;
  end;
end;

function LoadStageMatrix(const Path: string; out Stages: TStageList;
  out Err: string): Boolean;
var
  SL: TStringList;
begin
  SetLength(Stages, 0);
  if not FileExists(Path) then
  begin
    Err := 'matriz de perguntas não encontrada: ' + Path + ' (KP_REVIEW_MATRIX ou templates/kp-review-phased/pr.json)';
    Exit(False);
  end;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Result := ParseStageMatrix(SL.Text, Stages, Err);
  finally
    SL.Free;
  end;
end;

function IsSafeSessionId(const S: string): Boolean;
var
  i: Integer;
begin
  Result := (S <> '') and (Length(S) <= 80);
  for i := 1 to Length(S) do
    if not (S[i] in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_']) then
      Exit(False);
end;

{ Session policy of one question (harness flags --init-session-id / --resume / --fork):
    new      fresh session
    continue resume this unit's own previous session (prefix stays warm on the server);
             with none yet, branch from the parent when there is one, else start fresh
    fork     branch from the parent session: inherits its context, isolated from it }
function PlanSession(const Mode, LastOwn, ParentFile, NewId: string): TSessionPlan;
begin
  Result.Init := '';
  Result.Resume := '';
  Result.Fork := '';
  Result.Tag := '';
  Result.Title := '';
  Result.ExecProfile := '';
  if (Mode = 'continue') and (LastOwn <> '') then
    Result.Resume := LastOwn
  else if ((Mode = 'fork') or (Mode = 'continue')) and (ParentFile <> '') then
  begin
    Result.Fork := ParentFile;
    Result.Init := NewId;
  end
  else
    Result.Init := NewId;
end;

{ The harness event stream is JSONL. -o json uses prompt_tokens and done.exit_code.
  -o stream-json (schema 2) uses promptTokens and run_end.exitCode. The answer is the
  final text, never the raw stream. Session events.jsonl uses type provider_usage
  and nests the same counters under payload. }
procedure AddHarnessUsage(const Line: TJSONObject; var R: TCallResult);
var
  Src: TJSONObject;
  Payload: TJSONData;
begin
  R.UsageKnown := True;
  Src := Line;
  Payload := Line.Find('payload');
  if (Line.Get('type', '') = 'provider_usage') and (Payload is TJSONObject) then
    Src := TJSONObject(Payload);
  if Src.IndexOfName('prompt_tokens') >= 0 then
    Inc(R.PromptTok, Src.Get('prompt_tokens', 0))
  else
    Inc(R.PromptTok, Src.Get('promptTokens', 0));
  if Src.IndexOfName('cached_input_tokens') >= 0 then
    Inc(R.CachedTok, Src.Get('cached_input_tokens', 0))
  else
    Inc(R.CachedTok, Src.Get('cachedInputTokens', 0));
  if Src.IndexOfName('completion_tokens') >= 0 then
    Inc(R.CompTok, Src.Get('completion_tokens', 0))
  else
    Inc(R.CompTok, Src.Get('completionTokens', 0));
end;

function ParseHarnessEvents(const Raw: string; ExitCode: Integer): TCallResult;
var
  SL: TStringList;
  i: Integer;
  Data: TJSONData;
  Obj: TJSONObject;
  T, Deltas: string;
  HaveFinal: Boolean;
begin
  Result.Ok := False;
  Result.Text := '';
  Result.Code := ExitCode;
  Result.Secs := 0;
  Result.PromptTok := 0;
  Result.CachedTok := 0;
  Result.CompTok := 0;
  Result.ErrMsg := '';
  Result.SessionId := '';
  Result.Note := '';
  Result.UsageKnown := False;
  Result.ToolCount := 0;
  Result.Denied := '';
  Result.ConsentDenied := False;
  Deltas := '';
  HaveFinal := False;
  SL := TStringList.Create;
  try
    SL.Text := Raw;
    for i := 0 to SL.Count - 1 do
    begin
      if (Trim(SL[i]) = '') or (Trim(SL[i])[1] <> '{') then
        Continue;
      Data := nil;
      try
        try
          Data := GetJSON(Trim(SL[i]));
        except
          Continue;
        end;
        if not (Data is TJSONObject) then
          Continue;
        Obj := TJSONObject(Data);
        T := Obj.Get('type', '');
        if T = 'final' then
        begin
          Result.Text := Obj.Get('text', '');
          HaveFinal := True;
        end
        else if T = 'text' then
          Deltas := Deltas + Obj.Get('delta', '')
        else if (T = 'usage') or (T = 'provider_usage') then
          AddHarnessUsage(Obj, Result)
        else if (T = 'error') and (Result.ErrMsg = '') then
          Result.ErrMsg := Obj.Get('message', '')
        else if T = 'done' then
          Result.Code := Obj.Get('exit_code', ExitCode)
        else if T = 'run_end' then
          Result.Code := Obj.Get('exitCode', ExitCode);
      finally
        Data.Free;
      end;
    end;
  finally
    SL.Free;
  end;
  if not HaveFinal then
    Result.Text := Deltas;
  Result.Ok := (Result.Code = 0) and (Trim(Result.Text) <> '');
end;

function SeverityRank(const Sev: string): Integer;
begin
  if Sev = 'CRITICAL' then
    Result := 4
  else if Sev = 'HIGH' then
    Result := 3
  else if Sev = 'MEDIUM' then
    Result := 2
  else if Sev = 'LOW' then
    Result := 1
  else
    Result := 0;
end;

function StripLead(const S: string): string;
var
  i: Integer;
begin
  i := 1;
  while (i <= Length(S)) and (S[i] in [' ', #9, '`', '*', '-', '>', '_']) do
    Inc(i);
  Result := Copy(S, i, MaxInt);
end;

function StripTrail(const S: string): string;
var
  n: Integer;
begin
  n := Length(S);
  while (n > 0) and (S[n] in [' ', #9, '`', '*', '.', '_']) do
    Dec(n);
  Result := Copy(S, 1, n);
end;

function SplitPipes(const Line: string; MaxParts: Integer): TStrArr;
var
  Rest: string;
  P: Integer;
begin
  SetLength(Result, 0);
  Rest := Line;
  while True do
  begin
    P := Pos('|', Rest);
    if (P = 0) or (Length(Result) = MaxParts - 1) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Rest;
      Break;
    end;
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Copy(Rest, 1, P - 1);
    Rest := Copy(Rest, P + 1, MaxInt);
  end;
end;

function ParseClaims(const Text: string; MaxClaims: Integer): TClaims;
var
  Dropped: Integer;
begin
  Result := ParseClaimsEx(Text, MaxClaims, Dropped);
end;

function ParseClaimsEx(const Text: string; MaxClaims: Integer; out Dropped: Integer): TClaims;
var
  SL: TStringList;
  i, j, P: Integer;
  Line: string;
  Parts: TStrArr;
  Loc, Sev, Body: string;
  Dup: Boolean;
begin
  SetLength(Result, 0);
  Dropped := 0;
  SL := TStringList.Create;
  try
    SL.Text := Text;
    for i := 0 to SL.Count - 1 do
    begin
      { the marker may follow prose on the same line: agent message chunks are concatenated }
      Line := Trim(SL[i]);
      P := Pos('CLAIM|', Line);
      if P = 0 then
        Continue;
      Parts := SplitPipes(Copy(Line, P + 6, MaxInt), 3);
      if Length(Parts) < 3 then
        Continue;
      Loc := Trim(Parts[0]);
      Sev := UpperCase(Trim(Parts[1]));
      Body := Trim(Parts[2]);
      { a placeholder echoed from the prompt ("<file>:<line>") is not a claim, and is not counted }
      if ((Loc <> '') and (Loc[1] = '<')) or ((Body <> '') and (Body[1] = '<')) then
        Continue;
      { a real claim without a location or a body is not silently lost either: the caller reports it }
      if (Loc = '') or (Pos(':', Loc) = 0) or (Body = '') then
      begin
        Inc(Dropped);
        Continue;
      end;
      Loc := NormalizeClaimLoc(Loc);
      if Loc = '' then
      begin
        { a claim the model formatted badly is not silently lost: the caller reports how many were dropped }
        Inc(Dropped);
        Continue;
      end;
      if SeverityRank(Sev) = 0 then
        Sev := 'MEDIUM';
      Dup := False;
      for j := 0 to High(Result) do
        if (Result[j].Loc = Loc) and (Result[j].Text = Body) then
          Dup := True;
      if Dup then
        Continue;
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)].Loc := Loc;
      Result[High(Result)].Severity := Sev;
      Result[High(Result)].Text := Body;
      Result[High(Result)].FileIdx := -1;
      if (MaxClaims > 0) and (Length(Result) >= MaxClaims) then
        Break;
    end;
  finally
    SL.Free;
  end;
end;

function AnswerSaysNoClaims(const Text: string): Boolean;
var
  SL: TStringList;
  i, P: Integer;
  Line: string;
begin
  Result := False;
  SL := TStringList.Create;
  try
    SL.Text := Text;
    for i := 0 to SL.Count - 1 do
    begin
      Line := StripTrail(Trim(SL[i]));
      P := Length(Line) - Length('NO_CLAIMS');
      if (P >= 0) and (Copy(Line, P + 1, MaxInt) = 'NO_CLAIMS') and
        ((P = 0) or not (Line[P] in ['A'..'Z', 'a'..'z', '0'..'9', '_'])) then
        Exit(True);
    end;
  finally
    SL.Free;
  end;
end;

function LineVerdict(const Line: string; out Kind, Loc, Note: string): Boolean;
var
  P: Integer;
  Body, Head: string;
  Parts: TStrArr;
begin
  Result := False;
  Kind := '';
  Loc := '';
  Note := '';
  P := Pos('VERDICT|', Line);
  Head := UpperCase(Line);
  if P > 0 then
    Body := Copy(Line, P + Length('VERDICT|'), MaxInt)
  else if (Copy(Head, 1, 10) = 'CONFIRMED|') or (Copy(Head, 1, 8) = 'REFUTED|') or
    (Copy(Head, 1, 13) = 'UNVERIFIABLE|') then
    Body := Line
  else
    Exit;
  Parts := SplitPipes(Body, 3);
  if Length(Parts) < 3 then
    Exit;
  Kind := UpperCase(Trim(Parts[0]));
  if (Kind <> 'CONFIRMED') and (Kind <> 'REFUTED') and (Kind <> 'UNVERIFIABLE') then
    Exit;
  Loc := Trim(Parts[1]);
  Note := Trim(Parts[2]);
  Result := True;
end;

function NormalizeModelTag(const Model: string): string;
var
  S: string;
  P: Integer;
begin
  S := LowerCase(Trim(Model));
  P := Pos('/', S);
  while P > 0 do
  begin
    Delete(S, 1, P);
    P := Pos('/', S);
  end;
  P := Pos(':', S);
  if P > 0 then
    S := Copy(S, 1, P - 1);
  Result := S;
end;

function AliasAtTokenStart(const Model, Alias: string): Boolean;
var
  i, n, a: Integer;

  function Boundary(C: Char): Boolean;
  begin
    Result := C in ['-', '_', ':', '/', '.'];
  end;

begin
  Result := False;
  n := Length(Model);
  a := Length(Alias);
  if (a = 0) or (a > n) then
    Exit;
  for i := 1 to n - a + 1 do
  begin
    if Copy(Model, i, a) <> Alias then
      Continue;
    if (i > 1) and not Boundary(Model[i - 1]) then
      Continue;
    Exit(True);
  end;
end;

{ FamilyTable is the versioned JSON. No match is an empty family: unknown is
  not a different family. The longest alias that starts a token wins. }
function ModelFamily(const Model, FamilyTable: string): string;
var
  Data: TJSONData;
  Root, Fam: TJSONObject;
  Fams, Match: TJSONArray;
  S, Alias, BestId: string;
  i, j, BestLen: Integer;
begin
  Result := '';
  BestId := '';
  BestLen := 0;
  S := NormalizeModelTag(Model);
  if (S = '') or (Trim(FamilyTable) = '') then
    Exit;
  Data := nil;
  try
    try
      Data := GetJSON(FamilyTable);
    except
      Exit;
    end;
    if not (Data is TJSONObject) then
      Exit;
    Root := TJSONObject(Data);
    Fams := Root.Find('families', jtArray) as TJSONArray;
    if Fams = nil then
      Exit;
    for i := 0 to Fams.Count - 1 do
    begin
      if not (Fams.Items[i] is TJSONObject) then
        Continue;
      Fam := TJSONObject(Fams.Items[i]);
      Match := Fam.Find('match', jtArray) as TJSONArray;
      if Match = nil then
        Continue;
      for j := 0 to Match.Count - 1 do
      begin
        Alias := LowerCase(Trim(Match.Items[j].AsString));
        if (Alias <> '') and AliasAtTokenStart(S, Alias) and (Length(Alias) > BestLen) then
        begin
          BestLen := Length(Alias);
          BestId := Fam.Get('id', '');
        end;
      end;
    end;
    Result := BestId;
  finally
    Data.Free;
  end;
end;

function EvidenceCodeForLine(const Evidence, LineNo: string; out Code: string): Boolean;
var
  SL: TStringList;
  i: Integer;
  Line, Rest: string;
begin
  Result := False;
  Code := '';
  if LineNo = '' then
    Exit;
  SL := TStringList.Create;
  try
    SL.Text := Evidence;
    for i := 0 to SL.Count - 1 do
    begin
      Line := TrimLeft(SL[i]);
      if Copy(Line, 1, Length(LineNo)) <> LineNo then
        Continue;
      Rest := Copy(Line, Length(LineNo) + 1, MaxInt);
      if (Rest <> '') and (Rest[1] in ['0'..'9']) then
        Continue;
      while (Rest <> '') and (Rest[1] in [' ', #9, '|', ':', '>', '-']) do
        Delete(Rest, 1, 1);
      if Copy(Rest, 1, 3) = #$E2#$86#$92 then
        Delete(Rest, 1, 3);
      while (Rest <> '') and (Rest[1] in [' ', #9]) do
        Delete(Rest, 1, 1);
      Code := Trim(Rest);
      Exit(True);
    end;
  finally
    SL.Free;
  end;
end;

function CitedLineNo(const Note: string): string;
var
  S: string;
  P, i: Integer;
begin
  Result := '';
  S := LowerCase(Note);
  P := Pos('line ', S);
  if P = 0 then
    Exit;
  i := P + 5;
  while (i <= Length(S)) and (S[i] in ['0'..'9']) do
  begin
    Result := Result + S[i];
    Inc(i);
  end;
end;

function DurationMissing(const Note, Code: string): Boolean;
var
  S, Tok: string;
  i: Integer;
  InNum: Boolean;
begin
  Result := False;
  S := LowerCase(Note);
  Tok := '';
  InNum := False;
  for i := 1 to Length(S) + 1 do
  begin
    if (i <= Length(S)) and (S[i] in ['0'..'9']) then
    begin
      Tok := Tok + S[i];
      InNum := True;
    end
    else
    begin
      if InNum and (i <= Length(S)) and (S[i] = 's') and (Tok <> '') then
        if Pos(Tok + 's', LowerCase(Code)) = 0 then
          Exit(True);
      Tok := '';
      InNum := False;
    end;
  end;
end;

function ConfirmedContradictsEvidence(const Note, Evidence: string): Boolean;
var
  LineNo, Code: string;
begin
  Result := False;
  LineNo := CitedLineNo(Note);
  if LineNo = '' then
    Exit;
  if not EvidenceCodeForLine(Evidence, LineNo, Code) then
    Exit;
  if (Code = '') or (Code = '}') or (Code = '{') then
    Exit(True);
  Result := DurationMissing(Note, Code);
end;

function SelectDifferentFamily(const Confirmer, FamilyTable: string; const Profiles: TProfileList;
  AllowExternal: Boolean; out Chosen, Err: string): Boolean;
var
  CIdx, i: Integer;
  CFam, Fam: string;
  SawExternal: Boolean;
begin
  Chosen := '';
  Err := '';
  Result := False;
  SawExternal := False;
  CIdx := FindProfile(Confirmer, Profiles);
  if (CIdx < 0) or (ModelFamily(Profiles[CIdx].Model, FamilyTable) = '') then
  begin
    Err := 'família do confirmador desconhecida';
    Exit;
  end;
  CFam := ModelFamily(Profiles[CIdx].Model, FamilyTable);
  if AllowExternal then
    for i := 0 to High(Profiles) do
    begin
      if Profiles[i].Name = Confirmer then
        Continue;
      if not ProfileIsExternal(Profiles[i].Name, Profiles) then
        Continue;
      Fam := ModelFamily(Profiles[i].Model, FamilyTable);
      if (Fam <> '') and (Fam <> CFam) then
      begin
        Chosen := Profiles[i].Name;
        Exit(True);
      end;
    end;
  for i := 0 to High(Profiles) do
  begin
    if Profiles[i].Name = Confirmer then
      Continue;
    Fam := ModelFamily(Profiles[i].Model, FamilyTable);
    if (Fam = '') or (Fam = CFam) then
      Continue;
    if ProfileIsExternal(Profiles[i].Name, Profiles) then
    begin
      SawExternal := True;
      Continue;
    end;
    Chosen := Profiles[i].Name;
    Exit(True);
  end;
  if SawExternal then
    Err := 'egress externo não autorizado'
  else
    Err := 'mesma família';
end;

{ Run is true only when a different known family was chosen. A claim that was
  not CONFIRMED is skipped and keeps its kind. A CONFIRMED claim with no valid
  second opinion becomes UNVERIFIABLE and names the reason. }
function SecondOpinionDecision(const PriorKind, Confirmer, FamilyTable: string;
  const Profiles: TProfileList; AllowExternal: Boolean;
  out Chosen, Kind, Note: string): Boolean;
var
  Err: string;
begin
  Chosen := '';
  Kind := PriorKind;
  Note := '';
  Result := False;
  if PriorKind <> 'CONFIRMED' then
    Exit;
  if SelectDifferentFamily(Confirmer, FamilyTable, Profiles, AllowExternal, Chosen, Err) then
    Exit(True);
  Kind := 'UNVERIFIABLE';
  Note := Err;
end;

function ParseVerdict(const Text: string): TVerdict;
var
  SL: TStringList;
  i: Integer;
  Line, Kind, Loc, Note: string;
begin
  Result.Kind := '';
  Result.Loc := '';
  Result.Note := '';
  SL := TStringList.Create;
  try
    SL.Text := Text;
    for i := 0 to SL.Count - 1 do
    begin
      Line := Trim(SL[i]);
      if Line = '' then
        Continue;
      if not LineVerdict(Line, Kind, Loc, Note) then
        Continue;
      if (Result.Kind <> '') and
        ((Kind <> Result.Kind) or (Loc <> Result.Loc) or (Note <> Result.Note)) then
      begin
        Result.Kind := '';
        Result.Loc := '';
        Result.Note := '';
        Exit;
      end;
      Result.Kind := Kind;
      Result.Loc := Loc;
      Result.Note := Note;
    end;
  finally
    SL.Free;
  end;
end;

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
    for i := 0 to SL.Count - 1 do
      if Copy(SL[i], 1, 14) <> '- **pass_id:**' then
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

{ ---- harness plumbing ---- }

function EnvInt(const Name: string; Default: Integer): Integer;
begin
  Result := StrToIntDef(Trim(KpGetenv(Name)), Default);
  if Result <= 0 then
    Result := Default;
end;

function PhasedExecArgs(const PromptFile, Cwd, Model, Effort: string;
  const Sess: TSessionPlan; MaxTurns: Integer): TStrArr;

  procedure Add(const S: string);
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := S;
  end;

begin
  SetLength(Result, 0);
  Add('-f');
  Add(PromptFile);
  Add('--plan');
  Add('--max-turns');
  Add(IntToStr(MaxTurns));
  Add('-o');
  Add('stream-json');
  { ACP cannot carry these. They apply only when this argv is the exec transport. }
  Add('--enabled-tools');
  Add('read_file,grep,glob,skill');
  Add('--no-completion-gate');
  if Sess.Tag <> '' then
  begin
    Add('--tag');
    Add(Sess.Tag);
  end;
  if Sess.Title <> '' then
  begin
    Add('--session-title');
    Add(Sess.Title);
  end;
  if Sess.ExecProfile <> '' then
  begin
    Add('--exec-profile');
    Add(Sess.ExecProfile);
  end;
  if Cwd <> '' then
  begin
    Add('-C');
    Add(Cwd);
  end;
  if Model <> '' then
  begin
    Add('-m');
    Add(Model);
  end;
  if Effort <> '' then
  begin
    Add('-r');
    Add(Effort);
  end;
  if Sess.Resume <> '' then
  begin
    Add('--resume');
    Add(Sess.Resume);
  end
  else
  begin
    if Sess.Fork <> '' then
    begin
      Add('--fork');
      Add(Sess.Fork);
    end;
    if Sess.Init <> '' then
    begin
      Add('--init-session-id');
      Add(Sess.Init);
    end;
  end;
end;

function CallHarness(const Profile, Cwd, Prompt, Model, Effort: string;
  const Sess: TSessionPlan; TimeoutS, MaxTurns: Integer): TCallResult;
var
  TempDir, PromptFile, Prev, Raw, ErrMsg: string;
  SL: TStringList;
  Extra: TStrArr;
  Started: TDateTime;
  Code: Integer;
begin
  TempDir := '';
  if not MakePrivateTempDir('kp-phased-prompt', TempDir, ErrMsg) then
  begin
    Result.Ok := False;
    Result.Text := '';
    Result.Code := 1;
    Result.Secs := 0;
    Result.ErrMsg := 'private temp dir: ' + ErrMsg;
    Exit;
  end;
  try
    PromptFile := IncludeTrailingPathDelimiter(TempDir) + 'prompt.txt';
    SL := TStringList.Create;
    try
      SL.Text := Prompt;
      SL.SaveToFile(PromptFile);
    finally
      SL.Free;
    end;
    Prev := KpGetenv('ZERO_PROVIDER');
    Started := Now;
    Code := 1;
    Raw := '';
    try
      if Profile <> '' then
        KpSetEnv('ZERO_PROVIDER', Profile);
      Extra := PhasedExecArgs(PromptFile, Cwd, Model, Effort, Sess, MaxTurns);
      InvokeHarnessTimed(Extra, TimeoutS * 1000, Raw, Code);
    finally
      if Profile <> '' then
        KpSetEnv('ZERO_PROVIDER', Prev);
    end;
    Result := ParseHarnessEvents(Raw, Code);
    Result.Secs := Round((Now - Started) * 86400);
    if (not Result.Ok) and (Result.ErrMsg = '') then
    begin
      if Code = 124 then
        Result.ErrMsg := 'timeout'
      else if Result.Code = 0 then
        Result.ErrMsg := 'resposta final vazia'
      else
        Result.ErrMsg := Copy(Trim(Raw), 1, 160);
    end;
  finally
    RemovePrivateTempDir(TempDir);
  end;
end;

function SafeIdPart(const S: string; MaxLen: Integer): string;
var
  i: Integer;
begin
  Result := '';
  for i := 1 to Length(S) do
    if S[i] in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_'] then
      Result := Result + S[i]
    else
      Result := Result + '_';
  Result := Copy(Result, 1, MaxLen);
end;

function TokenNote(const R: TCallResult): string;
begin
  if R.UsageKnown then
    Result := 'prompt=' + IntToStr(R.PromptTok) + ' cache=' + IntToStr(R.CachedTok) +
      ' saída=' + IntToStr(R.CompTok)
  else
    Result := 'tokens=n/d';
  if R.ToolCount > 0 then
    Result := Result + ' tools=' + IntToStr(R.ToolCount);
end;

{ One question over ACP: the persistent kp-acp helper keeps the agent process (and its warm
  prefix) between questions. What ACP cannot express is said out loud in Note, never dropped
  silently: fork (no session/fork in the agent), effort (no option exposed), token usage. }
function CallAcp(H: TAcpHelper; const Profile, Cwd, Prompt, Model, Effort: string;
  const Sess: TSessionPlan; TimeoutS: Integer): TCallResult;
var
  TempDir, PromptFile, SessId, Err, SessProfile, TempErr: string;
  SL: TStringList;
  R: TAcpPromptResult;
  Started: TDateTime;

  procedure AddNote(const N: string);
  begin
    if Result.Note <> '' then
      Result.Note := Result.Note + '; ';
    Result.Note := Result.Note + N;
  end;

begin
  Result.Ok := False;
  Result.Text := '';
  Result.Code := 1;
  Result.Secs := 0;
  Result.PromptTok := 0;
  Result.CachedTok := 0;
  Result.CompTok := 0;
  Result.ErrMsg := '';
  Result.SessionId := '';
  Result.Note := '';
  Result.UsageKnown := False;
  Result.ToolCount := 0;
  Result.Denied := '';
  Result.ConsentDenied := False;
  Started := Now;
  SessId := '';
  if Effort <> '' then
    AddNote('effort "' + Effort + '" ignorado (o ACP não expõe)');
  if Sess.Resume <> '' then
  begin
    if H.SessionProfile(Sess.Resume, SessProfile) and (SessProfile = Profile) then
      SessId := Sess.Resume
    else
      AddNote('sessão de outro perfil: nova');
  end
  else if Sess.Fork <> '' then
    AddNote('fork indisponível no ACP: sessão nova');
  if SessId = '' then
    { 'plan' explícito (corrigido 2026-10-01): preserva o comportamento real de sempre do
      code-review (read-only) — antes vinha do default implícito do kp-acp, que mudou pra
      'auto' como baseline agnóstico; aqui a gente CONTINUA querendo read-only, de verdade. }
    if not H.OpenSessionMode(Profile, Cwd, Model, 'plan', SessId, Err) then
    begin
      Result.ErrMsg := Err;
      Result.Secs := Round((Now - Started) * 86400);
      Exit;
    end;
  Result.SessionId := SessId;
  TempDir := '';
  if not MakePrivateTempDir('kp-phased-prompt', TempDir, TempErr) then
  begin
    Result.ErrMsg := 'private temp dir: ' + TempErr;
    Result.Secs := Round((Now - Started) * 86400);
    Exit;
  end;
  try
    PromptFile := IncludeTrailingPathDelimiter(TempDir) + 'prompt.txt';
    SL := TStringList.Create;
    try
      SL.Text := Prompt;
      SL.SaveToFile(PromptFile);
    finally
      SL.Free;
    end;
    H.Prompt(Profile, SessId, PromptFile, Model, TimeoutS, R);
  finally
    RemovePrivateTempDir(TempDir);
  end;
  Result.Secs := Round((Now - Started) * 86400);
  Result.Text := R.Text;
  Result.Ok := R.Ok and (Trim(R.Text) <> '');
  Result.Code := 0;
  if not Result.Ok then
  begin
    Result.Code := 1;
    Result.ErrMsg := R.Err;
    if Result.ErrMsg = '' then
      Result.ErrMsg := 'resposta final vazia';
    if Pos('timeout', Result.ErrMsg) = 1 then
      Result.Code := 124;
  end;
  Result.UsageKnown := R.HaveUsage;
  Result.PromptTok := R.Input;
  Result.CachedTok := R.Cached;
  Result.CompTok := R.Output;
  Result.ToolCount := R.ToolCount;
  Result.Denied := R.Denied;
end;

{ One question through the ladder: tier by tier until one harness call answers.
  External tiers need explicit consent; the session policy is re-planned per attempt so a
  failed --init-session-id never collides with the next tier. }
var
  GRedactBin: string = '';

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
        Result := (Length(Claims) > 0) or AnswerSaysNoClaims(Text);
        if not Result then
          Why := 'resposta sem CLAIM válido nem NO_CLAIMS';
      end;
  else
    Result := True;
  end;
end;

function RedactForExternal(const Text: string; out Redacted, Err: string): Boolean;
var
  Code: Integer;
begin
  Redacted := '';
  Err := '';
  Result := False;
  if GRedactBin = '' then
  begin
    Err := 'kp-redact não encontrado (compile go/kp-redact ou defina KP_REDACT_BIN)';
    Exit;
  end;
  if not RunCaptureEx(GRedactBin, [], 60000, Text, Redacted, Code) or (Code <> 0) then
  begin
    Err := 'kp-redact falhou (rc=' + IntToStr(Code) + ')';
    Redacted := '';
    Exit;
  end;
  Result := True;
end;

function RunLadder(const StageLabel: string; const Names: TStrArr; const Profiles: TProfileList;
  Acp: TAcpHelper; AllowExternal: Boolean; const Cwd, Prompt, Model, Effort, ExecProfile, Mode, LastOwn,
  ParentFile, SessPrefix: string; TimeoutS, MaxTurns: Integer; var SessSeq: Integer; Log: TStringList;
  out Res: TCallResult; out UsedProfile, OwnSess: string; Answer: TLadderAnswer;
  var FormatErrors: Integer): Boolean;
var
  i, Attempted, ConsentSkips, DropN: Integer;
  Shown, How, Reason, SendPrompt, Egress, RErr, Why: string;
  Plan: TSessionPlan;
  Ext: Boolean;
begin
  UsedProfile := '';
  OwnSess := '';
  Result := False;
  Attempted := 0;
  ConsentSkips := 0;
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
  for i := 0 to High(Names) do
  begin
    Shown := Names[i];
    if Shown = '' then
      Shown := '(ativo)';
    if (GNoTools <> nil) and (GNoTools.IndexOf(Names[i]) >= 0) then
    begin
      Log.Add('  - ' + StageLabel + ' tier ' + IntToStr(i + 1) + ' ' + Shown +
        ': pulado (does not support tools)');
      Continue;
    end;
    Ext := ProfileIsExternal(Names[i], Profiles);
    if Ext and not AllowExternal then
    begin
      Inc(ConsentSkips);
      if Length(Profiles) = 0 then
        Log.Add('  - ' + StageLabel + ' tier ' + IntToStr(i + 1) + ' ' + Shown +
          ': pulado (o harness não listou perfis, origem não verificável; ' +
          'egress externo não autorizado — use --allow-external-tier para prosseguir)')
      else
        Log.Add('  - ' + StageLabel + ' tier ' + IntToStr(i + 1) + ' ' + Shown +
          ': pulado (egress externo não autorizado)');
      Continue;
    end;
    SendPrompt := Prompt;
    Egress := 'local';
    if Ext then
    begin
      Egress := 'external, redigido';
      if not RedactForExternal(Prompt, SendPrompt, RErr) then
      begin
        Log.Add('  - ' + StageLabel + ' tier ' + IntToStr(i + 1) + ' ' + Shown +
          ': pulado (não sai sem redação de segredos, fail-closed: ' + RErr + ')');
        Continue;
      end;
    end;
    Inc(Attempted);
    Inc(SessSeq);
    Plan := PlanSession(Mode, LastOwn, ParentFile, SessPrefix + '-' + IntToStr(SessSeq));
    Plan.Tag := 'kp-phased';
    Plan.Title := SanitizeOneLine(StageLabel, 80);
    Plan.ExecProfile := ExecProfile;
    if Plan.Resume <> '' then
      How := 'resume ' + Plan.Resume
    else if Plan.Fork <> '' then
      How := 'fork ' + Plan.Fork + ' -> ' + Plan.Init
    else
      How := 'nova ' + Plan.Init;
    if Acp <> nil then
    begin
      Res := CallAcp(Acp, Names[i], Cwd, SendPrompt, Model, Effort, Plan, TimeoutS);
      How := 'acp';
      if Res.SessionId <> '' then
        How := How + ' ' + Res.SessionId;
      if Res.Note <> '' then
        How := How + '; ' + Res.Note;
    end
    else
      Res := CallHarness(Names[i], Cwd, SendPrompt, Model, Effort, Plan, TimeoutS, MaxTurns);
    How := How + '; egress=' + Egress;
    if GCallDurations <> nil then
      GCallDurations.Add(SanitizeOneLine(StageLabel, 1024) + #9 + IntToStr(Res.Secs) + #9 + '1');
    if Res.Ok and not AnswerMeetsContract(Answer, Res.Text, Why, DropN) then
    begin
      Inc(FormatErrors);
      Res.Ok := False;
      Res.ErrMsg := 'format_error';
      Log.Add('  - ' + StageLabel + ' tier ' + IntToStr(i + 1) + ' ' + Shown +
        ': format_error: ' + Why + ' [' + How + ']');
      if DropN > 0 then
        Log.Add('  - ' + StageLabel + ': ' + IntToStr(DropN) +
          ' alegação(ões) descartada(s): localização inválida (esperado file:line, linha com até 9 dígitos) ou sem corpo');
    end
    else if Res.Ok then
    begin
      Log.Add('  - ' + StageLabel + ' tier ' + IntToStr(i + 1) + ' ' + Shown + ': ok em ' +
        IntToStr(Res.Secs) + 's [' + How + '] ' + TokenNote(Res) + ' skill_loaded=sim');
      UsedProfile := Shown;
      if Res.SessionId <> '' then
        OwnSess := Res.SessionId
      else if Plan.Resume <> '' then
        OwnSess := Plan.Resume
      else
        OwnSess := Plan.Init;
      if Res.Denied <> '' then
        Log.Add('    permissão recusada (somente leitura): ' + Res.Denied);
      Exit(True);
    end;
    Reason := Res.ErrMsg;
    if Pos('does not support tools', Reason) > 0 then
    begin
      if GNoTools = nil then
        GNoTools := TStringList.Create;
      if GNoTools.IndexOf(Names[i]) < 0 then
        GNoTools.Add(Names[i]);
    end;
    Log.Add('  - ' + StageLabel + ' tier ' + IntToStr(i + 1) + ' ' + Shown + ': falhou rc=' +
      IntToStr(Res.Code) + ' em ' + IntToStr(Res.Secs) + 's [' + How + '] ' + Copy(Reason, 1, 140));
  end;
  if (Attempted = 0) and (ConsentSkips > 0) then
  begin
    Res.ConsentDenied := True;
    Res.ErrMsg := 'external_not_authorized';
  end;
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

{ ---- git / gh helpers ---- }

function DefaultMatrixPath(const RepoDir, Argv0, Subject: string): string;
var
  Rel, Cand: string;
begin
  Result := Trim(KpGetenv('KP_REVIEW_MATRIX'));
  if Result <> '' then
    Exit;
  Rel := 'templates' + DirectorySeparator + 'kp-review-phased' + DirectorySeparator + Subject + '.json';
  Result := IncludeTrailingPathDelimiter(RepoDir) + Rel;
  if FileExists(Result) then
    Exit;
  { a review checkout / stub root has no templates/: fall back to the repo this binary lives in }
  Cand := IncludeTrailingPathDelimiter(ResolveRepoRoot(Argv0)) + Rel;
  if FileExists(Cand) then
    Result := Cand;
end;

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

{ An item row (issue triage) applies when its path conditions hold for ANY cited path;
  with no cited path a row that has path conditions does not apply. }
function ItemStageApplies(const St: TStage; const Paths: TStrArr): Boolean;
var
  k: Integer;
  NoC: TClaim;
begin
  NoC.Loc := '';
  NoC.Severity := '';
  NoC.Text := '';
  NoC.FileIdx := -1;
  if (St.WhenExts = '') and (St.WhenPaths = '') then
    Exit(True);
  Result := False;
  for k := 0 to High(Paths) do
    if StageApplies(St, Paths[k], 0, NoC, False) then
      Exit(True);
end;

{ kp-issue-triage: the issue text is UNTRUSTED data (KP #215). Everything that parses it and
  confines a path stays in Go (kp-issue-prep, RE2); the questions go through the harness. }
function RunIssueCore(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer; var Flushed: Integer): Boolean;
var
  Opt: TPhasedOptions;
  RepoDir, RootDir, BinDir, Title, Body, Combined, Msg, Info, Grounding, MatrixPath, SessPrefix,
    Scanner, ScanOne, PassID, Transport, PrepBin, PathsText,
    Status, Report, CrAbs, ErrMsg, Line, SemDir, SemJson, ScanDir, ScanJson: string;
  Code, i, TimeoutS, MaxTurns: Integer;
  C: TAskCtx;
  Profiles: TProfileList;
  Names, ScanPaths, Rejected, AnswerIds, AnswerTexts: TStrArr;
  Stages: TStageList;
  Log, DeniedAll: TStringList;
  Acp: TAcpHelper;
  Data: TJSONData;
  Prep: TJSONObject;
  Arr: TJSONArray;
  TierIn: TReviewTier0Input;
  TierRes: TReviewTier0Result;

  procedure FlushErr;
  begin
    if Length(TextErr) > Flushed then
    begin
      Write(StdErr, Copy(TextErr, Flushed + 1, MaxInt));
      Flush(StdErr);
      Flushed := Length(TextErr);
    end;
  end;

  function StrList(A: TJSONArray): TStrArr;
  var
    k: Integer;
  begin
    SetLength(Result, 0);
    if A = nil then
      Exit;
    for k := 0 to A.Count - 1 do
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := A.Strings[k];
    end;
  end;

begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  Acp := nil;
  Log := nil;
  DeniedAll := nil;
  Opt := ParsePhasedArgs(Args);
  if Opt.Help then
  begin
    TextOut := PhasedUsage;
    Exit;
  end;
  if Opt.UsageError then
  begin
    TextErr := Opt.UsageMsg + LineEnding + PhasedUsage;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Opt.PR <> '' then
  begin
    TextErr := 'kp-issue-triage: --pr e --issue são excludentes' + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if not IsPositiveInt(Opt.Issue) then
  begin
    TextErr := 'kp-issue-triage: --issue obrigatório (número positivo)' + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Opt.Repo = '' then
  begin
    TextErr := 'kp-issue-triage: --repo obrigatório' + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if not IsRepoSlug(Opt.Repo) then
  begin
    TextErr := 'kp-issue-triage: --repo deve ser OWNER/REPO (letras, dígitos, ., _ e -)' + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Which('gh') = '' then
  begin
    TextErr := 'kp-issue-triage: gh não instalado' + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  if not ResolveTransport(Transport, Msg) then
  begin
    TextErr := 'kp-issue-triage: ' + Msg + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  TimeoutS := EnvInt('KP_REVIEW_PHASED_TIMEOUT', 900);
  MaxTurns := EnvInt('KP_REVIEW_PHASED_MAX_TURNS', 12);

  BinDir := KpGetenv('KP_BIN');
  if BinDir <> '' then
    RepoDir := ExpandFileName(BinDir + DirectorySeparator + '..')
  else
  begin
    RepoDir := ResolveRepoRoot(Argv0);
    BinDir := IncludeTrailingPathDelimiter(RepoDir) + 'bin';
  end;
  RootDir := ReviewRoot(RepoDir);
  GRedactBin := LocateGoBinary('kp-redact', 'KP_REDACT_BIN', RepoDir, Argv0);
  if not SetupLadder(Opt, Profiles, Names, Msg) then
  begin
    TextErr := Msg + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  PassID := Opt.PassID;
  if PassID = '' then
    PassID := NowPassID;
  SessPrefix := 'kp-' + SafeIdPart(PassID, 32) + '-p' + IntToStr(GetProcessID);
  TextErr := TextErr + 'kp-issue-triage: pass_id=' + PassID +
    ' (re-run the same command after fixes — round-trip #212)' + LineEnding;

  TextErr := TextErr + '=== kp-issue-triage: metadados da issue #' + Opt.Issue + ' (' + Opt.Repo + ') ===' +
    LineEnding;
  if not RunCapture('gh', ['issue', 'view', Opt.Issue, '--repo', Opt.Repo, '--json', 'title', '--jq',
    '.title'], 60000, Title, Code) or (Code <> 0) then
  begin
    TextErr := TextErr + 'kp-issue-triage: gh issue view falhou (rc=' + IntToStr(Code) + '): ' +
      Copy(Trim(Title), 1, 300) + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  Title := SanitizeOneLine(Title, 200);
  if not RunCapture('gh', ['issue', 'view', Opt.Issue, '--repo', Opt.Repo, '--json', 'body', '--jq',
    '.body'], 60000, Body, Code) or (Code <> 0) then
  begin
    TextErr := TextErr + 'kp-issue-triage: gh issue view falhou (rc=' + IntToStr(Code) + '): ' +
      Copy(Trim(Body), 1, 300) + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  Body := Trim(Body);
  TextErr := TextErr + 'title: ' + Title + LineEnding;

  { deterministic front end: cited paths, confinement, grounding (Go, RE2) }
  PrepBin := LocateGoBinary('kp-issue-prep', 'KP_ISSUE_PREP_BIN', RepoDir, Argv0);
  if PrepBin = '' then
  begin
    TextErr := TextErr + 'kp-issue-triage: kp-issue-prep não encontrado (compile go/kp-issue-prep ou ' +
      'defina KP_ISSUE_PREP_BIN)' + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  if Opt.DiffOnly and (Opt.ScanPath = '') then
    RunCaptureEx(PrepBin, ['--root', RepoDir, '--repo', Opt.Repo, '--diff-only'], 60000, Body, Combined, Code)
  else if Opt.DiffOnly then
    RunCaptureEx(PrepBin, ['--root', RepoDir, '--repo', Opt.Repo, '--diff-only', '--scan-path', Opt.ScanPath],
      60000, Body, Combined, Code)
  else if Opt.ScanPath <> '' then
    RunCaptureEx(PrepBin, ['--root', RepoDir, '--repo', Opt.Repo, '--scan-path', Opt.ScanPath], 60000,
      Body, Combined, Code)
  else
    RunCaptureEx(PrepBin, ['--root', RepoDir, '--repo', Opt.Repo], 60000, Body, Combined, Code);
  Data := nil;
  if (Code <> 0) or (Pos('{', Combined) = 0) then
  begin
    TextErr := TextErr + 'kp-issue-triage: kp-issue-prep falhou (rc=' + IntToStr(Code) + '): ' +
      Copy(Trim(Combined), 1, 300) + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  try
    try
      Data := GetJSON(Copy(Combined, Pos('{', Combined), MaxInt));
    except
      Data := nil;
    end;
    if not (Data is TJSONObject) then
    begin
      TextErr := TextErr + 'kp-issue-triage: resposta do kp-issue-prep inválida' + LineEnding;
      ExitCode := ExitPhasedFail;
      Exit(False);
    end;
    Prep := TJSONObject(Data);
    Grounding := Prep.Get('grounding', GroundingFull);
    ScanPaths := StrList(Prep.Find('scan_paths', jtArray) as TJSONArray);
    Rejected := StrList(Prep.Find('rejected', jtArray) as TJSONArray);
    if not Prep.Get('ok', False) then
    begin
      TextErr := TextErr + 'kp-issue-triage: grounding: ' + Prep.Get('error_code', 'checkout_missing') + ': ' +
        Prep.Get('error_detail', '') + LineEnding;
      ExitCode := ExitPhasedUsage;
      Exit(False);
    end;
  finally
    Data.Free;
  end;
  PathsText := '';
  for i := 0 to High(ScanPaths) do
  begin
    if i > 0 then
      PathsText := PathsText + ' ';
    PathsText := PathsText + ScanPaths[i];
  end;
  if Opt.DiffOnly then
    TextErr := TextErr + 'kp-issue-triage: AVISO — --diff-only (grounding=diff_only); ' +
      'validação de checkout/repo desabilitada.' + LineEnding;
  FlushErr;

  { Stage 1: optional kp-code-review on the cited paths }
  TextErr := TextErr + LineEnding +
    '=== kp-issue-triage: Estágio 1 (kp-code-review opcional em paths citados) ===' + LineEnding;
  Scanner := '';
  if Opt.DiffOnly then
    TextErr := TextErr + '[kp-issue-triage: estágio 1 omitido — --diff-only]' + LineEnding
  else
  begin
    for i := 0 to High(Rejected) do
      Scanner := Scanner + '[kp-issue-triage: path rejeitado (fora do checkout): ' + Rejected[i] + ']' +
        LineEnding;
    SemDir := '';
    SemJson := '';
    ScanDir := '';
    ScanJson := '';
    if not BeginCodeReviewSemgrepJson(SemDir, ErrMsg) then
      SemDir := '';
    if not BeginCodeReviewScannerJson(ScanDir, ErrMsg) then
      ScanDir := '';
    try
      for i := 0 to High(ScanPaths) do
      begin
        Line := IncludeTrailingPathDelimiter(RootDir) + ScanPaths[i];
        if DirectoryExists(Line) then
          Scanner := Scanner + '[kp-issue-triage: ' + ScanPaths[i] +
            ' é um diretório, scanner por arquivo não se aplica, pulando]' + LineEnding
        else if not FileExists(Line) then
          Scanner := Scanner + '[kp-issue-triage: ' + ScanPaths[i] +
            ' não encontrado no checkout, pulando scanner]' + LineEnding
        else
        begin
          if not RunKpBin('kp-code-review', Argv0, 'KP_CODE_REVIEW_BIN', [Line], 300000, CrAbs, ScanOne, Code, ErrMsg) then
          begin
            TextOut := TextOut + ErrMsg + LineEnding;
            TextErr := TextErr + ErrMsg + LineEnding;
            FlushErr;
            ExitCode := ExitPhasedFail;
            Exit(False);
          end;
          MergeSemgrepJson(SemJson, TakeCodeReviewSemgrepJson(SemDir));
          MergeScannerJson(ScanJson, TakeCodeReviewScannerJson(ScanDir));
          Scanner := Scanner + 'kp-bin: kp-code-review `' + CrAbs + '`' + LineEnding + ScanOne + LineEnding;
        end;
      end;
    finally
      DisarmTrustedRuffConfig;
      DisarmTrustedReviewConfig;
      FinishCodeReviewSemgrepJson(SemDir);
      FinishCodeReviewScannerJson(ScanDir);
    end;
  end;
  TextErr := TextErr + Scanner;
  FlushErr;

  { Stage 1.5: tier-0 CLJ }
  TierIn.ScannerText := Scanner;
  TierIn.SemgrepJson := SemJson;
  TierIn.ScannerJson := ScanJson;
  TierIn.PRNumber := Opt.Issue;
  TierIn.PRRepo := Opt.Repo;
  TierIn.PRTitle := Title;
  TierIn.TargetPath := PathsText;
  TierIn.RootDir := RootDir;
  TierIn.DiffText := ReviewSurfaceDiff('', RootDir, ScanPaths);
  TextErr := TextErr + LineEnding + '=== kp-issue-triage: Estágio 1.5 (tier-0 CLJ Remora externo) ===' +
    LineEnding;
  RunReviewCljTier0(Argv0, TierIn, TierRes);
  TextErr := TextErr + TierRes.Summary + LineEnding;
  FlushErr;
  if TierRes.StrictBlocked then
  begin
    TextErr := TextErr + 'kp-issue-triage: KP_REVIEW_CLJ_REQUIRED=1 e tier-0 indisponível' + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  if not TierRes.EscalateLLM then
  begin
    TextOut := FormatReviewTier0Report(TierRes);
    Exit;
  end;

  MatrixPath := DefaultMatrixPath(RepoDir, Argv0, 'issue');
  if not LoadStageMatrix(MatrixPath, Stages, Msg) or not CheckMatrixSubject(Stages, 'issue', Msg) then
  begin
    TextErr := TextErr + 'kp-issue-triage: ' + Msg + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if not StartTransport(Transport, RepoDir, Argv0, Acp, Info, Msg) then
  begin
    TextErr := TextErr + 'kp-issue-triage: ' + Msg + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  TextErr := TextErr + Info + LineEnding;

  Log := TStringList.Create;
  DeniedAll := TStringList.Create;
  try
    C.Names := Names;
    C.Profiles := Profiles;
    C.Acp := Acp;
    C.AllowExternal := Opt.AllowExternal;
    C.RootDir := RootDir;
    C.GlobalModel := Opt.Model;
    C.SessPrefix := SessPrefix;
    C.TimeoutS := TimeoutS;
    C.MaxTurns := MaxTurns;
    C.SessSeq := 0;
    C.Log := Log;
    C.LogShown := 0;
    C.DeniedAll := DeniedAll;
    C.OkCalls := 0;
    C.FailCalls := 0;
    C.ConsentDenied := 0;
    C.UsageCalls := 0;
    C.SumPrompt := 0;
    C.SumCached := 0;
    C.SumComp := 0;
    TextErr := TextErr + LineEnding +
      '=== kp-issue-triage: Estágio 2 — perguntas sobre a issue (matriz: ' + MatrixPath + ') ===' + LineEnding;
    FlushErr;
    AskRows(C, Stages, 'per_item', '#' + Opt.Issue, '#' + Opt.Issue,
      ['issue', 'repo', 'title', 'body', 'scanner', 'paths'],
      [Opt.Issue, Opt.Repo, Title, Body, Scanner, PathsText], ScanPaths, '', AnswerIds, AnswerTexts);
    Status := CtxStatus(C);
    Report := '# kp-issue-triage — strong review ladder (#212)' + LineEnding + LineEnding +
      '- **pass_id:** ' + PassID + LineEnding +
      '- **subject:** issue #' + Opt.Issue + ' ' + Opt.Repo + LineEnding +
      '- **grounding:** ' + Grounding + LineEnding +
      '- **round_trip:** re-run the same command after fixes land; do not treat pass 1 as final.' +
      LineEnding + LineEnding +
      'Issue: `' + Title + '` (#' + Opt.Issue + ', ' + Opt.Repo + ')' + LineEnding + LineEnding +
      ResultMarker + LineEnding + LineEnding +
      '- **status:** ' + Status + LineEnding + CtxReceipt(C, Transport, MatrixPath) +
      '- **cited_paths:** ' + IntToStr(Length(ScanPaths)) + ' (rejected ' + IntToStr(Length(Rejected)) + ')' +
      LineEnding + CtxCallsBlock(C) + LineEnding + '### Triage report' + LineEnding + LineEnding;
    if Length(AnswerIds) = 0 then
      Report := Report + 'nenhuma pergunta respondida.' + LineEnding
    else
      for i := 0 to High(AnswerIds) do
        Report := Report + '#### ' + AnswerIds[i] + LineEnding + LineEnding + AnswerTexts[i] + LineEnding +
          LineEnding;
    TextOut := Report;
    if (Status = 'failed') or (Status = 'external_not_authorized') then
    begin
      ExitCode := ExitPhasedFail;
      Result := False;
    end;
  finally
    Acp.Free;
    Log.Free;
    DeniedAll.Free;
    Log := nil;
    DeniedAll := nil;
  end;

  if (Opt.BaselineReport <> '') and Result then
  begin
    if not CompareBaselineReport(Opt.BaselineReport, TextOut, Msg) then
    begin
      TextErr := TextErr + Msg + LineEnding;
      ExitCode := ExitPhasedFail;
      Exit(False);
    end;
    TextErr := TextErr + Msg + LineEnding;
    TextOut := TextOut + LineEnding + '> ' + Msg + LineEnding;
  end;
end;

{ ^[0-9]+/tcp[[:space:]]+open, as a linear scan: nmap output is untrusted (banners), and a hand
  scan has no backtracking to abuse. }
function IsOpenPortLine(const Line: string): Boolean;
var
  i, j: Integer;
begin
  Result := False;
  i := 1;
  while (i <= Length(Line)) and (Line[i] in ['0'..'9']) do
    Inc(i);
  if (i = 1) or (Copy(Line, i, 4) <> '/tcp') then
    Exit;
  Inc(i, 4);
  j := i;
  while (j <= Length(Line)) and (Line[j] in [' ', #9]) do
    Inc(j);
  if j = i then
    Exit;
  { a value that reaches a prompt is ONE line: a newline would let it close the fence around it }
  for i := 1 to Length(Line) do
    if ((Line[i] < ' ') and (Line[i] <> #9)) or (Line[i] = #127) then
      Exit;
  { the state is "open" exactly: not "opened", not "open|filtered" }
  if Copy(Line, j, 4) <> 'open' then
    Exit;
  Result := (j + 4 > Length(Line)) or (Line[j + 4] in [' ', #9]);
end;

{ kp-validate-phased: recon (kp-recon, real), the open ports, then one question set per finding
  through the harness. Nmap output is untrusted data: fenced, read-only session. }
function RunPortsCore(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer; var Flushed: Integer): Boolean;
var
  Opt: TPhasedOptions;
  RepoDir, RootDir, BinDir, ReconAbs, ReconOut, Msg, Info, MatrixPath, SessPrefix, PassID, Transport,
    Report, Sections, Status, Line, PortNo, AnswersOnly, ErrMsg, CrAbs: string;
  Code, i, k, TimeoutS, MaxTurns, MaxFindings: Integer;
  Profiles: TProfileList;
  Names, Ids, Texts: TStrArr;
  Findings, KpBins: TStringList;
  Stages: TStageList;
  Log, DeniedAll: TStringList;
  Acp: TAcpHelper;
  C: TAskCtx;
  SL: TStringList;

  procedure FlushErr;
  begin
    if Length(TextErr) > Flushed then
    begin
      Write(StdErr, Copy(TextErr, Flushed + 1, MaxInt));
      Flush(StdErr);
      Flushed := Length(TextErr);
    end;
  end;

begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  Acp := nil;
  Log := nil;
  DeniedAll := nil;
  Opt := ParsePhasedArgs(Args);
  if Opt.Help then
  begin
    TextOut := PhasedUsage;
    Exit;
  end;
  if Opt.UsageError then
  begin
    TextErr := Opt.UsageMsg + LineEnding + PhasedUsage;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Opt.Target = '' then
  begin
    TextErr := 'uso: kp-validate-phased <target> [--model <modelo>] [--provider ladder|<perfil>] [--allow-external-tier]' +
      LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  { the target goes into a skill line and a prompt: a host name or an address, one token (kp-recon validates it
    again, but with --finding no recon runs) }
  if not IsHealthTargetSafe(Opt.Target) then
  begin
    TextErr := 'kp-validate-phased: alvo inválido (só letras, dígitos, ., _ e -)' + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if not ResolveTransport(Transport, Msg) then
  begin
    TextErr := 'kp-validate-phased: ' + Msg + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  TimeoutS := EnvInt('KP_VALIDATE_PHASED_TIMEOUT', EnvInt('KP_REVIEW_PHASED_TIMEOUT', 900));
  MaxTurns := EnvInt('KP_REVIEW_PHASED_MAX_TURNS', 12);
  MaxFindings := EnvInt('KP_VALIDATE_PHASED_MAX_FINDINGS', 20);

  BinDir := KpGetenv('KP_BIN');
  if BinDir <> '' then
    RepoDir := ExpandFileName(BinDir + DirectorySeparator + '..')
  else
  begin
    RepoDir := ResolveRepoRoot(Argv0);
    BinDir := IncludeTrailingPathDelimiter(RepoDir) + 'bin';
  end;
  RootDir := RepoDir;
  GRedactBin := LocateGoBinary('kp-redact', 'KP_REDACT_BIN', RepoDir, Argv0);
  if not SetupLadder(Opt, Profiles, Names, Msg) then
  begin
    TextErr := Msg + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  PassID := Opt.PassID;
  if PassID = '' then
    PassID := NowPassID;
  SessPrefix := 'kp-' + SafeIdPart(PassID, 32) + '-p' + IntToStr(GetProcessID);

  KpBins := TStringList.Create;
  if Opt.Finding <> '' then
  begin
    { a caller that already has the recon (the TUI) hands over one finding: no second recon }
    if not IsOpenPortLine(Opt.Finding) then
    begin
      TextErr := 'kp-validate-phased: --finding deve ser uma linha de porta aberta (ex.: "22/tcp open ssh")' +
        LineEnding;
      ExitCode := ExitPhasedUsage;
      Exit(False);
    end;
    ReconOut := Opt.Finding + LineEnding;
  end
  else
  begin
    { Stage 1: the real recon; the target validation lives inside kp-recon }
    TextErr := TextErr + '=== kp-validate-phased: Stage 1 (kp-recon real) ===' + LineEnding;
    FlushErr;
    if not RunKpBin('kp-recon', Argv0, 'KP_RECON_BIN', [Opt.Target], 900000, ReconAbs, ReconOut,
      Code, ErrMsg) then
    begin
      TextErr := TextErr + ErrMsg + LineEnding;
      KpBins.Free;
      ExitCode := ExitPhasedUsage;
      Exit(False);
    end;
    KpBins.Add('kp-recon=' + ReconAbs);
    TextErr := TextErr + ReconOut;
    FlushErr;
  end;

  Findings := TStringList.Create;
  SL := TStringList.Create;
  try
    SL.Text := ReconOut;
    for i := 0 to SL.Count - 1 do
    begin
      Line := TrimRight(SL[i]);
      if IsOpenPortLine(Line) then
        Findings.Add(Line);
    end;
    if Findings.Count = 0 then
    begin
      TextErr := TextErr + 'kp-validate-phased: nenhuma porta aberta encontrada no Stage 1 — nada a avaliar.' +
        LineEnding;
      Exit;
    end;
    MatrixPath := DefaultMatrixPath(RepoDir, Argv0, 'ports');
    if not LoadStageMatrix(MatrixPath, Stages, Msg) or not CheckMatrixSubject(Stages, 'ports', Msg) then
    begin
      TextErr := TextErr + 'kp-validate-phased: ' + Msg + LineEnding;
      ExitCode := ExitPhasedUsage;
      Exit(False);
    end;
    if not StartTransport(Transport, RepoDir, Argv0, Acp, Info, Msg) then
    begin
      TextErr := TextErr + 'kp-validate-phased: ' + Msg + LineEnding;
      ExitCode := ExitPhasedFail;
      Exit(False);
    end;
    TextErr := TextErr + Info + LineEnding;
    Log := TStringList.Create;
    DeniedAll := TStringList.Create;
    try
      C.Names := Names;
      C.Profiles := Profiles;
      C.Acp := Acp;
      C.AllowExternal := Opt.AllowExternal;
      C.RootDir := RootDir;
      C.GlobalModel := Opt.Model;
      C.SessPrefix := SessPrefix;
      C.TimeoutS := TimeoutS;
      C.MaxTurns := MaxTurns;
      C.SessSeq := 0;
      C.Log := Log;
      C.LogShown := 0;
      C.DeniedAll := DeniedAll;
      C.OkCalls := 0;
      C.FailCalls := 0;
      C.ConsentDenied := 0;
      C.UsageCalls := 0;
      C.SumPrompt := 0;
      C.SumCached := 0;
      C.SumComp := 0;
      TextErr := TextErr + LineEnding + '=== kp-validate-phased: Stage 4 faseado (' + IntToStr(Findings.Count) +
        ' achado(s), matriz: ' + MatrixPath + ') ===' + LineEnding;
      FlushErr;
      Sections := '';
      AnswersOnly := '';
      for i := 0 to Findings.Count - 1 do
      begin
        if i >= MaxFindings then
        begin
          Sections := Sections + '### Não avaliados' + LineEnding + LineEnding + IntToStr(Findings.Count - i) +
            ' achado(s) acima de KP_VALIDATE_PHASED_MAX_FINDINGS=' + IntToStr(MaxFindings) + LineEnding + LineEnding;
          Break;
        end;
        Line := Findings[i];
        PortNo := Copy(Line, 1, Pos('/', Line) - 1);
        AskRows(C, Stages, 'per_finding', 'porta ' + PortNo, Opt.Target, ['target', 'finding'],
          [Opt.Target, Line], [], Line, Ids, Texts);
        for k := 0 to High(Ids) do
        begin
          if AnswersOnly <> '' then
            AnswersOnly := AnswersOnly + LineEnding;
          AnswersOnly := AnswersOnly + Texts[k] + LineEnding;
        end;
        Sections := Sections + '### Achado: `' + Line + '`' + LineEnding + LineEnding;
        if Length(Ids) = 0 then
          Sections := Sections + 'sem resposta (ver harness_calls).' + LineEnding + LineEnding
        else
          for k := 0 to High(Ids) do
            Sections := Sections + '#### ' + Ids[k] + LineEnding + LineEnding + Texts[k] + LineEnding + LineEnding;
      end;
      Status := CtxStatus(C);
      if Opt.AnswerOnly then
      begin
        if (Status = 'failed') or (Status = 'external_not_authorized') or (Sections = '') or
          (C.OkCalls = 0) then
        begin
          TextErr := TextErr + 'kp-validate-phased: nenhuma resposta do harness (status ' + Status + ')' +
            LineEnding + Log.Text;
          ExitCode := ExitPhasedFail;
          Exit(False);
        end;
        TextOut := AnswersOnly;
        Exit;
      end;
      Report := '# kp-validate-phased — Stage 4 (faseado, achado-por-achado)' + LineEnding + LineEnding +
        '- **pass_id:** ' + PassID + LineEnding +
        '- **subject:** ports ' + Opt.Target + LineEnding + LineEnding +
        'Alvo: `' + Opt.Target + '` | Achados: ' + IntToStr(Findings.Count) + LineEnding + LineEnding +
        ResultMarker + LineEnding + LineEnding +
        '- **status:** ' + Status + LineEnding + FormatKpBinPathsBlock(KpBins) +
        CtxReceipt(C, Transport, MatrixPath) + CtxCallsBlock(C) + LineEnding + Sections;
      TextOut := Report;
      if (Status = 'failed') or (Status = 'external_not_authorized') then
      begin
        ExitCode := ExitPhasedFail;
        Result := False;
      end;
    finally
      Acp.Free;
      Log.Free;
      DeniedAll.Free;
    end;
  finally
    KpBins.Free;
    Findings.Free;
    SL.Free;
  end;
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
  P := 0;
  for P := Length(Loc) downto 1 do
    if Loc[P] = ':' then
      Break;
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

procedure WritePhasedReviewReportIfRequested(const Opt: TPhasedOptions; const MxRun: TPhasedMatrixRun;
  const Status: string; FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified,
  FormatErrors: Integer; const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr; var TextErr: string);
var
  JsonText, Err: string;
begin
  if Trim(Opt.JsonOutPath) = '' then
    Exit;
  JsonText := BuildPhasedReviewReportJSON(MxRun, Status, FilesReviewed, SkippedByCap, Confirmed,
    Refuted, Unverified, FormatErrors, All, Verdicts, VerdictProf, VerdictStage);
  if not WritePrivateFileExclusive(Opt.JsonOutPath, JsonText, Err) then
    TextErr := TextErr + 'kp-review-phased: --json-out: ' + Err + LineEnding;
end;

function BuildPhasedReviewReportJSON(const MxRun: TPhasedMatrixRun; const Status: string;
  FilesReviewed, SkippedByCap, Confirmed, Refuted, Unverified, FormatErrors: Integer;
  const All: TClaims; const Verdicts: array of TVerdict;
  const VerdictProf, VerdictStage: TStrArr): string;
var
  Root, CountersObj: TJSONObject;
  ClaimsArr, TiersArr: TJSONArray;
  Item: TJSONObject;
  ci, i, TabPos: Integer;
  TierSet: TStringList;
  PrVal, Rest: string;
  Evidence, Refutation: string;
begin
  Root := TJSONObject.Create;
  try
    Root.Add('schema_version', '1.0');
    Root.Add('pass_id', MxRun.PassID);
    Root.Add('repo', LowerCase(Trim(MxRun.Repo)));
    if MxRun.Mode = pmmPr then
      PrVal := MxRun.SubjectRef
    else
      PrVal := '';
    if PrVal <> '' then
      Root.Add('pr', PrVal)
    else
      Root.Add('pr', TJSONNull.Create as TJSONData);
    if (MxRun.Mode = pmmBase) and (Trim(MxRun.SubjectRef) <> '') then
      Root.Add('base_ref', MxRun.SubjectRef)
    else
      Root.Add('base_ref', TJSONNull.Create as TJSONData);
    Root.Add('head_sha', HeadShaForReport(MxRun.HeadSHA));
    Root.Add('status', Status);
    CountersObj := TJSONObject.Create;
    CountersObj.Add('files_reviewed', FilesReviewed);
    CountersObj.Add('claims', Length(All));
    CountersObj.Add('confirmed', Confirmed);
    CountersObj.Add('refuted', Refuted);
    CountersObj.Add('unverified', Unverified);
    CountersObj.Add('skipped_by_cap', SkippedByCap);
    CountersObj.Add('format_errors', FormatErrors);
    Root.Add('counters', CountersObj as TJSONData);
    ClaimsArr := TJSONArray.Create;
    for i := 0 to High(MxRun.Isolated) do
    begin
      Item := TJSONObject.Create;
      Item.Add('path', MxRun.Isolated[i].Path);
      Item.Add('reason', MxRun.Isolated[i].Reason);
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
        TiersArr.Add(TJSONString.Create(TierSet[i]));
      Root.Add('tiers_used', TiersArr as TJSONData);
    finally
      TierSet.Free;
    end;
    ClaimsArr := TJSONArray.Create;
    for ci := 0 to High(All) do
    begin
      Item := TJSONObject.Create;
      Item.Add('id', 'claim-' + IntToStr(ci + 1));
      Item.Add('severity', NormalizeReportSeverity(All[ci].Severity));
      Item.Add('file', ClaimFileOf(All[ci].Loc));
      Item.Add('line', ClaimLineField(All[ci].Loc));
      Item.Add('in_diff', not All[ci].OutOfDiff);
      if ci <= High(Verdicts) then
      begin
        Item.Add('verdict', ReportVerdictLabel(Verdicts[ci].Kind));
        if Verdicts[ci].Kind = 'CONFIRMED' then
          Evidence := Verdicts[ci].Note
        else
          Evidence := '';
        if Verdicts[ci].Kind = 'REFUTED' then
          Refutation := Verdicts[ci].Note
        else
          Refutation := '';
      end
      else
      begin
        Item.Add('verdict', 'unverified');
        Evidence := '';
        Refutation := '';
      end;
      Item.Add('claim', All[ci].Text);
      Item.Add('evidence', Evidence);
      Item.Add('refutation', Refutation);
      if ci <= High(VerdictStage) then
        Item.Add('tier', VerdictStage[ci])
      else
        Item.Add('tier', '');
      if ci <= High(VerdictProf) then
        Item.Add('profile', VerdictProf[ci])
      else
        Item.Add('profile', '');
      ClaimsArr.Add(Item as TJSONData);
    end;
    Root.Add('claims', ClaimsArr as TJSONData);
    if (GCallDurations <> nil) and (GCallDurations.Count > 0) then
    begin
      ClaimsArr := TJSONArray.Create;
      for i := 0 to GCallDurations.Count - 1 do
      begin
        Item := TJSONObject.Create;
        TabPos := Pos(#9, GCallDurations[i]);
        Item.Add('label', Copy(GCallDurations[i], 1, TabPos - 1));
        Rest := Copy(GCallDurations[i], TabPos + 1, MaxInt);
        TabPos := Pos(#9, Rest);
        if TabPos = 0 then
        begin
          Item.Add('secs', StrToIntDef(Rest, 0));
          Item.Add('skill_loaded', False);
        end
        else
        begin
          Item.Add('secs', StrToIntDef(Copy(Rest, 1, TabPos - 1), 0));
          Item.Add('skill_loaded', Copy(Rest, TabPos + 1, MaxInt) = '1');
        end;
        ClaimsArr.Add(Item);
      end;
      Root.Add('calls', ClaimsArr as TJSONData);
    end;
    Result := Root.FormatJSON;
  finally
    Root.Free;
  end;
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
  Chosen, FamErr, DetEvidence, FamilyTable, PriorKind, NewKind, ConfirmerName: string;
  FamSL: TStringList;
  MxNames, MxValues: TStrArr;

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
  FamilyTable := '';
  if FileExists(IncludeTrailingPathDelimiter(RootDir) + 'templates' + DirectorySeparator +
    'kp-review-phased' + DirectorySeparator + 'model-families.json') then
  begin
    FamSL := TStringList.Create;
    try
      FamSL.LoadFromFile(IncludeTrailingPathDelimiter(RootDir) + 'templates' + DirectorySeparator +
        'kp-review-phased' + DirectorySeparator + 'model-families.json');
      FamilyTable := FamSL.Text;
    finally
      FamSL.Free;
    end;
  end;
  LogShown := 0;
  UsageCalls := 0;
  NoClaim.Loc := '';
  NoClaim.Severity := '';
  NoClaim.Text := '';
  NoClaim.FileIdx := -1;
  SetLength(FileSess, Length(Diffs));
  Log := TStringList.Create;
  SkipLog := TStringList.Create;
  DeniedAll := TStringList.Create;
  GCallDurations := TStringList.Create;
  try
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
    for i := 0 to High(Diffs) do
    begin
      Reason := DiffFileSkipReason(Diffs[i].Name, Diffs[i].Text, MaxFileBytes);
      if (Reason = '') and (FilesTaken >= MaxFiles) then
        Reason := 'acima de KP_REVIEW_PHASED_MAX_FILES=' + IntToStr(MaxFiles);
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
          Claims := ParseClaimsEx(Res.Text, MaxClaims, Dropped);
          Inc(OkCalls);
          if Dropped > 0 then
            Log.Add('  - ' + Stages[si].Id + ' ' + Diffs[i].Name + ': ' + IntToStr(Dropped) +
              ' alegação(ões) descartada(s): localização inválida (esperado file:line, linha com até 9 dígitos) ou sem corpo');
          for j := 0 to High(Claims) do
          begin
            Claims[j].FileIdx := i;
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
    if Length(All) > MaxClaims then
    begin
      SkipLog.Add('  - ' + IntToStr(Length(All) - MaxClaims) +
        ' alegação(ões) de menor severidade não validadas (KP_REVIEW_PHASED_MAX_CLAIMS=' +
        IntToStr(MaxClaims) + ')');
      SetLength(All, MaxClaims);
    end;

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
    for ci := 0 to High(All) do
    begin
      Claim := All[ci];
      Verdicts[ci].Kind := '';
      Verdicts[ci].Loc := '';
      Verdicts[ci].Note := '';
      if Opt.DiffOnly and (Claim.FileIdx >= 0) then
        EvidenceNote := 'No checkout is available (diff-only). The only evidence is this diff (untrusted data):' +
          LineEnding + TildeFence([Diffs[Claim.FileIdx].Text]) + 'diff' + LineEnding + Diffs[Claim.FileIdx].Text + LineEnding +
          TildeFence([Diffs[Claim.FileIdx].Text])
      else
        EvidenceNote := 'Use your read tools on the checkout: read the code at that location and its callers.';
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
          if not SecondOpinionDecision(PriorKind, ConfirmerName, FamilyTable, Profiles,
            Opt.AllowExternal, Chosen, NewKind, FamErr) then
          begin
            Verdicts[ci].Kind := NewKind;
            if FamErr <> '' then
            begin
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
          Exit;
        end;
        if RunLadder(Stages[si].Id + ' ' + Claim.Loc, StageNames, Profiles, Acp, Opt.AllowExternal, RootDir,
          Prompt, StageModel, Stages[si].Effort, Stages[si].ExecProfile,
          Stages[si].Session, ClaimSess[ci], FileSess[Claim.FileIdx], SessPrefix, StTimeout, StTurns,
          SessSeq, Log, Res, Used, Own, laVerdict, FormatErrors) then
        begin
          FlushLog;
          AddTokens;
          ClaimSess[ci] := Own;
          Verdict := ParseVerdict(Res.Text);
          if Claim.FileIdx >= 0 then
            DetEvidence := ScannerFor(Diffs[Claim.FileIdx].Name) + LineEnding + EvidenceNote
          else
            DetEvidence := EvidenceNote;
          if (Verdict.Kind = 'CONFIRMED') and ConfirmedContradictsEvidence(Verdict.Note, DetEvidence) then
          begin
            Verdict.Kind := 'REFUTED';
            Verdict.Note := 'evidência determinística contradiz o veredito';
          end;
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
          Verdicts[ci].Kind := 'UNVERIFIABLE';
          Verdicts[ci].Note := PhasedVerdictNoAnswer + ': ' + Copy(Res.ErrMsg, 1, 100);
          ClaimHist[ci] := ClaimHist[ci] + Stages[si].Id + ': (call failed)' + LineEnding;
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
      Status := 'failed'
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

    { report }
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
    ClosedFormat := (Status = 'failed') and (Length(All) = 0) and (FormatErrors > 0);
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
    WritePhasedReviewReportIfRequested(Opt, MxRun, Status, FilesTaken, Dropped, Confirmed, Refuted,
      Unverif, FormatErrors, All, Verdicts, VerdictProf, VerdictStage, TextErr);
  finally
    Log.Free;
    SkipLog.Free;
    DeniedAll.Free;
    FreeAndNil(GCallDurations);
  end;
end;


{ Pre-PR local mode: diff Opt.Base...HEAD via kp-diff-prep; no gh (#233). }
function RunBaseCore(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer; var Flushed: Integer): Boolean;
var
  Opt: TPhasedOptions;
  RepoDir, RootDir, BinDir, Combined, Msg, Grounding, Scanner, ScanOne, CrAbs, ErrMsg, PassID,
    BaseSHA, HeadSHA, RepoIdentity, Title, Target, Diff, Detail, MatrixPath, StartedAt, CodeReviewBin,
    CodeReviewCov, ReceiptDetail, PrepJSONPath, PrepJSONBody, PrepTmpDir, PrepTmpErr, Transport, Info,
    SessPrefix, Status, CljTier0Cov, PhasedLLMCov, SemDir, SemJson, ScanDir, ScanJson: string;
  Code, i, TimeoutS, MaxTurns, MaxFiles, MaxClaims, MaxFileBytes, SessSeq: Integer;
  Files: TChangedFiles;
  Isolated: TIsolatedFiles;
  Diffs: TFileDiffs;
  Profiles: TProfileList;
  Names, ScanNames, ScanTexts: TStrArr;
  Stages: TStageList;
  Data: TJSONData;
  Prep: TJSONObject;
  PrepSL: TStringList;
  PrepBin, DiffFail: string;
  TierIn: TReviewTier0Input;
  TierRes: TReviewTier0Result;
  DiffReady: Boolean;
  Acp: TAcpHelper;
  MxRun: TPhasedMatrixRun;
  MatrixFailed: Boolean;

  procedure FlushErr;
  begin
    if Length(TextErr) > Flushed then
    begin
      Write(StdErr, Copy(TextErr, Flushed + 1, MaxInt));
      Flush(StdErr);
      Flushed := Length(TextErr);
    end;
  end;

begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  Data := nil;
  Opt := ParsePhasedArgs(Args);
  if Opt.Help then
  begin
    TextOut := PhasedUsage;
    Exit;
  end;
  if Opt.UsageError then
  begin
    TextErr := Opt.UsageMsg + LineEnding + PhasedUsage;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Trim(Opt.Base) = '' then
  begin
    TextErr := 'kp-review-phased: --base obrigatório (ref git)' + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Opt.Base[1] = '-' then
  begin
    TextErr := 'kp-review-phased: --base não pode começar com hífen' + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if (Opt.Repo <> '') and (not IsRepoSlug(Opt.Repo)) then
  begin
    TextErr := 'kp-review-phased: --repo deve ser OWNER/REPO (letras, dígitos, ., _ e -)' + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;

  BinDir := KpGetenv('KP_BIN');
  if BinDir <> '' then
    RepoDir := ExpandFileName(BinDir + DirectorySeparator + '..')
  else
  begin
    RepoDir := ResolveRepoRoot(Argv0);
    BinDir := IncludeTrailingPathDelimiter(RepoDir) + 'bin';
  end;
  RootDir := ReviewRoot(RepoDir);
  GRedactBin := LocateGoBinary('kp-redact', 'KP_REDACT_BIN', RepoDir, Argv0);
  if not ResolveTransport(Transport, Msg) then
  begin
    TextErr := Msg + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  TimeoutS := EnvInt('KP_REVIEW_PHASED_TIMEOUT', 900);
  MaxTurns := EnvInt('KP_REVIEW_PHASED_MAX_TURNS', 12);
  MaxFiles := EnvInt('KP_REVIEW_PHASED_MAX_FILES', 12);
  MaxClaims := EnvInt('KP_REVIEW_PHASED_MAX_CLAIMS', 8);
  MaxFileBytes := EnvInt('KP_REVIEW_PHASED_MAX_FILE_BYTES', 60000);
  if not SetupLadder(Opt, Profiles, Names, Msg) then
  begin
    TextErr := Msg + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;

  PassID := Opt.PassID;
  if PassID = '' then
    PassID := NowPassID;
  SessPrefix := 'kp-' + SafeIdPart(PassID, 32) + '-b' + IntToStr(GetProcessID);
  SessSeq := 0;
  CljTier0Cov := '';
  PhasedLLMCov := '';
  Acp := nil;
  MatrixFailed := False;
  TextErr := TextErr + 'kp-review-phased: pass_id=' + PassID +
    ' (re-run the same command after fixes — round-trip #212)' + LineEnding;
  TextErr := TextErr + '=== kp-review-phased: modo --base (' + Opt.Base + ') ===' + LineEnding;

  PrepBin := LocateGoBinary('kp-diff-prep', 'KP_DIFF_PREP_BIN', RepoDir, Argv0);
  if PrepBin = '' then
  begin
    TextErr := TextErr + 'kp-review-phased: kp-diff-prep não encontrado (compile go/kp-diff-prep ou ' +
      'defina KP_DIFF_PREP_BIN)' + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  if Opt.DiffOnly then
  begin
    if Opt.Repo <> '' then
      RunCapture(PrepBin, ['--root', RootDir, '--base', Opt.Base, '--repo', Opt.Repo, '--diff-only'], 120000,
        Combined, Code)
    else
      RunCapture(PrepBin, ['--root', RootDir, '--base', Opt.Base, '--diff-only'], 120000, Combined, Code);
  end
  else if Opt.Repo <> '' then
    RunCapture(PrepBin, ['--root', RootDir, '--base', Opt.Base, '--repo', Opt.Repo], 120000, Combined, Code)
  else
    RunCapture(PrepBin, ['--root', RootDir, '--base', Opt.Base], 120000, Combined, Code);
  if (Code <> 0) or (Pos('{', Combined) = 0) then
  begin
    TextErr := TextErr + 'kp-review-phased: kp-diff-prep falhou (rc=' + IntToStr(Code) + '): ' +
      Copy(Trim(Combined), 1, 400) + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  PrepJSONBody := Copy(Combined, Pos('{', Combined), MaxInt);
  try
    try
      Data := GetJSON(PrepJSONBody);
    except
      Data := nil;
    end;
    if not (Data is TJSONObject) then
    begin
      TextErr := TextErr + 'kp-review-phased: resposta do kp-diff-prep inválida' + LineEnding;
      ExitCode := ExitPhasedFail;
      Exit(False);
    end;
    Prep := TJSONObject(Data);
    Grounding := Prep.Get('grounding', GroundingFull);
    BaseSHA := Prep.Get('base_sha', '');
    HeadSHA := Prep.Get('head_sha', '');
    RepoIdentity := Prep.Get('repo_identity', '');
    Files := ParsePrepChangedFiles(Prep.Find('changed_files', jtArray) as TJSONArray);
    Isolated := ParseIsolatedFiles(Prep.Find('isolated_files'));
    if not Prep.Get('ok', False) then
    begin
      TextErr := TextErr + 'kp-review-phased: grounding: ' + Prep.Get('error_code', 'checkout_missing') + ': ' +
        Prep.Get('error_detail', '') + LineEnding;
      ExitCode := ExitPhasedUsage;
      Exit(False);
    end;
  finally
    Data.Free;
  end;
  if not MakePrivateTempDir('kp-diff-prep', PrepTmpDir, PrepTmpErr) then
  begin
    TextErr := TextErr + 'kp-review-phased: não foi possível criar diretório temporário para diff prep: ' +
      PrepTmpErr + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  try
  PrepJSONPath := IncludeTrailingPathDelimiter(PrepTmpDir) + 'prep.json';
  PrepSL := TStringList.Create;
  try
    PrepSL.Text := PrepJSONBody;
    PrepSL.SaveToFile(PrepJSONPath);
  except
    TextErr := TextErr + 'kp-review-phased: não foi possível gravar diff json temporário' + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  PrepSL.Free;
  StartedAt := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"', LocalTimeToUniversal(Now));
  CodeReviewCov := 'not_applicable';
  CodeReviewBin := '';
  if Opt.DiffOnly then
    TextErr := TextErr + 'kp-review-phased: AVISO — --diff-only (grounding=diff_only); ' +
      'validação de checkout/repo desabilitada.' + LineEnding;
  TextErr := TextErr + 'repo_identity: ' + RepoIdentity + LineEnding +
    'base_sha: ' + BaseSHA + LineEnding + 'head_sha: ' + HeadSHA + LineEnding +
    FormatIsolatedFiles(Isolated);
  FlushErr;

  TextErr := TextErr + LineEnding +
    '=== kp-review-phased: Estágio 1 (kp-code-review determinístico, por arquivo alterado) ===' +
    LineEnding;
  SetLength(ScanNames, 0);
  SetLength(ScanTexts, 0);
  Scanner := '';
  if Opt.DiffOnly then
    TextErr := TextErr + '[kp-review-phased: estágio 1 omitido — --diff-only]' + LineEnding
  else
  begin
    SemDir := '';
    SemJson := '';
    ScanDir := '';
    ScanJson := '';
    if not BeginCodeReviewSemgrepJson(SemDir, ErrMsg) then
      SemDir := '';
    if not BeginCodeReviewScannerJson(ScanDir, ErrMsg) then
      ScanDir := '';
    try
      ArmTrustedRuffConfig(RootDir, BaseSHA);
      ArmTrustedReviewConfig(RootDir, BaseSHA);
      for i := 0 to High(Files) do
      begin
        if ChangedFileRemoved(Files[i]) then
        begin
          Scanner := Scanner + '[kp-review-phased: ' + Files[i].Filename +
            ' removido no diff, pulando scanner]' + LineEnding;
          Continue;
        end;
        if not RunKpBin('kp-code-review', Argv0, 'KP_CODE_REVIEW_BIN', [IncludeTrailingPathDelimiter(RootDir) +
          Files[i].Filename], 300000, CrAbs, ScanOne, Code, ErrMsg) then
        begin
          CodeReviewCov := 'failed';
          CodeReviewBin := CrAbs;
          if not WriteBaseModeReceipt(Opt, RepoDir, Argv0, RootDir, RepoIdentity, BaseSHA, HeadSHA, StartedAt,
            PrepBin, CodeReviewBin, CodeReviewCov, CljTier0Cov, PhasedLLMCov, PrepJSONPath, ReceiptDetail) then
            TextErr := TextErr + 'kp-review-phased: ' + ReceiptDetail + LineEnding;
          TextOut := TextOut + ErrMsg + LineEnding;
          TextErr := TextErr + ErrMsg + LineEnding;
          FlushErr;
          ExitCode := ExitPhasedFail;
          Exit(False);
        end;
        MergeSemgrepJson(SemJson, TakeCodeReviewSemgrepJson(SemDir));
        MergeScannerJson(ScanJson, TakeCodeReviewScannerJson(ScanDir));
        CodeReviewCov := 'completed';
        CodeReviewBin := CrAbs;
        Scanner := Scanner + 'kp-bin: kp-code-review `' + CrAbs + '`' + LineEnding;
        SetLength(ScanNames, Length(ScanNames) + 1);
        SetLength(ScanTexts, Length(ScanTexts) + 1);
        ScanNames[High(ScanNames)] := Files[i].Filename;
        ScanTexts[High(ScanTexts)] := ScanOne;
        Scanner := Scanner + ScanOne + LineEnding;
      end;
    finally
      DisarmTrustedRuffConfig;
      DisarmTrustedReviewConfig;
      FinishCodeReviewSemgrepJson(SemDir);
      FinishCodeReviewScannerJson(ScanDir);
    end;
  end;
  TextErr := TextErr + Scanner;
  FlushErr;

  Target := '';
  for i := 0 to High(Files) do
  begin
    if ChangedFileRemoved(Files[i]) then
      Continue;
    if Target <> '' then
      Target := Target + ' ';
    Target := Target + Files[i].Filename;
  end;
  if RepoIdentity = '' then
    RepoIdentity := Opt.Repo;
  if RepoIdentity = '' then
    RepoIdentity := 'local';
  Title := SanitizeOneLine('base ' + Opt.Base, 200);
  { Best effort. An empty or failed diff still reaches tier-0, with surface_* absent.
    The run fails only when tier-0 asks to escalate and the diff is still unavailable. }
  DiffReady := RunCapture('git', ['-C', RootDir, 'diff', Opt.Base + '...HEAD'], 120000, Diff, Code) and
    (Code = 0) and (Trim(Diff) <> '');
  if not DiffReady then
  begin
    DiffFail := 'kp-review-phased: git diff ' + Opt.Base + '...HEAD falhou (rc=' + IntToStr(Code) +
      '): ' + Copy(Trim(Diff), 1, 300);
    Diff := '';
    TextErr := TextErr + 'kp-review-phased: AVISO — diff indisponível; tier-0 segue sem surface_*' + LineEnding;
  end
  else
    TextErr := TextErr + 'diff: ' + IntToStr(Length(Diff)) + ' bytes' + LineEnding;
  TierIn.ScannerText := Scanner;
  TierIn.SemgrepJson := SemJson;
  TierIn.ScannerJson := ScanJson;
  TierIn.PRNumber := '';
  TierIn.PRRepo := RepoIdentity;
  TierIn.PRTitle := Title;
  TierIn.TargetPath := Target;
  TierIn.RootDir := RootDir;
  TierIn.DiffText := Diff;
  TextErr := TextErr + LineEnding + '=== kp-review-phased: Estágio 1.5 (tier-0 CLJ Remora externo) ===' +
    LineEnding;
  RunReviewCljTier0(Argv0, TierIn, TierRes);
  TextErr := TextErr + TierRes.Summary + LineEnding;
  FlushErr;
  if ReviewTier0SkipRequested then
    CljTier0Cov := 'not_applicable'
  else if TierRes.Tier0Source = 'remora' then
    CljTier0Cov := 'completed'
  else if TierRes.Tier0Source = 'unavailable' then
    CljTier0Cov := 'failed'
  else
    CljTier0Cov := 'not_applicable';
  if TierRes.StrictBlocked then
  begin
    TextErr := TextErr + 'kp-review-phased: KP_REVIEW_CLJ_REQUIRED=1 e tier-0 indisponível' + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;

  if not TierRes.EscalateLLM then
  begin
    TextOut := FormatReviewTier0Report(TierRes);
    TextErr := TextErr + '- **subject:** base ' + Opt.Base + ' ' + RepoIdentity + LineEnding +
      '- **grounding:** ' + Grounding + LineEnding + '- **base_sha:** ' + BaseSHA + LineEnding +
      '- **head_sha:** ' + HeadSHA + LineEnding;
    if not WriteBaseModeReceipt(Opt, RepoDir, Argv0, RootDir, RepoIdentity, BaseSHA, HeadSHA, StartedAt,
      PrepBin, CodeReviewBin, CodeReviewCov, CljTier0Cov, PhasedLLMCov, PrepJSONPath, ReceiptDetail) then
    begin
      TextErr := TextErr + 'kp-review-phased: ' + ReceiptDetail + LineEnding;
      ExitCode := ExitPhasedFail;
      Exit(False);
    end;
    if Trim(Opt.ReceiptPath) <> '' then
      TextErr := TextErr + 'kp-review-phased: receipt JSON: ' + Opt.ReceiptPath + LineEnding;
    Exit;
  end;
  if not DiffReady then
  begin
    TextErr := TextErr + DiffFail + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;

  MatrixPath := DefaultMatrixPath(RepoDir, Argv0, 'base');
  if not LoadStageMatrix(MatrixPath, Stages, Detail) or not CheckMatrixSubject(Stages, 'base', Detail) then
  begin
    TextErr := TextErr + 'kp-review-phased: ' + Detail + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  Diffs := SplitDiffByFile(Diff);
  if not StartTransport(Transport, RepoDir, Argv0, Acp, Info, Msg) then
  begin
    TextErr := TextErr + 'kp-review-phased: ' + Msg + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  TextErr := TextErr + Info + LineEnding;
  MxRun.Mode := pmmBase;
  MxRun.SubjectRef := Opt.Base;
  MxRun.Repo := RepoIdentity;
  MxRun.Title := Title;
  MxRun.Grounding := Grounding;
  MxRun.PassID := PassID;
  MxRun.MatrixPath := MatrixPath;
  MxRun.Transport := Transport;
  MxRun.BaseSHA := BaseSHA;
  MxRun.HeadSHA := HeadSHA;
  MxRun.DiffLen := Length(Diff);
  MxRun.ReportHeading := '# kp-review-phased — pre-PR base review ladder (#233/#296)';
  MxRun.Isolated := Isolated;
  MxRun.SubjectBullet := '- **subject:** base ' + Opt.Base + ' ' + RepoIdentity + LineEnding +
    '- **base_sha:** ' + BaseSHA + LineEnding + '- **head_sha:** ' + HeadSHA + LineEnding;
  MxRun.PrLineExtra := 'base `' + Opt.Base + '` (' + RepoIdentity + ') | diff: ~' +
    IntToStr(Length(Diff) div 4) + ' tokens' + LineEnding + LineEnding;
  try
    ExecutePhasedMatrixStages(MxRun, Opt, RootDir, SessPrefix, Profiles, Names, Stages, Diffs,
      ScanNames, ScanTexts, Acp, TimeoutS, MaxTurns, MaxFiles, MaxClaims, MaxFileBytes, TextErr, Flushed,
      SessSeq, TextOut, Status, MatrixFailed);
    if MatrixFailed then
    begin
      PhasedLLMCov := 'failed';
      ExitCode := ExitPhasedFail;
      Result := False;
    end
    else
      PhasedLLMCov := 'completed';
  finally
    Acp.Free;
    Acp := nil;
  end;
  if not WriteBaseModeReceipt(Opt, RepoDir, Argv0, RootDir, RepoIdentity, BaseSHA, HeadSHA, StartedAt,
    PrepBin, CodeReviewBin, CodeReviewCov, CljTier0Cov, PhasedLLMCov, PrepJSONPath, ReceiptDetail) then
  begin
    TextErr := TextErr + 'kp-review-phased: ' + ReceiptDetail + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  if Trim(Opt.ReceiptPath) <> '' then
    TextErr := TextErr + 'kp-review-phased: receipt JSON: ' + Opt.ReceiptPath + LineEnding;
  finally
    RemovePrivateTempDir(PrepTmpDir);
  end;
end;

function RunPhasedCore(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer; var Flushed: Integer): Boolean;
var
  Opt: TPhasedOptions;
  RepoDir, RootDir, BinDir, Title, Changed, Diff, Combined, Detail, Msg, Grounding,
    MatrixPath, SessPrefix, Scanner, ScanOne, Used, Own, Reason, Body, PassID, Target,
    Status, StageModel, EvidenceNote, Transport, Info, PriorText, TokLine, CrAbs, ErrMsg, HeadSHA,
    PrBaseSHA,
    SemDir, SemJson, ScanDir, ScanJson: string;
  Code, i, j, si, ci, UsageCalls, LogShown, TimeoutS, MaxTurns, MaxFiles, MaxClaims, MaxFileBytes, FilesTaken, Dropped,
    OkCalls, FailCalls, FormatErrors, ConsentDenied, SessSeq, Confirmed, Refuted, Unverif, InDiffCount,
    OutDiffCount, Tmp, StTimeout, StTurns, SumPrompt, SumCached, SumComp: Integer;
  Valid: Boolean;
  Files: TChangedFiles;
  Diffs: TFileDiffs;
  EmptyClaims: TClaims;
  EmptyVerdicts: array of TVerdict;
  EmptyStrArr: TStrArr;
  DiffFail: string;
  DiffReady: Boolean;
  Profiles: TProfileList;
  Names, StageNames, ScanNames, ScanTexts, FileSess, ClaimSess, VerdictProf,
    VerdictStage: TStrArr;
  Stages: TStageList;
  TierIn: TReviewTier0Input;
  TierRes: TReviewTier0Result;
  Acp: TAcpHelper;
  NoClaim: TClaim;
  ClaimHist: TStrArr;
  MxRun: TPhasedMatrixRun;
  MatrixFailed: Boolean;

  procedure FlushErr;
  begin
    if Length(TextErr) > Flushed then
    begin
      Write(StdErr, Copy(TextErr, Flushed + 1, MaxInt));
      Flush(StdErr);
      Flushed := Length(TextErr);
    end;
  end;

begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  Acp := nil;
  MatrixFailed := False;
  SetLength(EmptyClaims, 0);
  SetLength(EmptyVerdicts, 0);
  SetLength(EmptyStrArr, 0);
  NoClaim.Loc := '';
  NoClaim.Severity := '';
  NoClaim.Text := '';
  NoClaim.FileIdx := -1;
  Opt := ParsePhasedArgs(Args);
  if Opt.Help then
  begin
    TextOut := PhasedUsage;
    Exit;
  end;
  if Opt.UsageError then
  begin
    TextErr := Opt.UsageMsg + LineEnding + PhasedUsage;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if not IsPositiveInt(Opt.PR) then
  begin
    TextErr := 'kp-review-phased: --pr obrigatório (número positivo); para uma issue use --issue' + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Opt.Repo = '' then
  begin
    TextErr := 'kp-review-phased: --repo obrigatório' + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if not IsRepoSlug(Opt.Repo) then
  begin
    TextErr := 'kp-review-phased: --repo deve ser OWNER/REPO (letras, dígitos, ., _ e -)' + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Which('gh') = '' then
  begin
    TextErr := 'kp-review-phased: gh não instalado' + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;

  if not ResolveTransport(Transport, Msg) then
  begin
    TextErr := 'kp-review-phased: ' + Msg + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;

  TimeoutS := EnvInt('KP_REVIEW_PHASED_TIMEOUT', 900);
  MaxTurns := EnvInt('KP_REVIEW_PHASED_MAX_TURNS', 12);
  MaxFiles := EnvInt('KP_REVIEW_PHASED_MAX_FILES', 12);
  MaxClaims := EnvInt('KP_REVIEW_PHASED_MAX_CLAIMS', 8);
  MaxFileBytes := EnvInt('KP_REVIEW_PHASED_MAX_FILE_BYTES', 60000);

  BinDir := KpGetenv('KP_BIN');
  if BinDir <> '' then
    RepoDir := ExpandFileName(BinDir + DirectorySeparator + '..')
  else
  begin
    RepoDir := ResolveRepoRoot(Argv0);
    BinDir := IncludeTrailingPathDelimiter(RepoDir) + 'bin';
  end;
  RootDir := ReviewRoot(RepoDir);
  GRedactBin := LocateGoBinary('kp-redact', 'KP_REDACT_BIN', RepoDir, Argv0);

  if not SetupLadder(Opt, Profiles, Names, Msg) then
  begin
    TextErr := Msg + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;

  PassID := Opt.PassID;
  if PassID = '' then
    PassID := NowPassID;
  SessPrefix := 'kp-' + SafeIdPart(PassID, 32) + '-p' + IntToStr(GetProcessID);
  SessSeq := 0;
  TextErr := TextErr + 'kp-review-phased: pass_id=' + PassID +
    ' (re-run the same command after fixes — round-trip #212)' + LineEnding;

  TextErr := TextErr + '=== kp-review-phased: metadados do PR #' + Opt.PR + ' (' + Opt.Repo + ') ===' +
    LineEnding;
  if not RunCapture('gh', ['pr', 'view', Opt.PR, '--repo', Opt.Repo, '--json', 'title', '--jq', '.title'],
    60000, Title, Code) then
  begin
    { the error text of gh is not a title; the review goes on without one }
    TextErr := TextErr + 'kp-review-phased: AVISO — título do PR indisponível (gh rc=' + IntToStr(Code) + ')' + LineEnding;
    Title := '';
  end;
  Title := SanitizeOneLine(Title, 200);
  if not RunCapture('gh', ['api', 'repos/' + Opt.Repo + '/pulls/' + Opt.PR + '/files', '--paginate', '--jq',
    '.[] | "\(.status)\t\(.filename)"'], 120000, Changed, Code) then
  begin
    { the error text of gh must never be parsed as a list of changed files }
    TextErr := TextErr + 'kp-review-phased: gh api .../pulls/' + Opt.PR + '/files falhou (PR ou repositório inexistente, ou sem acesso): ' +
      Trim(Changed) + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  TextErr := TextErr + Changed;
  Files := ParseChangedFiles(Changed);
  FlushErr;

  if Opt.DiffOnly then
  begin
    Grounding := GroundingDiffOnly;
    TextErr := TextErr + 'kp-review-phased: AVISO — --diff-only (grounding=diff_only); ' +
      'sem checkout, a validação por leitura de código fica indisponível.' + LineEnding;
  end
  else
  begin
    Grounding := GroundingFull;
    if not GroundingCheck(RootDir, Opt.Repo, Opt.PR, Files, Detail) then
    begin
      TextErr := TextErr + 'kp-review-phased: grounding: ' + Detail + LineEnding;
      ExitCode := ExitPhasedUsage;
      Exit(False);
    end;
    if not RunCapture('git', ['-C', RootDir, 'rev-parse', 'HEAD'], 20000, HeadSHA, Code) then
      HeadSHA := '';
    PrBaseSHA := '';
    if RunCapture('gh', ['pr', 'view', Opt.PR, '--repo', Opt.Repo, '--json', 'baseRefOid',
      '--jq', '.baseRefOid'], 60000, PrBaseSHA, Code) and (Code = 0) then
      PrBaseSHA := Trim(PrBaseSHA)
    else
      PrBaseSHA := '';
  end;

  { Stage 1: deterministic scanner per changed file }
  TextErr := TextErr + LineEnding +
    '=== kp-review-phased: Estágio 1 (kp-code-review determinístico, por arquivo alterado) ===' +
    LineEnding;
  SetLength(ScanNames, 0);
  SetLength(ScanTexts, 0);
  Scanner := '';
  if Opt.DiffOnly then
    TextErr := TextErr + '[kp-review-phased: estágio 1 omitido — --diff-only]' + LineEnding
  else
  begin
    SemDir := '';
    SemJson := '';
    ScanDir := '';
    ScanJson := '';
    if not BeginCodeReviewSemgrepJson(SemDir, ErrMsg) then
      SemDir := '';
    if not BeginCodeReviewScannerJson(ScanDir, ErrMsg) then
      ScanDir := '';
    try
      ArmTrustedRuffConfig(RootDir, PrBaseSHA);
      ArmTrustedReviewConfig(RootDir, PrBaseSHA);
      for i := 0 to High(Files) do
      begin
        if ChangedFileRemoved(Files[i]) then
        begin
          Scanner := Scanner + '[kp-review-phased: ' + Files[i].Filename +
            ' removido no PR, pulando scanner]' + LineEnding;
          Continue;
        end;
        if not RunKpBin('kp-code-review', Argv0, 'KP_CODE_REVIEW_BIN', [IncludeTrailingPathDelimiter(RootDir) +
          Files[i].Filename], 300000, CrAbs, ScanOne, Code, ErrMsg) then
        begin
          TextOut := TextOut + ErrMsg + LineEnding;
          TextErr := TextErr + ErrMsg + LineEnding;
          FlushErr;
          ExitCode := ExitPhasedFail;
          Exit(False);
        end;
        MergeSemgrepJson(SemJson, TakeCodeReviewSemgrepJson(SemDir));
        MergeScannerJson(ScanJson, TakeCodeReviewScannerJson(ScanDir));
        Scanner := Scanner + 'kp-bin: kp-code-review `' + CrAbs + '`' + LineEnding;
        SetLength(ScanNames, Length(ScanNames) + 1);
        SetLength(ScanTexts, Length(ScanTexts) + 1);
        ScanNames[High(ScanNames)] := Files[i].Filename;
        ScanTexts[High(ScanTexts)] := ScanOne;
        Scanner := Scanner + ScanOne + LineEnding;
      end;
    finally
      DisarmTrustedRuffConfig;
      DisarmTrustedReviewConfig;
      FinishCodeReviewSemgrepJson(SemDir);
      FinishCodeReviewScannerJson(ScanDir);
    end;
  end;
  TextErr := TextErr + Scanner;
  FlushErr;

  { Stage 1.5: tier-0 CLJ. The diff is fetched first so the manifest can count surfaces.
    A failed or empty diff is best-effort: tier-0 still runs and surface_* stays absent.
    The review fails only when tier-0 asks to escalate and the diff is still unavailable. }
  TextErr := TextErr + LineEnding + '=== kp-review-phased: obtendo diff completo real ===' + LineEnding;
  DiffReady := RunCapture('gh', ['pr', 'diff', Opt.PR, '--repo', Opt.Repo], 120000, Diff, Code) and
    (Code = 0) and (Trim(Diff) <> '');
  if not DiffReady then
  begin
    DiffFail := 'kp-review-phased: gh pr diff falhou (rc=' + IntToStr(Code) + '): ' +
      Copy(Trim(Diff), 1, 300);
    Diff := '';
    TextErr := TextErr + 'kp-review-phased: AVISO — diff indisponível; tier-0 segue sem surface_*' + LineEnding;
  end
  else
    TextErr := TextErr + 'diff: ' + IntToStr(Length(Diff)) + ' bytes (~' + IntToStr(Length(Diff) div 4) +
      ' tokens, heurística 4B/token)' + LineEnding;
  Target := '';
  for i := 0 to High(Files) do
  begin
    if i > 0 then
      Target := Target + ' ';
    Target := Target + Files[i].Filename;
  end;
  TierIn.ScannerText := Scanner;
  TierIn.SemgrepJson := SemJson;
  TierIn.ScannerJson := ScanJson;
  TierIn.PRNumber := Opt.PR;
  TierIn.PRRepo := Opt.Repo;
  TierIn.PRTitle := Title;
  TierIn.TargetPath := Target;
  TierIn.RootDir := RootDir;
  TierIn.DiffText := Diff;
  TextErr := TextErr + LineEnding + '=== kp-review-phased: Estágio 1.5 (tier-0 CLJ Remora externo) ===' +
    LineEnding;
  RunReviewCljTier0(Argv0, TierIn, TierRes);
  TextErr := TextErr + TierRes.Summary + LineEnding;
  FlushErr;
  if TierRes.StrictBlocked then
  begin
    TextErr := TextErr + 'kp-review-phased: KP_REVIEW_CLJ_REQUIRED=1 e tier-0 indisponível' + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  if not TierRes.EscalateLLM then
  begin
    MxRun.Mode := pmmPr;
    MxRun.SubjectRef := Opt.PR;
    MxRun.Repo := Opt.Repo;
    MxRun.PassID := PassID;
    MxRun.HeadSHA := HeadSHA;
    MxRun.Transport := Transport;
    WritePhasedReviewReportIfRequested(Opt, MxRun, 'tier0_only', 0, 0, 0, 0, 0, 0, EmptyClaims, EmptyVerdicts,
      EmptyStrArr, EmptyStrArr, TextErr);
    TextOut := FormatReviewTier0Report(TierRes);
    Exit;
  end;
  if not DiffReady then
  begin
    TextErr := TextErr + DiffFail + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;

  { the question matrix: what is asked, with which skill / model / profile / effort / session.
    Only needed once we escalate to the harness, so tier-0 outcomes never depend on it. }
  MatrixPath := DefaultMatrixPath(RepoDir, Argv0, 'pr');
  if not LoadStageMatrix(MatrixPath, Stages, Msg) or not CheckMatrixSubject(Stages, 'pr', Msg) then
  begin
    TextErr := TextErr + 'kp-review-phased: ' + Msg + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;

  Diffs := SplitDiffByFile(Diff);
  FlushErr;

  if not StartTransport(Transport, RepoDir, Argv0, Acp, Info, Msg) then
  begin
    TextErr := TextErr + 'kp-review-phased: ' + Msg + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  TextErr := TextErr + Info + LineEnding;

  MxRun.Mode := pmmPr;
  MxRun.SubjectRef := Opt.PR;
  MxRun.Repo := Opt.Repo;
  MxRun.Title := Title;
  MxRun.Grounding := Grounding;
  MxRun.PassID := PassID;
  MxRun.MatrixPath := MatrixPath;
  MxRun.Transport := Transport;
  MxRun.BaseSHA := '';
  MxRun.HeadSHA := HeadSHA;
  MxRun.DiffLen := Length(Diff);
  MxRun.ReportHeading := '# kp-review-phased — strong PR review ladder (#212)';
  MxRun.SubjectBullet := '- **subject:** PR #' + Opt.PR + ' ' + Opt.Repo + LineEnding;
  MxRun.PrLineExtra := 'PR: `' + Title + '` (#' + Opt.PR + ', ' + Opt.Repo + ') | diff: ~' +
    IntToStr(Length(Diff) div 4) + ' tokens' + LineEnding + LineEnding;
  try
    ExecutePhasedMatrixStages(MxRun, Opt, RootDir, SessPrefix, Profiles, Names, Stages, Diffs,
      ScanNames, ScanTexts, Acp, TimeoutS, MaxTurns, MaxFiles, MaxClaims, MaxFileBytes, TextErr, Flushed,
      SessSeq, TextOut, Status, MatrixFailed);
    if MatrixFailed then
    begin
      ExitCode := ExitPhasedFail;
      Result := False;
    end;
  finally
    Acp.Free;
    Acp := nil;
  end;

  if (Opt.BaselineReport <> '') and Result then
  begin
    if not CompareBaselineReport(Opt.BaselineReport, TextOut, Msg) then
    begin
      TextErr := TextErr + Msg + LineEnding;
      ExitCode := ExitPhasedFail;
      Exit(False);
    end;
    TextErr := TextErr + Msg + LineEnding;
    TextOut := TextOut + LineEnding + '> ' + Msg + LineEnding;
  end;
end;

{ Progress is streamed to stderr as the run advances (a run of many harness calls takes
  minutes: the operator must see what is running). The text still owed at the end is what
  the core did not flush. }
function RunPhased(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  Flushed: Integer;
  Pre: TPhasedOptions;
begin
  Flushed := 0;
  ResetNoToolsTiers;
  GSkillAbort := '';
  Pre := ParsePhasedArgs(Args);
  if (not Pre.UsageError) and (Pre.Issue <> '') and (Pre.PR <> '') then
  begin
    TextOut := '';
    TextErr := 'kp-review-phased: --pr e --issue são excludentes' + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  { the dispatcher says which command was typed; explicit flags win }
  if (not Pre.UsageError) and (Pre.Issue = '') and (Pre.PR = '') and (Pre.Base = '') and
    (KpGetenv('KP_INVOKED_AS') = 'kp-validate-phased') then
    Result := RunPortsCore(Args, Argv0, TextOut, TextErr, ExitCode, Flushed)
  else if (not Pre.UsageError) and ((Pre.Issue <> '') or ((Pre.PR = '') and (Pre.Base = '') and
    (KpGetenv('KP_INVOKED_AS') = 'kp-issue-triage'))) then
    Result := RunIssueCore(Args, Argv0, TextOut, TextErr, ExitCode, Flushed)
  else if (not Pre.UsageError) and (Pre.Base <> '') then
    Result := RunBaseCore(Args, Argv0, TextOut, TextErr, ExitCode, Flushed)
  else
    Result := RunPhasedCore(Args, Argv0, TextOut, TextErr, ExitCode, Flushed);
  TextErr := Copy(TextErr, Flushed + 1, MaxInt);
end;

finalization
  FreeAndNil(GNoTools);

end.
