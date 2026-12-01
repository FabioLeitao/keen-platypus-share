unit kpphasedpr;

{$mode objfpc}{$H+}

{ The PR and base modes (--pr, --base) and the trusted config copied from the base ref.
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, kpreviewgrounding;

procedure ArmTrustedReviewConfig(const Repo, Ref: string);
procedure DisarmTrustedReviewConfig;
procedure DisarmTrustedRuffConfig;
function RunBaseCore(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer; var Flushed: Integer): Boolean;
function RunPhasedCore(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer; var Flushed: Integer): Boolean;

implementation

uses
  fpjson, jsonparser, DateUtils, kpcommon, kpcodereview, kpharnessacp, kpreviewtier0, kpsecuretemp,
  kpsqlitero, kpphasedlog, kpphasedrefusal, kptier0state, kpphasedclaims, kpphasedargs, kpphasedprofiles,
  kpphaseddiff, kpphasedmatrix, kpphasedcall, kpphasedoutcome, kpphasedreport, kpphasedhistory, kpphasedrun, kpphasedstage1,
  kpphasedstage1pool, kpphasedrunstate;

var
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

function RunBaseCore(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer; var Flushed: Integer): Boolean;
var
  T0Tick: QWord;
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
    SetPhasedRefusal(RefUsageError, '--base');
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Opt.Base[1] = '-' then
  begin
    TextErr := 'kp-review-phased: --base não pode começar com hífen' + LineEnding;
    SetPhasedRefusal(RefUsageError, '--base');
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if (Opt.Repo <> '') and (not IsRepoSlug(Opt.Repo)) then
  begin
    TextErr := 'kp-review-phased: --repo deve ser OWNER/REPO (letras, dígitos, ., _ e -)' + LineEnding;
    SetPhasedRefusal(RefUsageError, '--repo');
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
  if not RequireFamilyTable(RepoDir, Argv0, TextErr, ExitCode) then
    Exit(False);
  GRedactBin := LocateGoBinary('kp-redact', 'KP_REDACT_BIN', RepoDir, Argv0);
  if not ResolveTransport(Transport, Msg) then
  begin
    TextErr := Msg + LineEnding;
    SetPhasedRefusal(RefConfigError);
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
    SetPhasedRefusal(RefConfigError);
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
    SetPhasedRefusal(RefPrepFailed);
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
    SetPhasedRefusal(RefPrepFailed);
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
      SetPhasedRefusal(RefPrepFailed);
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
      SetPhasedRefusal(GroundingRefusalReason(Prep.Get('error_code', 'checkout_missing')));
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
    SetPhasedRefusal(RefPrepFailed);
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
    SetPhasedRefusal(RefPrepFailed);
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

  PhasedLogSetStage('stage1');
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
          SetPhasedRefusal(RefStage1Failed);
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
  PhasedLogSetStage('stage2');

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
  { 5.25: the classified scanner findings of stage 1 become signals of the report }
  MxRun.ScannerSignals := ScannerSignalsFromManifest(BuildReviewManifest(TierIn));
  TextErr := TextErr + LineEnding + '=== kp-review-phased: Estágio 1.5 (tier-0 CLJ Remora externo) ===' +
    LineEnding;
  T0Tick := GetTickCount64;
  PhasedLogSetStage('tier0');
  RunReviewCljTier0(Argv0, TierIn, TierRes);
  PhasedLogSetStage('stage2');
  NoteTier0Of(TierRes, Int64(GetTickCount64 - T0Tick), MxRun);
  TextErr := TextErr + TierRes.Summary + LineEnding;
  FlushErr;
  { 5.28, contract 5: absent is not_installed, unlicensed not_authorized; the verdict stays incomplete }
  CljTier0Cov := Tier0ReceiptCoverage(MxRun.Tier0State);
  if TierRes.StrictBlocked then
  begin
    TextErr := TextErr + 'kp-review-phased: KP_REVIEW_CLJ_REQUIRED=1 e tier-0 indisponível' + LineEnding;
    SetPhasedRefusal(RefTier0Required);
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
    SetPhasedRefusal(RefDiffUnavailable);
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;

  MatrixPath := DefaultMatrixPath(RepoDir, Argv0, 'base');
  if not LoadStageMatrix(MatrixPath, Stages, Detail) or not CheckMatrixSubject(Stages, 'base', Detail) then
  begin
    TextErr := TextErr + 'kp-review-phased: ' + Detail + LineEnding;
    SetPhasedRefusal(RefConfigError);
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  Diffs := SplitDiffByFile(Diff);
  if not StartTransport(Transport, RepoDir, Argv0, Acp, Info, Msg) then
  begin
    TextErr := TextErr + 'kp-review-phased: ' + Msg + LineEnding;
    SetPhasedRefusal(RefToolMissing, 'harness');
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
  T0Tick: QWord;
  Opt: TPhasedOptions;
  RepoDir, RootDir, BinDir, Title, Changed, Diff, Combined, Detail, Msg, Grounding,
    MatrixPath, SessPrefix, Scanner, ScanOne, Used, Own, Reason, Body, PassID, Target,
    Status, StageModel, EvidenceNote, Transport, Info, PriorText, TokLine, CrAbs, ErrMsg, HeadSHA,
    PrBaseSHA,
    SemJson, ScanJson, S1Root, S1Err: string;
  S1Total, S1Scanned, S1Failed: Integer;
  S1Paths: TStrArr;
  S1Idx: array of Integer;
  S1Res: TStage1JobResults;
  S1Ok, S1Cut: Boolean;
  S1Unans: TUnansweredList;
  Code, i, j, si, ci, UsageCalls, LogShown, TimeoutS, MaxTurns, MaxFiles, MaxClaims, MaxFileBytes, FilesTaken, Dropped,
    OkCalls, FailCalls, FormatErrors, ConsentDenied, SessSeq, Confirmed, Refuted, Unverif, InDiffCount,
    OutDiffCount, Tmp, StTimeout, StTurns, SumPrompt, SumCached, SumComp: Integer;
  Valid: Boolean;
  Files: TChangedFiles;
  Diffs: TFileDiffs;
  EmptyClaims: TClaims;
  EmptyVerdicts: array of TVerdict;
  T0Extras: TPhasedReportExtras;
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
  TitleStdErr, ChangedStdErr, BaseStdErr, DiffStdErr: string;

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
    SetPhasedRefusal(RefUsageError, '--pr');
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Opt.Repo = '' then
  begin
    TextErr := 'kp-review-phased: --repo obrigatório' + LineEnding;
    SetPhasedRefusal(RefUsageError, '--repo');
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if not IsRepoSlug(Opt.Repo) then
  begin
    TextErr := 'kp-review-phased: --repo deve ser OWNER/REPO (letras, dígitos, ., _ e -)' + LineEnding;
    SetPhasedRefusal(RefUsageError, '--repo');
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Which('gh') = '' then
  begin
    TextErr := 'kp-review-phased: gh não instalado' + LineEnding;
    SetPhasedRefusal(RefToolMissing, 'gh');
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;

  if not ResolveTransport(Transport, Msg) then
  begin
    TextErr := 'kp-review-phased: ' + Msg + LineEnding;
    SetPhasedRefusal(RefConfigError);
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
  if not RequireFamilyTable(RepoDir, Argv0, TextErr, ExitCode) then
    Exit(False);
  GRedactBin := LocateGoBinary('kp-redact', 'KP_REDACT_BIN', RepoDir, Argv0);

  if not SetupLadder(Opt, Profiles, Names, Msg) then
  begin
    TextErr := Msg + LineEnding;
    SetPhasedRefusal(RefConfigError);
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
  if not RunCaptureStreams('gh', ['pr', 'view', Opt.PR, '--repo', Opt.Repo, '--json', 'title', '--jq', '.title'],
    60000, Title, TitleStdErr, Code) then
  begin
    { the error text of gh is not a title; the review goes on without one }
    TextErr := TextErr + 'kp-review-phased: AVISO — título do PR indisponível (gh rc=' + IntToStr(Code) + '): ' +
      Trim(TitleStdErr) + LineEnding;
    Title := '';
  end;
  Title := SanitizeOneLine(Title, 200);
  if not RunCaptureStreams('gh', ['api', 'repos/' + Opt.Repo + '/pulls/' + Opt.PR + '/files', '--paginate', '--jq',
    '.[] | "\(.status)\t\(.filename)"'], 120000, Changed, ChangedStdErr, Code) then
  begin
    { the error text of gh must never be parsed as a list of changed files }
    TextErr := TextErr + 'kp-review-phased: gh api .../pulls/' + Opt.PR + '/files falhou (PR ou repositório inexistente, ou sem acesso): ' +
      Trim(ChangedStdErr);
    if Trim(ChangedStdErr) = '' then
      TextErr := TextErr + ' ' + Trim(Changed);
    TextErr := TextErr + LineEnding;
    SetPhasedRefusal(RefGhFailed);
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
      SetPhasedRefusal(GroundingRefusalReason(Detail));
      ExitCode := ExitPhasedUsage;
      Exit(False);
    end;
    if not RunCapture('git', ['-C', RootDir, 'rev-parse', 'HEAD'], 20000, HeadSHA, Code) then
      HeadSHA := '';
    PrBaseSHA := '';
    if RunCaptureStreams('gh', ['pr', 'view', Opt.PR, '--repo', Opt.Repo, '--json', 'baseRefOid',
      '--jq', '.baseRefOid'], 60000, PrBaseSHA, BaseStdErr, Code) and (Code = 0) then
      PrBaseSHA := Trim(PrBaseSHA)
    else
      PrBaseSHA := '';
  end;

  { Stage 1: deterministic scanner per changed file }
  PhasedLogSetStage('stage1');
  TextErr := TextErr + LineEnding +
    '=== kp-review-phased: Estágio 1 (kp-code-review determinístico, por arquivo alterado) ===' +
    LineEnding;
  SetLength(ScanNames, 0);
  SetLength(ScanTexts, 0);
  Scanner := '';
  S1Total := 0;
  { 5.36: stage 1 always runs; without a checkout it reads the files at the head of the PR }
  S1Root := RootDir;
  S1Scanned := 0;
  if Opt.DiffOnly then
  begin
    if not Stage1FetchHeadFiles(Opt.Repo, Opt.PR, Files, S1Root, S1Err) then
      S1Root := '';
    if S1Err <> '' then
      TextErr := TextErr + 'kp-review-phased: AVISO — estágio 1 (--diff-only), não lidos na cabeça do PR:' +
        LineEnding + S1Err;
  end;
  { 5.36 (D5.36-17/18): one kp-code-review per file, up to KP_REVIEW_PHASED_STAGE1_PARALLEL at a time,
    joined here in file order (byte for byte the serial run); the deadline of the run bounds it }
  begin
    SemJson := '';
    ScanJson := '';
    for i := 0 to High(Files) do
      if not ChangedFileRemoved(Files[i]) then
      begin
        Inc(S1Total);
        if Opt.DiffOnly and ((S1Root = '') or not FileExists(IncludeTrailingPathDelimiter(S1Root) +
          Files[i].Filename)) then
          Continue;
        SetLength(S1Paths, Length(S1Paths) + 1);
        S1Paths[High(S1Paths)] := IncludeTrailingPathDelimiter(S1Root) + Files[i].Filename;
        SetLength(S1Idx, Length(S1Idx) + 1);
        S1Idx[High(S1Idx)] := i;
      end;
    try
      ArmTrustedRuffConfig(RootDir, PrBaseSHA);
      ArmTrustedReviewConfig(RootDir, PrBaseSHA);
      S1Ok := RunStage1Pool(Argv0, S1Paths, Stage1ParallelOf(KpGetenv('KP_REVIEW_PHASED_STAGE1_PARALLEL')),
        CrAbs, S1Res, S1Failed, S1Cut, ErrMsg);
    finally
      DisarmTrustedRuffConfig;
      DisarmTrustedReviewConfig;
    end;
    if not S1Ok then
    begin
      TextOut := TextOut + ErrMsg + LineEnding;
      TextErr := TextErr + ErrMsg + LineEnding;
      FlushErr;
      SetPhasedRefusal(RefStage1Failed);
      ExitCode := ExitPhasedFail;
      Exit(False);
    end;
    j := 0;
    for i := 0 to High(Files) do
    begin
      if ChangedFileRemoved(Files[i]) then
      begin
        Scanner := Scanner + '[kp-review-phased: ' + Files[i].Filename +
          ' removido no PR, pulando scanner]' + LineEnding;
        Continue;
      end;
      if (j > High(S1Idx)) or (S1Idx[j] <> i) then
      begin
        Scanner := Scanner + '[kp-review-phased: ' + Files[i].Filename +
          ' ilegível na cabeça do PR, não varrido]' + LineEnding;
        Continue;
      end;
      if S1Res[j].State <> sjOk then
      begin
        { cut by the deadline (D5.36-18): unanswered, never a finding }
        Scanner := Scanner + '[kp-review-phased: ' + Files[i].Filename +
          ' cortado pelo prazo da rodada, não varrido]' + LineEnding;
        SetLength(S1Unans, Length(S1Unans) + 1);
        S1Unans[High(S1Unans)].Stage := 'stage1';
        S1Unans[High(S1Unans)].Target := Files[i].Filename;
        S1Unans[High(S1Unans)].Reason := 'budget_exhausted';
        Inc(j);
        Continue;
      end;
      MergeSemgrepJson(SemJson, S1Res[j].SemgrepJson);
      MergeScannerJson(ScanJson, S1Res[j].ScannerJson);
      Scanner := Scanner + 'kp-bin: kp-code-review `' + CrAbs + '`' + LineEnding;
      SetLength(ScanNames, Length(ScanNames) + 1);
      SetLength(ScanTexts, Length(ScanTexts) + 1);
      ScanNames[High(ScanNames)] := Files[i].Filename;
      ScanTexts[High(ScanTexts)] := S1Res[j].Output;
      Scanner := Scanner + S1Res[j].Output + LineEnding;
      Inc(S1Scanned);
      Inc(j);
    end;
  end;
  { 5.36 (correction of the 1st real run): the LLM budget counts from the end of stage 1 }
  StartPhasedLlmBudget;
  TextErr := TextErr + Scanner;
  FlushErr;
  PhasedLogSetStage('stage2');

  { Stage 1.5: tier-0 CLJ. The diff is fetched first so the manifest can count surfaces.
    A failed or empty diff is best-effort: tier-0 still runs and surface_* stays absent.
    The review fails only when tier-0 asks to escalate and the diff is still unavailable. }
  TextErr := TextErr + LineEnding + '=== kp-review-phased: obtendo diff completo real ===' + LineEnding;
  DiffReady := RunCaptureStreams('gh', ['pr', 'diff', Opt.PR, '--repo', Opt.Repo], 120000, Diff, DiffStdErr, Code) and
    (Code = 0) and (Trim(Diff) <> '');
  if not DiffReady then
  begin
    DiffFail := 'kp-review-phased: gh pr diff falhou (rc=' + IntToStr(Code) + '): ' +
      Copy(Trim(DiffStdErr), 1, 300);
    if Trim(DiffStdErr) = '' then
      DiffFail := DiffFail + ' ' + Copy(Trim(Diff), 1, 300);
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
  TierIn.RootDir := S1Root;
  TierIn.DiffText := Diff;
  { 5.25: the classified scanner findings of stage 1 become signals of the report }
  MxRun.ScannerSignals := ScannerSignalsFromManifest(BuildReviewManifest(TierIn));
  TextErr := TextErr + LineEnding + '=== kp-review-phased: Estágio 1.5 (tier-0 CLJ Remora externo) ===' +
    LineEnding;
  T0Tick := GetTickCount64;
  PhasedLogSetStage('tier0');
  RunReviewCljTier0(Argv0, TierIn, TierRes);
  PhasedLogSetStage('stage2');
  NoteTier0Of(TierRes, Int64(GetTickCount64 - T0Tick), MxRun);
  TextErr := TextErr + TierRes.Summary + LineEnding;
  FlushErr;
  if TierRes.StrictBlocked then
  begin
    TextErr := TextErr + 'kp-review-phased: KP_REVIEW_CLJ_REQUIRED=1 e tier-0 indisponível' + LineEnding;
    SetPhasedRefusal(RefTier0Required);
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
    { 5.25: the tier-0 outcome (llm_not_run) goes to the history like any other }
    T0Extras.Stage2Ran := False;
    Stage1Record(Stage1StateOf(S1Scanned, S1Total), S1Scanned, S1Total, MxRun.ScannerSignals);
    RecordPhasedHistory(MxRun.Mode, MxRun.Repo, 'tier0_only', ComputeOutcome('tier0_only', nil, 0, 0, nil, Length(MxRun.Isolated)),
      T0Extras, TextErr);
    WritePhasedReviewReportIfRequested(Opt, MxRun, 'tier0_only', 0, 0, 0, 0, 0, 0, EmptyClaims, EmptyVerdicts,
      EmptyStrArr, EmptyStrArr, T0Extras, TextErr);
    TextOut := FormatReviewTier0Report(TierRes) + ChronicStdoutLine(T0Extras) + Stage1OutcomeLine;
    Exit;
  end;
  if not DiffReady then
  begin
    TextErr := TextErr + DiffFail + LineEnding;
    SetPhasedRefusal(RefDiffUnavailable);
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;

  { the question matrix: what is asked, with which skill / model / profile / effort / session.
    Only needed once we escalate to the harness, so tier-0 outcomes never depend on it. }
  MatrixPath := DefaultMatrixPath(RepoDir, Argv0, 'pr');
  if not LoadStageMatrix(MatrixPath, Stages, Msg) or not CheckMatrixSubject(Stages, 'pr', Msg) then
  begin
    TextErr := TextErr + 'kp-review-phased: ' + Msg + LineEnding;
    SetPhasedRefusal(RefConfigError);
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;

  Diffs := SplitDiffByFile(Diff);
  FlushErr;

  if not StartTransport(Transport, RepoDir, Argv0, Acp, Info, Msg) then
  begin
    TextErr := TextErr + 'kp-review-phased: ' + Msg + LineEnding;
    SetPhasedRefusal(RefToolMissing, 'harness');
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
  { 5.36 contract 0: past the last refusal point, before the first stage 2 call }
  Stage1Record(Stage1StateOf(S1Scanned, S1Total), S1Scanned, S1Total, MxRun.ScannerSignals);
  if S1Cut then
  begin
    { D5.36-18: the deadline cut stage 1; stage 2 does not run, the result is partial (exit 0) }
    Acp.Free;
    Acp := nil;
    WritePhasedStage1CutRun(Opt, MxRun, S1Unans, TextOut, TextErr);
    Exit;
  end;
  WritePhasedProvisionalReport(Opt, MxRun, TextErr);
  FlushErr;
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
  TextOut := TextOut + Stage1OutcomeLine;
end;

end.
