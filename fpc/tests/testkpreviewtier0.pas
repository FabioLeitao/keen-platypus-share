unit testkpreviewtier0;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, kptesttmp;

type
  TTestKpReviewTier0 = class(TTestCase)
  published
    procedure TestMonitorResolved;
    procedure TestEscalateNotResolved;
    procedure TestUnknownVerdictNotResolved;
    procedure TestSkipCljStrictRequiredBlocks;
    procedure TestRemoraUnavailableSummaryVocabulary;
    procedure TestRemoraTimeoutDefault;
    procedure TestRemoraTimeoutEscalates;
    procedure TestRemoraProcessExitIsNotTimeout;
    procedure TestRemoraLicenseCheckNonZeroSkipsClojure;
    procedure TestScannerJsonOwnsTheManifest;
    procedure TestIncompleteCoverageBlocksMonitor;
    procedure TestManifestTypesScannerFindings;
    procedure TestManifestOmitsFindingWhenScannerIsEmpty;
    procedure TestBanditUnknownSensitivityOmitsTheField;
    procedure TestBanditUnknownLineStaysUnparsed;
    procedure TestSemgrepJsonAbsentAndInvalidMarkUnparsed;
    procedure TestOtelLineAfterCodeReviewEndIsNotUnread;
    procedure TestSyntheticDiffCountsAuthAndNetwork;
    procedure TestSyntheticDiffEmptyDirOmitsSurfaces;
    procedure TestSyntheticDiffIgnoresOutsideSymlink;
    procedure TestSyntheticDiffNulOrOverCapOmitsSurfaces;
    procedure TestSyntheticDiffTwentyThousandLinesStaysFast;
    procedure TestSyntheticDiffPrTextIsUnchanged;
    procedure TestSyntheticDiffInertMediaAndCodeBearing;
    procedure TestSyntheticDiffSkipsGitAndNodeModules;
    procedure TestSyntheticDiffHundredThousandLinesStaysFast;
    procedure TestSyntheticDiffNearTotalCapStaysFast;
    procedure TestSemgrepJsonDirIsRemoved;
    procedure TestSemgrepJsonFileIsRemovedAfterTake;
    procedure TestSemgrepJsonPiecesSumOrFailClosed;
    procedure TestReviewInputFromJsonReadsScannerAndSemgrep;
    procedure TestRuffGuidelineSectionGroupsThe1982Case;
    procedure TestFindingLocationIsRelativeToRoot;
  end;

implementation

uses
  DateUtils, fpjson, jsonparser, kpreviewtier0, kpcommon, kpremoraclient, kpsecuretemp
  {$IFDEF UNIX}, BaseUnix{$ENDIF};

function LoadReviewFixture(const Name: string): string;
var
  SL: TStringList;
  Path: string;
begin
  Path := ExpandFileName(ExtractFilePath(ParamStr(0)) +
    '../../tests/fixtures/review-manifest/' + Name);
  if not FileExists(Path) then
    raise Exception.Create('fixture missing: ' + Path);
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Result := SL.Text;
  finally
    SL.Free;
  end;
end;

procedure TTestKpReviewTier0.TestMonitorResolved;
begin
  AssertTrue(VerdictResolvedWithoutLLM(NormalizeRemoraVerdict(':monitor')));
  AssertTrue(VerdictResolvedWithoutLLM(NormalizeRemoraVerdict('monitor')));
end;

procedure TTestKpReviewTier0.TestEscalateNotResolved;
begin
  AssertFalse(VerdictResolvedWithoutLLM(NormalizeRemoraVerdict(':escalate')));
end;

procedure TTestKpReviewTier0.TestUnknownVerdictNotResolved;
begin
  AssertFalse(VerdictResolvedWithoutLLM(NormalizeRemoraVerdict(':unknown-pattern')));
  AssertFalse(VerdictResolvedWithoutLLM(''));
end;

procedure TTestKpReviewTier0.TestSkipCljStrictRequiredBlocks;
var
  InRec: TReviewTier0Input;
  OutRec: TReviewTier0Result;
  OldSkip, OldReq: string;
begin
  OldSkip := KpGetenv('KP_REVIEW_SKIP_CLJ');
  OldReq := KpGetenv('KP_REVIEW_CLJ_REQUIRED');
  try
    KpSetEnv('KP_REVIEW_SKIP_CLJ', '1');
    KpSetEnv('KP_REVIEW_CLJ_REQUIRED', '1');
    RunReviewCljTier0('', InRec, OutRec);
    AssertTrue(OutRec.StrictBlocked);
    AssertFalse(OutRec.EscalateLLM);
  finally
    KpSetEnv('KP_REVIEW_SKIP_CLJ', OldSkip);
    KpSetEnv('KP_REVIEW_CLJ_REQUIRED', OldReq);
  end;
end;

procedure TTestKpReviewTier0.TestRemoraUnavailableSummaryVocabulary;
begin
  AssertTrue(Pos('KP_SAGE_REMORA_DIR', RemoraUnavailableSummary(racRemoraDirUnsetNoSage, 0, '')) > 0);
  AssertTrue(Pos('clojure', RemoraUnavailableSummary(racClojureMissing, 0, '')) > 0);
  AssertTrue(Pos('KP_SAGE_LICENSE_JWT_FILE', RemoraUnavailableSummary(racLicenseMissing, 0, '')) > 0);
  AssertTrue(Pos('kp-license-check', RemoraUnavailableSummary(racLicenseInvalid, 0, '')) > 0);
  AssertTrue(Pos('KP_SAGE_TIMEOUT', RemoraUnavailableSummary(racTimeout, 0, '')) > 0);
  AssertTrue(Pos('rc=4', RemoraUnavailableSummary(racProcessExit, 4, 'err line')) > 0);
  AssertTrue(Pos('decisions[]', RemoraUnavailableSummary(racNoDecision, 0, '')) > 0);
end;

procedure TTestKpReviewTier0.TestRemoraTimeoutDefault;
var
  Old: string;
begin
  Old := KpGetenv('KP_SAGE_TIMEOUT');
  try
    KpSetEnv('KP_SAGE_TIMEOUT', '');
    AssertEquals(10, RemoraTimeoutSeconds);
    KpSetEnv('KP_SAGE_TIMEOUT', 'nope');
    AssertEquals(10, RemoraTimeoutSeconds);
    KpSetEnv('KP_SAGE_TIMEOUT', '0');
    AssertEquals(10, RemoraTimeoutSeconds);
    KpSetEnv('KP_SAGE_TIMEOUT', '7');
    AssertEquals(7, RemoraTimeoutSeconds);
  finally
    KpSetEnv('KP_SAGE_TIMEOUT', Old);
  end;
end;

procedure WriteExec(const Path, Body: string);
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    SL.Text := Body;
    SL.SaveToFile(Path);
  finally
    SL.Free;
  end;
{$IFDEF UNIX}
  FpChmod(Path, &755);
{$ENDIF}
end;

procedure RunStubbedRemora(const ClojureBody, TimeoutSec: string; out OutRec: TReviewTier0Result);
var
  Dir, OldPath, OldTimeout, OldDir, OldLic, OldCheck, OldJwt, OldSkip, OldReq, OldOverride: string;
  InRec: TReviewTier0Input;
begin
  FillChar(InRec, SizeOf(InRec), 0);
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-remora-to-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  WriteExec(IncludeTrailingPathDelimiter(Dir) + 'clojure', ClojureBody);
  WriteExec(IncludeTrailingPathDelimiter(Dir) + 'kp-license-check',
    '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(Dir) + 'license.jwt', 'stub' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldTimeout := KpGetenv('KP_SAGE_TIMEOUT');
  OldDir := KpGetenv('KP_SAGE_REMORA_DIR');
  OldLic := KpGetenv('KP_SAGE_LICENSE_JWT_FILE');
  OldCheck := KpGetenv('KP_LICENSE_CHECK_BIN');
  OldJwt := KpGetenv('SAGE_LICENSE_JWT_FILE');
  OldSkip := KpGetenv('KP_REVIEW_SKIP_CLJ');
  OldReq := KpGetenv('KP_REVIEW_CLJ_REQUIRED');
  OldOverride := KpGetenv('KP_LICENSE_TEST_PUBKEY_OVERRIDE');
  try
    KpSetEnv('PATH', Dir + PathSeparator + OldPath);
    KpSetEnv('KP_SAGE_TIMEOUT', TimeoutSec);
    KpSetEnv('KP_SAGE_REMORA_DIR', Dir);
    KpSetEnv('KP_SAGE_LICENSE_JWT_FILE', IncludeTrailingPathDelimiter(Dir) + 'license.jwt');
    KpSetEnv('KP_LICENSE_CHECK_BIN', IncludeTrailingPathDelimiter(Dir) + 'kp-license-check');
    KpSetEnv('KP_LICENSE_TEST_PUBKEY_OVERRIDE', '');
    KpSetEnv('SAGE_LICENSE_JWT_FILE', '');
    KpSetEnv('KP_REVIEW_SKIP_CLJ', '');
    KpSetEnv('KP_REVIEW_CLJ_REQUIRED', '');
    RunReviewCljTier0('', InRec, OutRec);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_SAGE_TIMEOUT', OldTimeout);
    KpSetEnv('KP_SAGE_REMORA_DIR', OldDir);
    KpSetEnv('KP_SAGE_LICENSE_JWT_FILE', OldLic);
    KpSetEnv('KP_LICENSE_CHECK_BIN', OldCheck);
    KpSetEnv('KP_LICENSE_TEST_PUBKEY_OVERRIDE', OldOverride);
    KpSetEnv('SAGE_LICENSE_JWT_FILE', OldJwt);
    KpSetEnv('KP_REVIEW_SKIP_CLJ', OldSkip);
    KpSetEnv('KP_REVIEW_CLJ_REQUIRED', OldReq);
    RemoveTestTree(Dir);
  end;
end;

procedure TTestKpReviewTier0.TestRemoraTimeoutEscalates;
var
  OutRec: TReviewTier0Result;
begin
  RunStubbedRemora('#!/bin/sh' + LineEnding + 'sleep 30' + LineEnding + 'exit 0' + LineEnding, '1', OutRec);
  AssertTrue(Pos('excedido', OutRec.Summary) > 0);
  AssertEquals(0, Pos('rc=', OutRec.Summary));
  AssertTrue(OutRec.EscalateLLM);
  AssertFalse(OutRec.StrictBlocked);
end;

procedure TTestKpReviewTier0.TestRemoraProcessExitIsNotTimeout;
var
  OutRec: TReviewTier0Result;
begin
  RunStubbedRemora('#!/bin/sh' + LineEnding + 'echo nope' + LineEnding + 'exit 3' + LineEnding, '1', OutRec);
  AssertTrue(Pos('rc=3', OutRec.Summary) > 0);
  AssertEquals(0, Pos('excedido', OutRec.Summary));
  AssertTrue(OutRec.EscalateLLM);
end;

procedure TTestKpReviewTier0.TestRemoraLicenseCheckNonZeroSkipsClojure;
var
  Dir, Err, LicRan, CljRan: string;
  OldPath, OldDir, OldLic, OldCheck, OldJwt, OldSkip, OldReq, OldOverride: string;
  Combined: string;
  ExitCode: Integer;
  Cause: TRemoraUnavailableCause;
  Ok: Boolean;
begin
  if not MakePrivateTempDir('kp-remora-lic', Dir, Err) then
    raise Exception.Create(Err);
  LicRan := IncludeTrailingPathDelimiter(Dir) + 'license-ran';
  CljRan := IncludeTrailingPathDelimiter(Dir) + 'clojure-ran';
  WriteExec(IncludeTrailingPathDelimiter(Dir) + 'kp-license-check',
    '#!/bin/sh' + LineEnding + ': > ' + QuotedStr(LicRan) + LineEnding + 'exit 1' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(Dir) + 'clojure',
    '#!/bin/sh' + LineEnding + ': > ' + QuotedStr(CljRan) + LineEnding + 'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(Dir) + 'license.jwt', 'stub' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldDir := KpGetenv('KP_SAGE_REMORA_DIR');
  OldLic := KpGetenv('KP_SAGE_LICENSE_JWT_FILE');
  OldCheck := KpGetenv('KP_LICENSE_CHECK_BIN');
  OldJwt := KpGetenv('SAGE_LICENSE_JWT_FILE');
  OldSkip := KpGetenv('KP_REVIEW_SKIP_CLJ');
  OldReq := KpGetenv('KP_REVIEW_CLJ_REQUIRED');
  OldOverride := KpGetenv('KP_LICENSE_TEST_PUBKEY_OVERRIDE');
  try
    KpSetEnv('PATH', IncludeTrailingPathDelimiter(Dir) + PathSeparator + OldPath);
    KpSetEnv('KP_SAGE_REMORA_DIR', Dir);
    KpSetEnv('KP_SAGE_LICENSE_JWT_FILE', IncludeTrailingPathDelimiter(Dir) + 'license.jwt');
    KpSetEnv('KP_LICENSE_CHECK_BIN', IncludeTrailingPathDelimiter(Dir) + 'kp-license-check');
    KpSetEnv('KP_LICENSE_TEST_PUBKEY_OVERRIDE', '');
    KpSetEnv('SAGE_LICENSE_JWT_FILE', '');
    KpSetEnv('KP_REVIEW_SKIP_CLJ', '');
    KpSetEnv('KP_REVIEW_CLJ_REQUIRED', '');
    Ok := InvokeRemoraDetailed('', '{}', 'code-review', Combined, ExitCode, Cause);
    AssertFalse(Ok);
    AssertTrue('license stub must refuse before clojure', Cause = racLicenseInvalid);
    AssertTrue('kp-license-check must run', FileExists(LicRan));
    AssertFalse(FileExists(CljRan));
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_SAGE_REMORA_DIR', OldDir);
    KpSetEnv('KP_SAGE_LICENSE_JWT_FILE', OldLic);
    KpSetEnv('KP_LICENSE_CHECK_BIN', OldCheck);
    KpSetEnv('KP_LICENSE_TEST_PUBKEY_OVERRIDE', OldOverride);
    KpSetEnv('SAGE_LICENSE_JWT_FILE', OldJwt);
    KpSetEnv('KP_REVIEW_SKIP_CLJ', OldSkip);
    KpSetEnv('KP_REVIEW_CLJ_REQUIRED', OldReq);
    RemovePrivateTempDir(Dir);
  end;
end;

procedure TTestKpReviewTier0.TestScannerJsonOwnsTheManifest;
var
  InRec: TReviewTier0Input;
  Root: TJSONObject;
  Manifest: string;
begin
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.ScannerText :=
    '--- ruff check ---' + LineEnding +
    'I001 [*] Import block is un-sorted or un-formatted' + LineEnding +
    '  --> src/connectors/rest_connector.py:8:1' + LineEnding +
    '--- shellcheck ---' + LineEnding +
    'In src/scripts/cross-compile-kp.sh line 10:' + LineEnding +
    'echo "# KP cross-compile evidence" >>"$REPORT"' + LineEnding +
    '^-- SC2129 (style): Consider using { cmd1; cmd2; } >> file instead of individual redirects.' +
    LineEnding +
    '--- bandit ---' + LineEnding +
    'Run started:2026-10-06 21:12:42.256791+00:00' + LineEnding +
    '>> Issue: [B110:try_except_pass] Try, Except, Pass detected.' + LineEnding +
    '   Severity: Low   Confidence: High' + LineEnding +
    '   Location: src/connectors/rest_connector.py:592:8' + LineEnding +
    'Total lines of code: 577' + LineEnding +
    '--- gitleaks ---' + LineEnding +
    'Finding: generic-api-key' + LineEnding +
    'Secret: not-a-real-secret' + LineEnding +
    'RuleID: generic-api-key' + LineEnding +
    'File: src/app.py' + LineEnding +
    'Line: 9' + LineEnding;
  InRec.ScannerJson :=
    '{"ruff":[{"code":"I001","filename":"src/connectors/rest_connector.py",' +
    '"location":{"row":8,"column":1},"message":"Import block is un-sorted"}],' +
    '"shellcheck":[{"file":"src/scripts/cross-compile-kp.sh","line":10,"level":"style","code":2129}],' +
    '"bandit":{"results":[{"test_id":"B110","issue_severity":"LOW","issue_confidence":"HIGH",' +
    '"filename":"src/connectors/rest_connector.py","line_number":592,' +
    '"code":"except Exception: pass"}]},' +
    '"gitleaks":[{"RuleID":"generic-api-key","File":"src/app.py","StartLine":9,' +
    '"Secret":"not-a-real-secret","Match":"not-a-real-secret"}]}';
  Manifest := BuildReviewManifest(InRec);
  AssertEquals(0, Pos('not-a-real-secret', Manifest));
  AssertEquals(0, Pos('except Exception', Manifest));
  Root := GetJSON(Manifest) as TJSONObject;
  try
    AssertEquals(4, (Root.Find('findings') as TJSONArray).Count);
    AssertEquals('SC2129', (Root.Find('findings') as TJSONArray).Objects[0].Find('pattern').AsString);
    AssertEquals('low', (Root.Find('findings') as TJSONArray).Objects[0].Find('sensitivity').AsString);
    AssertEquals('I001', (Root.Find('findings') as TJSONArray).Objects[1].Find('pattern').AsString);
    AssertEquals('B110', (Root.Find('findings') as TJSONArray).Objects[2].Find('pattern').AsString);
    AssertEquals('generic-api-key',
      (Root.Find('findings') as TJSONArray).Objects[3].Find('pattern').AsString);
    AssertTrue(Root.Find('summary').FindPath('tools_unparsed') = nil);
    AssertEquals(1, Root.Find('summary').FindPath('bandit_confidence_high').AsInteger);
  finally
    Root.Free;
  end;
end;

procedure TTestKpReviewTier0.TestIncompleteCoverageBlocksMonitor;
var
  InRec: TReviewTier0Input;
  Root: TJSONObject;
  Manifest: string;
begin
  { data-boar#1982 shape: Bandit lows are typed, and the ruff tty block plus
    the Bandit run header stay unread. A monitor verdict must not close. }
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.ScannerText :=
    '--- ruff check ---' + LineEnding +
    'I001 [*] Import block is un-sorted or un-formatted' + LineEnding +
    '  --> src/connectors/rest_connector.py:8:1' + LineEnding +
    '--- bandit ---' + LineEnding +
    'Run started:2026-10-06 21:12:42.256791+00:00' + LineEnding +
    '>> Issue: [B110:try_except_pass] Try, Except, Pass detected.' + LineEnding +
    '   Severity: Low   Confidence: High' + LineEnding +
    '   Location: src/connectors/rest_connector.py:592:8' + LineEnding +
    'Total lines of code: 577' + LineEnding;
  Manifest := BuildReviewManifest(InRec);
  Root := GetJSON(Manifest) as TJSONObject;
  try
    AssertEquals(1, (Root.Find('findings') as TJSONArray).Count);
    AssertEquals('B110',
      (Root.Find('findings') as TJSONArray).Objects[0].Find('pattern').AsString);
    AssertEquals('ruff,bandit', Root.Find('summary').FindPath('tools_unparsed').AsString);
    AssertEquals('cobertura incompleta: ruff,bandit', IncompleteCoverageReason(Manifest));
  finally
    Root.Free;
  end;
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.ScannerText := '--- shellcheck ---' + LineEnding +
    '[!] shellcheck não instalado — pulando' + LineEnding;
  Manifest := BuildReviewManifest(InRec);
  AssertEquals('cobertura incompleta: shellcheck', IncompleteCoverageReason(Manifest));
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.ScannerText :=
    '--- bandit ---' + LineEnding +
    '>> Issue: [B602:subprocess_popen_with_shell_equals_true] subprocess call with shell=True seems safe, but may be changed in the future, consider rewriting without shell' + LineEnding +
    '   Severity: Low   Confidence: High' + LineEnding +
    '   Location: sample.py:2:0' + LineEnding;
  Manifest := BuildReviewManifest(InRec);
  AssertEquals('', IncompleteCoverageReason(Manifest));
end;

procedure TTestKpReviewTier0.TestManifestTypesScannerFindings;
var
  InRec: TReviewTier0Input;
  Root: TJSONObject;
  Finding: TJSONObject;
  Findings: TJSONArray;
  Text: string;
begin
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.ScannerText :=
    '--- shellcheck ---' + LineEnding +
    'script.sh:10:1: warning: Quote to prevent splitting [SC2086]' + LineEnding +
    '--- ruff check ---' + LineEnding +
    'src/app.py:3:8: F401 os imported but unused' + LineEnding +
    '--- bandit ---' + LineEnding +
    '>> Issue: [B602:subprocess_popen_with_shell_equals_true] subprocess call with shell=True seems safe, but may be changed in the future, consider rewriting without shell' + LineEnding +
    '   Severity: Low   Confidence: High' + LineEnding +
    '   Location: sample.py:2:0' + LineEnding +
    '--- semgrep p/default + p/secrets ---' + LineEnding +
    'src/app.py' + LineEnding +
    'python.lang.security.audit.subprocess-shell' + LineEnding +
    'Severity: ERROR' + LineEnding +
    '12| code' + LineEnding +
    '--- gitleaks ---' + LineEnding +
    'src/app.py:9 RuleID: generic-api-key' + LineEnding;
  InRec.PRNumber := '81';
  InRec.PRRepo := 'DataBoar/example';
  InRec.SemgrepJson := LoadReviewFixture('semgrep.json');
  InRec.ScannerJson :=
    '{"shellcheck":[{"file":"script.sh","line":10,"level":"warning","code":2086}],' +
    '"ruff":[{"code":"F401","filename":"src/app.py","location":{"row":3,"column":8}}],' +
    '"gitleaks":[{"RuleID":"generic-api-key","File":"src/app.py","StartLine":9,' +
    '"Secret":"not-a-real-secret"}]}';
  Text := BuildReviewManifest(InRec);
  AssertEquals(0, Pos('review_context', Text));
  AssertEquals(0, Pos('scanner_digest_note', Text));
    AssertEquals(0, Pos('unrecognized', Text));
    AssertEquals(0, Pos('not-a-real-secret', Text));
  Root := GetJSON(Text) as TJSONObject;
  try
    AssertEquals('1.1.0', Root.Find('contract_version').AsString);
    AssertEquals('metadata_manifest', Root.Find('kind').AsString);
    AssertEquals('L1', Root.Find('plane').AsString);
    AssertEquals('81', Root.Find('application').FindPath('pr').AsString);
    AssertEquals(5, Root.Find('summary').FindPath('finding_count').AsInteger);
    AssertEquals(1, Root.Find('summary').FindPath('bandit_confidence_high').AsInteger);
    AssertEquals(0, Root.Find('summary').FindPath('bandit_confidence_medium').AsInteger);
    AssertEquals(0, Root.Find('summary').FindPath('bandit_confidence_low').AsInteger);
    Findings := Root.Find('findings') as TJSONArray;
    AssertEquals(5, Findings.Count);
    Finding := Findings.Objects[0];
    AssertEquals('shellcheck', Finding.Find('source_type').AsString);
    AssertEquals('SC2086', Finding.Find('pattern').AsString);
    AssertEquals('medium', Finding.Find('sensitivity').AsString);
    AssertEquals('sc2086', Finding.Find('norm_tag').AsString);
    AssertEquals('script.sh:10', Finding.Find('location').AsString);
    Finding := Findings.Objects[1];
    AssertEquals('ruff', Finding.Find('source_type').AsString);
    AssertEquals('F401', Finding.Find('pattern').AsString);
    AssertTrue(Finding.Find('sensitivity') = nil);
    Finding := Findings.Objects[2];
    AssertEquals('gitleaks', Finding.Find('source_type').AsString);
    AssertEquals('generic-api-key', Finding.Find('pattern').AsString);
    Finding := Findings.Objects[3];
    AssertEquals('bandit', Finding.Find('source_type').AsString);
    AssertEquals('B602', Finding.Find('pattern').AsString);
    AssertEquals('low', Finding.Find('sensitivity').AsString);
    AssertEquals('sample.py:2', Finding.Find('location').AsString);
    Finding := Findings.Objects[4];
    AssertEquals('semgrep', Finding.Find('source_type').AsString);
    AssertEquals('insecure-hash-algorithm-md5', Finding.Find('pattern').AsString);
    AssertEquals('medium', Finding.Find('sensitivity').AsString);
    AssertEquals('sample.py:4', Finding.Find('location').AsString);
    AssertEquals(1, Root.Find('summary').FindPath('semgrep_confidence_medium').AsInteger);
    AssertEquals(1, Root.Find('summary').FindPath('semgrep_likelihood_low').AsInteger);
    AssertEquals(1, Root.Find('summary').FindPath('semgrep_impact_medium').AsInteger);
    AssertTrue(Root.Find('summary').FindPath('tools_unparsed') = nil);
  finally
    Root.Free;
  end;
end;

procedure TTestKpReviewTier0.TestManifestOmitsFindingWhenScannerIsEmpty;
var
  InRec: TReviewTier0Input;
  Root: TJSONObject;
  Text: string;
begin
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.ScannerText := '--- shellcheck ---' + LineEnding +
    '[!] shellcheck não instalado — pulando' + LineEnding;
  Text := BuildReviewManifest(InRec);
  Root := GetJSON(Text) as TJSONObject;
  try
    AssertEquals(0, Root.Find('summary').FindPath('finding_count').AsInteger);
    AssertEquals(0, (Root.Find('findings') as TJSONArray).Count);
    AssertTrue(Pos('shellcheck', Root.Find('summary').FindPath('tools_skipped').AsString) > 0);
    AssertTrue(Root.Find('review_context') = nil);
  finally
    Root.Free;
  end;
end;

procedure TTestKpReviewTier0.TestBanditUnknownSensitivityOmitsTheField;
var
  InRec: TReviewTier0Input;
  Root, Finding: TJSONObject;
begin
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.ScannerText :=
    '--- bandit ---' + LineEnding +
    '>> Issue: [B404:blacklist] Consider possible security implications associated with the subprocess module.' + LineEnding +
    '   Severity: Undefined   Confidence: High' + LineEnding +
    '   Location: sample.py:1:0' + LineEnding;
  Root := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    Finding := (Root.Find('findings') as TJSONArray).Objects[0];
    AssertEquals('B404', Finding.Find('pattern').AsString);
    AssertTrue(Finding.Find('sensitivity') = nil);
  finally
    Root.Free;
  end;
end;

procedure TTestKpReviewTier0.TestBanditUnknownLineStaysUnparsed;
var
  InRec: TReviewTier0Input;
  Root: TJSONObject;
  Text: string;
begin
  FillChar(InRec, SizeOf(InRec), 0);
  Text :=
    '--- bandit ---' + LineEnding +
    '>> Issue: [B602:subprocess_popen_with_shell_equals_true] subprocess call with shell=True seems safe, but may be changed in the future, consider rewriting without shell' + LineEnding +
    '   Severity: Low   Confidence: High' + LineEnding +
    '   CWE: CWE-78 (https://cwe.mitre.org/data/definitions/78.html)' + LineEnding +
    '   More Info: https://bandit.readthedocs.io/en/1.9.4/plugins/b602_subprocess_popen_with_shell_equals_true.html' + LineEnding +
    '   Location: sample.py:2:0' + LineEnding +
    '2' + #9 + 'subprocess.call("echo hi", shell=True)' + LineEnding;
  InRec.ScannerText := Text;
  Root := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    AssertEquals(1, (Root.Find('findings') as TJSONArray).Count);
    AssertTrue(Root.Find('summary').FindPath('tools_unparsed') = nil);
  finally
    Root.Free;
  end;
  InRec.ScannerText := Text +
    'Note: plugin returned code 42 for an unknown bandit record' + LineEnding;
  Root := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    AssertEquals(1, (Root.Find('findings') as TJSONArray).Count);
    AssertTrue(Pos('bandit', Root.Find('summary').FindPath('tools_unparsed').AsString) > 0);
  finally
    Root.Free;
  end;
end;

procedure TTestKpReviewTier0.TestSemgrepJsonAbsentAndInvalidMarkUnparsed;
var
  InRec: TReviewTier0Input;
  Root: TJSONObject;
  Text: string;
begin
  Text :=
    '--- shellcheck ---' + LineEnding +
    'script.sh:10:1: warning: Quote to prevent splitting [SC2086]' + LineEnding +
    '--- semgrep p/python + p/secrets ---' + LineEnding +
    'sample.py' + LineEnding +
    '--- gitleaks ---' + LineEnding +
    'src/app.py:9 RuleID: generic-api-key' + LineEnding;
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.ScannerText := Text;
  InRec.ScannerJson :=
    '{"shellcheck":[{"file":"script.sh","line":10,"level":"warning","code":2086}],' +
    '"gitleaks":[{"RuleID":"generic-api-key","File":"src/app.py","StartLine":9}]}';
  Root := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    AssertEquals('generic-api-key',
      (Root.Find('findings') as TJSONArray).Objects[1].Find('pattern').AsString);
    AssertTrue(Pos('semgrep', Root.Find('summary').FindPath('tools_unparsed').AsString) > 0);
  finally
    Root.Free;
  end;
  InRec.SemgrepJson := '{';
  Root := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    AssertEquals('generic-api-key',
      (Root.Find('findings') as TJSONArray).Objects[1].Find('pattern').AsString);
    AssertTrue(Pos('semgrep', Root.Find('summary').FindPath('tools_unparsed').AsString) > 0);
  finally
    Root.Free;
  end;
end;

procedure TTestKpReviewTier0.TestOtelLineAfterCodeReviewEndIsNotUnread;
var
  InRec: TReviewTier0Input;
  Root: TJSONObject;
  Closed, Inside: string;
begin
  Closed :=
    '--- semgrep p/default + p/secrets ---' + LineEnding +
    '=== kp-code-review: fim (README.md) ===' + LineEnding +
    'kp-otel: span exportado (scan.id=af09818c-162a-4250-97cd-e3aae845aa51, HTTP 200)' + LineEnding +
    '# kp-otel: span exportado (scan.id=af09818c-162a-4250-97cd-e3aae845aa51, HTTP 200)' + LineEnding;
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.ScannerText := Closed;
  Root := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    AssertTrue(Root.Find('summary').FindPath('tools_unparsed') = nil);
  finally
    Root.Free;
  end;
  Inside :=
    '--- semgrep p/default + p/secrets ---' + LineEnding +
    'rules: 12 findings left unparsed in sample.py' + LineEnding +
    '=== kp-code-review: fim (README.md) ===' + LineEnding +
    'kp-otel: span exportado (scan.id=af09818c-162a-4250-97cd-e3aae845aa51, HTTP 200)' + LineEnding;
  InRec.ScannerText := Inside;
  Root := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    AssertTrue(Pos('semgrep', Root.Find('summary').FindPath('tools_unparsed').AsString) > 0);
  finally
    Root.Free;
  end;
end;

procedure TTestKpReviewTier0.TestSemgrepJsonDirIsRemoved;
var
  Dir, Err, JsonPath: string;
begin
  AssertTrue(BeginCodeReviewSemgrepJson(Dir, Err));
  JsonPath := KpGetenv('KP_CODE_REVIEW_SEMGREP_JSON');
  AssertTrue(DirectoryExists(Dir));
  AssertTrue(Pos('semgrep.json', JsonPath) > 0);
  FinishCodeReviewSemgrepJson(Dir);
  AssertFalse(DirectoryExists(Dir));
  AssertEquals('', KpGetenv('KP_CODE_REVIEW_SEMGREP_JSON'));
end;

procedure TTestKpReviewTier0.TestSemgrepJsonFileIsRemovedAfterTake;
var
  Dir, Err, Path: string;
  SL: TStringList;
begin
  AssertTrue(BeginCodeReviewSemgrepJson(Dir, Err));
  try
    Path := IncludeTrailingPathDelimiter(Dir) + 'semgrep.json';
    SL := TStringList.Create;
    try
      SL.Text := '{"results":[]}';
      SL.SaveToFile(Path);
    finally
      SL.Free;
    end;
    AssertTrue(FileExists(Path));
    AssertTrue(Pos('results', TakeCodeReviewSemgrepJson(Dir)) > 0);
    AssertFalse(FileExists(Path));
  finally
    FinishCodeReviewSemgrepJson(Dir);
  end;
end;

procedure TTestKpReviewTier0.TestSemgrepJsonPiecesSumOrFailClosed;
var
  InRec: TReviewTier0Input;
  Root: TJSONObject;
  Acc, One, Two: string;
  Findings: TJSONArray;
begin
  One := '{"results":[{"check_id":"tmp.rule-one","path":"a.py","start":{"line":1},' +
    '"extra":{"severity":"ERROR"}}]}';
  Two := '{"results":[{"check_id":"tmp.rule-two","path":"b.py","start":{"line":2},' +
    '"extra":{"severity":"INFO"}}]}';
  Acc := '';
  MergeSemgrepJson(Acc, One);
  MergeSemgrepJson(Acc, Two);
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.SemgrepJson := Acc;
  Root := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    Findings := Root.Find('findings') as TJSONArray;
    AssertEquals(2, Findings.Count);
    AssertEquals('rule-one', Findings.Objects[0].Find('pattern').AsString);
    AssertEquals('rule-two', Findings.Objects[1].Find('pattern').AsString);
    AssertTrue(Root.Find('summary').FindPath('tools_unparsed') = nil);
  finally
    Root.Free;
  end;
  Acc := '';
  MergeSemgrepJson(Acc, One);
  MergeSemgrepJson(Acc, '{');
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.SemgrepJson := Acc;
  Root := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    AssertEquals(0, (Root.Find('findings') as TJSONArray).Count);
    AssertTrue(Pos('semgrep', Root.Find('summary').FindPath('tools_unparsed').AsString) > 0);
  finally
    Root.Free;
  end;
  Acc := '';
  MergeSemgrepJson(Acc, '{');
  MergeSemgrepJson(Acc, Two);
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.SemgrepJson := Acc;
  Root := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    AssertEquals(0, (Root.Find('findings') as TJSONArray).Count);
    AssertTrue(Pos('semgrep', Root.Find('summary').FindPath('tools_unparsed').AsString) > 0);
  finally
    Root.Free;
  end;
end;

procedure TTestKpReviewTier0.TestReviewInputFromJsonReadsScannerAndSemgrep;
const
  ScannerBody =
    '{"shellcheck":[{"file":"script.sh","line":10,"level":"warning","code":2086}],' +
    '"ruff":[{"code":"F401","filename":"src/app.py","location":{"row":3,"column":8}}],' +
    '"bandit":{"results":[{"test_id":"B110","filename":"src/app.py","line_number":4,' +
    '"issue_severity":"LOW","issue_confidence":"HIGH"}]},' +
    '"gitleaks":[{"RuleID":"generic-api-key","File":"src/app.py","StartLine":9}]}';
  SemgrepBody =
    '{"results":[{"check_id":"tmp.rule-one","path":"a.py","start":{"line":1},' +
    '"extra":{"severity":"WARNING"}}]}';
var
  InRec: TReviewTier0Input;
  Root, Manifest: TJSONObject;
  Findings: TJSONArray;
  i: Integer;
  Seen: string;

  procedure AssertTool(const Source, Pattern: string);
  var
    n: Integer;
    Found: Boolean;
    Finding: TJSONObject;
  begin
    Found := False;
    for n := 0 to Findings.Count - 1 do
    begin
      Finding := Findings.Objects[n];
      if (Finding.Get('source_type', '') = Source) and
         (Finding.Get('pattern', '') = Pattern) then
        Found := True;
    end;
    AssertTrue(Source + ' ' + Pattern, Found);
  end;

  function RequestWith(const Field, Body: string; AsText: Boolean): string;
  var
    Req: TJSONObject;
    Data: TJSONData;
  begin
    Req := TJSONObject.Create;
    try
      if AsText then
        Req.Add(Field, Body)
      else
      begin
        Data := GetJSON(Body);
        Req.Add(Field, Data);
      end;
      Result := Req.AsJSON;
    finally
      Req.Free;
    end;
  end;

begin
  AssertFalse('invalid json', ReviewInputFromJson('{', InRec));
  AssertFalse('empty', ReviewInputFromJson('', InRec));
  AssertFalse('top-level array', ReviewInputFromJson('[]', InRec));
  AssertTrue('missing fields', ReviewInputFromJson('{}', InRec));
  AssertEquals('', InRec.ScannerJson);
  AssertEquals('', InRec.SemgrepJson);
  AssertEquals('', InRec.ScannerText);

  AssertTrue(ReviewInputFromJson(RequestWith('scanner_json', ScannerBody, True), InRec));
  AssertEquals(ScannerBody, InRec.ScannerJson);
  AssertTrue(ReviewInputFromJson(RequestWith('scanner_json', ScannerBody, False), InRec));
  Root := GetJSON(InRec.ScannerJson) as TJSONObject;
  try
    AssertTrue(Root.Find('shellcheck') is TJSONArray);
    AssertTrue(Root.Find('ruff') is TJSONArray);
    AssertTrue(Root.Find('bandit') is TJSONObject);
    AssertTrue(Root.Find('gitleaks') is TJSONArray);
  finally
    Root.Free;
  end;

  AssertTrue(ReviewInputFromJson(RequestWith('semgrep_json', SemgrepBody, True), InRec));
  AssertEquals(SemgrepBody, InRec.SemgrepJson);
  AssertTrue(ReviewInputFromJson(RequestWith('semgrep_json', SemgrepBody, False), InRec));
  Root := GetJSON(InRec.SemgrepJson) as TJSONObject;
  try
    AssertTrue(Root.Find('results') is TJSONArray);
  finally
    Root.Free;
  end;

  AssertTrue(ReviewInputFromJson('{"scanner_json":[]}', InRec));
  AssertEquals('[]', Trim(InRec.ScannerJson));

  Root := TJSONObject.Create;
  try
    Root.Add('scanner_json', GetJSON(ScannerBody));
    Root.Add('semgrep_json', GetJSON(SemgrepBody));
    Root.Add('pr_number', '81');
    AssertTrue(ReviewInputFromJson(Root.AsJSON, InRec));
  finally
    Root.Free;
  end;
  AssertEquals('81', InRec.PRNumber);
  Manifest := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    Findings := Manifest.Find('findings') as TJSONArray;
    AssertEquals(5, Findings.Count);
    AssertTool('shellcheck', 'SC2086');
    AssertTool('ruff', 'F401');
    AssertTool('bandit', 'B110');
    AssertTool('gitleaks', 'generic-api-key');
    AssertTool('semgrep', 'rule-one');
    AssertTrue(Manifest.Find('summary').FindPath('tools_unparsed') = nil);
    Seen := '';
    for i := 0 to Findings.Count - 1 do
      Seen := Seen + Findings.Objects[i].Get('source_type', '') + ',';
    AssertEquals('shellcheck,ruff,bandit,gitleaks,semgrep,', Seen);
  finally
    Manifest.Free;
  end;
end;

procedure TTestKpReviewTier0.TestRuffGuidelineSectionGroupsThe1982Case;
var
  Rec: TReviewTier0Result;
  Report, Decisions: string;
begin
  Decisions :=
    '{"decisions":[' +
    '{"pattern":"I001","source_type":"ruff","verdict":"monitor","guideline":true,' +
    '"focus":"diretriz isort: Import block is un-sorted or un-formatted","location":"a.py:1","reason":"diretriz isort: Import block is un-sorted or un-formatted"},' +
    '{"pattern":"I001","source_type":"ruff","verdict":"monitor","guideline":true,' +
    '"focus":"diretriz isort: Import block is un-sorted or un-formatted","location":"b.py:2","reason":"diretriz isort: Import block is un-sorted or un-formatted"},' +
    '{"pattern":"I001","source_type":"ruff","verdict":"monitor","guideline":true,' +
    '"focus":"diretriz isort: Import block is un-sorted or un-formatted","location":"c.py:3","reason":"diretriz isort: Import block is un-sorted or un-formatted"},' +
    '{"pattern":"I001","source_type":"ruff","verdict":"monitor","guideline":true,' +
    '"focus":"diretriz isort: Import block is un-sorted or un-formatted","location":"d.py:4","reason":"diretriz isort: Import block is un-sorted or un-formatted"},' +
    '{"pattern":"UP037","source_type":"ruff","verdict":"monitor","guideline":true,' +
    '"focus":"diretriz pyupgrade: Remove quotes from type annotation","location":"a.py:8","reason":"diretriz pyupgrade: Remove quotes from type annotation"},' +
    '{"pattern":"SIM103","source_type":"ruff","verdict":"monitor","guideline":true,' +
    '"focus":"diretriz flake8-simplify: Return the condition directly","location":"a.py:9","reason":"diretriz flake8-simplify: Return the condition directly"},' +
    '{"pattern":"B023","source_type":"ruff","verdict":"escalate","location":"a.py:20",' +
    '"reason":"defeito B023 loop","focus":"is this lint finding a defect in the changed lines?"},' +
    '{"pattern":"S110","source_type":"ruff","verdict":"escalate","location":"a.py:30","reason":"S110"},' +
    '{"pattern":"BLE001","source_type":"ruff","verdict":"escalate","location":"a.py:40","reason":"BLE001"}' +
    ']}';
  AssertEquals('defeito B023 loop', RemoraNonMonitorReason(Decisions));
  AssertEquals('', RemoraNonMonitorReason(
    '{"decisions":[{"pattern":"I001","verdict":"monitor","guideline":true,"source_type":"ruff"}]}'));
  FillChar(Rec, SizeOf(Rec), 0);
  Rec.Tier0Source := 'remora';
  Rec.EscalateLLM := True;
  Rec.Summary := 'escalar';
  Rec.RawRemoraJSON := Decisions;
  Report := FormatReviewTier0Report(Rec);
  AssertTrue(Pos('## Diretrizes (ruff)', Report) > 0);
  AssertTrue(Pos('**I001** (4)', Report) > 0);
  AssertTrue(Pos('diretriz isort: Import block is un-sorted or un-formatted', Report) > 0);
  AssertTrue(Pos('a.py:1', Report) > 0);
  AssertTrue(Pos('b.py:2', Report) > 0);
  AssertTrue(Pos('c.py:3', Report) > 0);
  AssertEquals(0, Pos('d.py:4', Report));
  AssertTrue(Pos('**UP037** (1)', Report) > 0);
  AssertTrue(Pos('**SIM103** (1)', Report) > 0);
  AssertEquals(0, Pos('B023', Report));
  AssertEquals(0, Pos('S110', Report));
  AssertEquals(0, Pos('BLE001', Report));
  AssertEquals(0, Pos('defeito', Report));
end;

procedure TTestKpReviewTier0.TestFindingLocationIsRelativeToRoot;
const
  Rel = 'src/connectors/rest_connector.py:8';
var
  InRec: TReviewTier0Input;
  Manifest: TJSONObject;
  Findings: TJSONArray;
  Home, Repo, AbsFile, DotFile: string;

  function LocOf(const Source: string): string;
  var
    n: Integer;
    Finding: TJSONObject;
  begin
    Result := '';
    for n := 0 to Findings.Count - 1 do
    begin
      Finding := Findings.Objects[n];
      if Finding.Get('source_type', '') = Source then
        Exit(Finding.Get('location', ''));
    end;
  end;

  procedure AssertRelative(const Source, Expected: string);
  var
    Loc: string;
  begin
    Loc := LocOf(Source);
    AssertEquals(Source, Expected, Loc);
    AssertEquals(Source + ' has ..', 0, Pos('..', Loc));
    AssertEquals(Source + ' has HOME', 0, Pos(Home, Loc));
    AssertEquals(Source + ' stays absolute', 0, Pos(Repo, Loc));
  end;

begin
  Home := ExcludeTrailingPathDelimiter(GetEnvironmentVariable('HOME'));
  AssertTrue('HOME is set', Home <> '');
  Repo := '/tmp/kp-loc-root';
  AbsFile := Repo + '/src/connectors/rest_connector.py';
  DotFile := Repo + '/src/../src/connectors/rest_connector.py';
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.RootDir := Repo;
  InRec.ScannerJson :=
    '{"shellcheck":[{"file":"' + AbsFile + '","line":8,"level":"warning","code":2086}],' +
    '"ruff":[{"code":"F401","filename":"' + DotFile + '","location":{"row":8,"column":1}}],' +
    '"bandit":{"results":[{"test_id":"B110","filename":"' + AbsFile + '","line_number":8,' +
    '"issue_severity":"LOW","issue_confidence":"HIGH"}]},' +
    '"gitleaks":[{"RuleID":"generic-api-key","File":"/var/outside/rest_connector.py","StartLine":1}]}';
  InRec.SemgrepJson :=
    '{"results":[{"check_id":"tmp.rule-one","path":"' + AbsFile + '","start":{"line":8},' +
    '"extra":{"severity":"WARNING"}}]}';
  Manifest := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    Findings := Manifest.Find('findings') as TJSONArray;
    AssertEquals(5, Findings.Count);
    AssertRelative('shellcheck', Rel);
    AssertRelative('ruff', Rel);
    AssertRelative('bandit', Rel);
    AssertRelative('semgrep', Rel);
    AssertEquals('/var/outside/rest_connector.py:1', LocOf('gitleaks'));
    AssertEquals(0, Pos(Repo, Manifest.AsJSON));
  finally
    Manifest.Free;
  end;

  FillChar(InRec, SizeOf(InRec), 0);
  InRec.RootDir := Repo;
  InRec.ScannerText :=
    '--- bandit ---' + LineEnding +
    '>> Issue: [B110:try_except_pass]' + LineEnding +
    'Severity: Low' + LineEnding +
    'Location: ' + AbsFile + ':4:0' + LineEnding;
  Manifest := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    Findings := Manifest.Find('findings') as TJSONArray;
    AssertEquals(1, Findings.Count);
    AssertEquals('src/connectors/rest_connector.py:4', LocOf('bandit'));
    AssertEquals(0, Pos('..', LocOf('bandit')));
    AssertEquals(0, Pos(Home, LocOf('bandit')));
    AssertEquals(0, Pos(Repo, LocOf('bandit')));
  finally
    Manifest.Free;
  end;

  Repo := Home + '/kp-loc-root';
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.RootDir := Repo;
  InRec.ScannerJson :=
    '{"ruff":[{"code":"F401","filename":"' + Repo + '/src/a.py","location":{"row":3,"column":1}}]}';
  Manifest := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    Findings := Manifest.Find('findings') as TJSONArray;
    AssertEquals(1, Findings.Count);
    AssertEquals('src/a.py:3', LocOf('ruff'));
    AssertEquals(0, Pos('..', LocOf('ruff')));
    AssertEquals(0, Pos(Home, LocOf('ruff')));
  finally
    Manifest.Free;
  end;

  Repo := '/tmp/kp-loc-root';
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.RootDir := Repo;
  InRec.ScannerJson :=
    '{"ruff":[{"code":"F401","filename":"' + Repo + 'x/a.py","location":{"row":1,"column":1}}]}';
  Manifest := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    Findings := Manifest.Find('findings') as TJSONArray;
    AssertEquals(1, Findings.Count);
    AssertEquals(Repo + 'x/a.py:1', LocOf('ruff'));
  finally
    Manifest.Free;
  end;

  FillChar(InRec, SizeOf(InRec), 0);
  InRec.RootDir := Repo;
  InRec.ScannerJson :=
    '{"ruff":[{"code":"F401","filename":"' + Repo + '/src/a..b.py","location":{"row":8,"column":1}}],' +
    '"bandit":{"results":[{"test_id":"B110","filename":"' + Repo + '/v1..2.py","line_number":2,' +
    '"issue_severity":"LOW","issue_confidence":"HIGH"}]}}';
  Manifest := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  try
    Findings := Manifest.Find('findings') as TJSONArray;
    AssertEquals(2, Findings.Count);
    AssertEquals('src/a..b.py:8', LocOf('ruff'));
    AssertEquals('v1..2.py:2', LocOf('bandit'));
    AssertEquals(0, Pos(Repo, LocOf('ruff')));
    AssertEquals(0, Pos(Repo, LocOf('bandit')));
    AssertEquals(0, Pos(Home, LocOf('ruff')));
    AssertEquals(0, Pos(Home, LocOf('bandit')));
  finally
    Manifest.Free;
  end;
end;

function SurfaceSummary(const Diff: string): TJSONObject;
var
  InRec: TReviewTier0Input;
  Root: TJSONObject;
begin
  FillChar(InRec, SizeOf(InRec), 0);
  InRec.DiffText := Diff;
  Root := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
  Result := TJSONObject(Root.Find('summary').Clone);
  Root.Free;
end;

function SynthDir(const Prefix: string): string;
var
  Err: string;
begin
  if not MakePrivateTempDir(Prefix, Result, Err) then
    raise Exception.Create(Err);
end;

procedure WriteLines(const Path, Body: string);
var
  SL: TStringList;
begin
  ForceDirectories(ExtractFilePath(Path));
  SL := TStringList.Create;
  try
    SL.Text := Body;
    SL.SaveToFile(Path);
  finally
    SL.Free;
  end;
end;

procedure TTestKpReviewTier0.TestSyntheticDiffCountsAuthAndNetwork;
var
  Dir, Diff: string;
  Summary: TJSONObject;
begin
  Dir := SynthDir('kp-synth-auth');
  try
    WriteLines(IncludeTrailingPathDelimiter(Dir) + 'app.py',
      'import requests' + LineEnding + 'token = "Bearer secret"' + LineEnding);
    Diff := ReviewSurfaceDiff('', Dir, [Dir]);
    Summary := SurfaceSummary(Diff);
    try
      AssertTrue(Summary.Find('surface_auth') <> nil);
      AssertTrue(Summary.Find('surface_network') <> nil);
      AssertTrue(Summary.Find('surface_auth').AsInteger > 0);
      AssertTrue(Summary.Find('surface_network').AsInteger > 0);
    finally
      Summary.Free;
    end;
  finally
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'app.py');
    RemoveDir(Dir);
  end;
end;

procedure TTestKpReviewTier0.TestSyntheticDiffEmptyDirOmitsSurfaces;
var
  Dir: string;
  Summary: TJSONObject;
begin
  Dir := SynthDir('kp-synth-empty');
  try
    Summary := SurfaceSummary(ReviewSurfaceDiff('', Dir, [Dir]));
    try
      AssertTrue(Summary.Find('surface_auth') = nil);
      AssertTrue(Summary.Find('surface_unexamined_files') = nil);
    finally
      Summary.Free;
    end;
  finally
    RemoveDir(Dir);
  end;
end;

procedure TTestKpReviewTier0.TestSyntheticDiffIgnoresOutsideSymlink;
var
  Dir, OutFile, Link: string;
  Summary: TJSONObject;
begin
  Dir := SynthDir('kp-synth-link');
  OutFile := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-synth-outside-' + IntToStr(GetProcessID) + '.py';
  WriteLines(OutFile, 'token = "Bearer outside"' + LineEnding);
  WriteLines(IncludeTrailingPathDelimiter(Dir) + 'app.py', 'print(1)' + LineEnding);
  Link := IncludeTrailingPathDelimiter(Dir) + 'leak.py';
  {$IFDEF UNIX}
  fpSymlink(PChar(OutFile), PChar(Link));
  {$ENDIF}
  try
    Summary := SurfaceSummary(ReviewSurfaceDiff('', Dir, [Dir]));
    try
      AssertTrue(Summary.Find('surface_auth') <> nil);
      AssertEquals(0, Summary.Find('surface_auth').AsInteger);
    finally
      Summary.Free;
    end;
  finally
    DeleteFile(Link);
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'app.py');
    DeleteFile(OutFile);
    RemoveDir(Dir);
  end;
end;

procedure TTestKpReviewTier0.TestSyntheticDiffNulOrOverCapOmitsSurfaces;
var
  Dir, BigPath: string;
  Summary: TJSONObject;
  FS: TFileStream;
  Buf: array[0..4095] of Byte;
  Left: Integer;
begin
  Dir := SynthDir('kp-synth-nul');
  try
    WriteLines(IncludeTrailingPathDelimiter(Dir) + 'app.py', 'print(1)' + #0 + LineEnding);
    Summary := SurfaceSummary(ReviewSurfaceDiff('', Dir, [Dir]));
    try
      AssertTrue(Summary.Find('surface_auth') = nil);
    finally
      Summary.Free;
    end;
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'app.py');
    BigPath := IncludeTrailingPathDelimiter(Dir) + 'big.py';
    FS := TFileStream.Create(BigPath, fmCreate);
    try
      FillChar(Buf, SizeOf(Buf), Ord('a'));
      Left := (1024 * 1024) + 1;
      while Left > 0 do
        if Left > SizeOf(Buf) then
        begin
          FS.WriteBuffer(Buf, SizeOf(Buf));
          Dec(Left, SizeOf(Buf));
        end
        else
        begin
          FS.WriteBuffer(Buf, Left);
          Left := 0;
        end;
    finally
      FS.Free;
    end;
    Summary := SurfaceSummary(ReviewSurfaceDiff('', Dir, [Dir]));
    try
      AssertTrue(Summary.Find('surface_auth') = nil);
    finally
      Summary.Free;
    end;
    DeleteFile(BigPath);
  finally
    RemoveDir(Dir);
  end;
end;

procedure TTestKpReviewTier0.TestSyntheticDiffTwentyThousandLinesStaysFast;
var
  Dir: string;
  SL: TStringList;
  i: Integer;
  Started: TDateTime;
  Summary: TJSONObject;
begin
  Dir := SynthDir('kp-synth-20k');
  SL := TStringList.Create;
  try
    for i := 1 to 20000 do
      SL.Add('value = ' + IntToStr(i));
    SL.Add('import requests');
    SL.Add('token = "Bearer batch"');
    SL.SaveToFile(IncludeTrailingPathDelimiter(Dir) + 'batch.py');
    Started := Now;
    Summary := SurfaceSummary(ReviewSurfaceDiff('', Dir, [Dir]));
    try
      AssertTrue(MilliSecondsBetween(Now, Started) < 5000);
      AssertTrue(Summary.Find('surface_auth') <> nil);
      AssertTrue(Summary.Find('surface_auth').AsInteger > 0);
      AssertTrue(Summary.Find('surface_network').AsInteger > 0);
    finally
      Summary.Free;
    end;
  finally
    SL.Free;
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'batch.py');
    RemoveDir(Dir);
  end;
end;

procedure TTestKpReviewTier0.TestSyntheticDiffPrTextIsUnchanged;
const
  PRDiff = 'diff --git a/app.py b/app.py' + LineEnding +
    '--- /dev/null' + LineEnding +
    '+++ b/app.py' + LineEnding +
    '@@ -0,0 +1,1 @@' + LineEnding +
    '+print(1)' + LineEnding;
var
  Dir: string;
  Summary: TJSONObject;
begin
  Dir := SynthDir('kp-synth-pr');
  try
    WriteLines(IncludeTrailingPathDelimiter(Dir) + 'app.py', 'token = "Bearer secret"' + LineEnding);
    AssertEquals(PRDiff, ReviewSurfaceDiff(PRDiff, Dir, [Dir]));
    Summary := SurfaceSummary(PRDiff);
    try
      AssertEquals(0, Summary.Find('surface_auth').AsInteger);
    finally
      Summary.Free;
    end;
  finally
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'app.py');
    RemoveDir(Dir);
  end;
end;

procedure TTestKpReviewTier0.TestSyntheticDiffInertMediaAndCodeBearing;
var
  Dir: string;
  Summary: TJSONObject;
begin
  Dir := SynthDir('kp-synth-class');
  try
    WriteLines(IncludeTrailingPathDelimiter(Dir) + 'app.py', 'print(1)' + LineEnding);
    WriteLines(IncludeTrailingPathDelimiter(Dir) + 'logo.png', 'not-really-png' + LineEnding);
    Summary := SurfaceSummary(ReviewSurfaceDiff('', Dir, [Dir]));
    try
      AssertTrue(Summary.Find('surface_unexamined_files') <> nil);
      AssertEquals(0, Summary.Find('surface_unexamined_files').AsInteger);
    finally
      Summary.Free;
    end;
    WriteLines(IncludeTrailingPathDelimiter(Dir) + 'lib.so', 'not-really-elf' + LineEnding);
    Summary := SurfaceSummary(ReviewSurfaceDiff('', Dir, [Dir]));
    try
      AssertEquals(1, Summary.Find('surface_unexamined_files').AsInteger);
      AssertEquals(0, Summary.Find('surface_auth').AsInteger);
    finally
      Summary.Free;
    end;
  finally
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'app.py');
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'logo.png');
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'lib.so');
    RemoveDir(Dir);
  end;
end;

procedure TTestKpReviewTier0.TestSyntheticDiffSkipsGitAndNodeModules;
var
  Dir: string;
  Summary: TJSONObject;
begin
  Dir := SynthDir('kp-synth-skip');
  ForceDirectories(IncludeTrailingPathDelimiter(Dir) + '.git' + DirectorySeparator + 'objects');
  ForceDirectories(IncludeTrailingPathDelimiter(Dir) + 'node_modules' + DirectorySeparator + 'pkg');
  try
    WriteLines(IncludeTrailingPathDelimiter(Dir) + 'app.py', 'print(1)' + LineEnding);
    WriteLines(IncludeTrailingPathDelimiter(Dir) + '.git' + DirectorySeparator + 'objects' +
      DirectorySeparator + 'secret.py', 'token = "Bearer git"' + LineEnding);
    WriteLines(IncludeTrailingPathDelimiter(Dir) + 'node_modules' + DirectorySeparator + 'pkg' +
      DirectorySeparator + 'secret.py', 'token = "Bearer modules"' + LineEnding);
    Summary := SurfaceSummary(ReviewSurfaceDiff('', Dir, [Dir]));
    try
      AssertTrue(Summary.Find('surface_auth') <> nil);
      AssertEquals(0, Summary.Find('surface_auth').AsInteger);
      AssertEquals(0, Summary.Find('surface_unexamined_files').AsInteger);
    finally
      Summary.Free;
    end;
  finally
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'app.py');
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + '.git' + DirectorySeparator + 'objects' +
      DirectorySeparator + 'secret.py');
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'node_modules' + DirectorySeparator + 'pkg' +
      DirectorySeparator + 'secret.py');
    RemoveDir(IncludeTrailingPathDelimiter(Dir) + '.git' + DirectorySeparator + 'objects');
    RemoveDir(IncludeTrailingPathDelimiter(Dir) + '.git');
    RemoveDir(IncludeTrailingPathDelimiter(Dir) + 'node_modules' + DirectorySeparator + 'pkg');
    RemoveDir(IncludeTrailingPathDelimiter(Dir) + 'node_modules');
    RemoveDir(Dir);
  end;
end;

procedure SaveShortLines(const Path, Line: string; Count: Integer; const Marker: string);
var
  SL: TStringList;
  i: Integer;
begin
  SL := TStringList.Create;
  try
    for i := 1 to Count do
      SL.Add(Line);
    if Marker <> '' then
      SL.Add(Marker);
    SL.SaveToFile(Path);
  finally
    SL.Free;
  end;
end;

procedure TTestKpReviewTier0.TestSyntheticDiffHundredThousandLinesStaysFast;
var
  Dir, Path, Diff: string;
  Started: TDateTime;
  Ms: Integer;
  Summary: TJSONObject;
begin
  Dir := SynthDir('kp-synth-100k');
  Path := IncludeTrailingPathDelimiter(Dir) + 'wide.py';
  try
    SaveShortLines(Path, 'abcdefgh', 99999, 'token = "Bearer kpworst"');
    Started := Now;
    Diff := ReviewSurfaceDiff('', Dir, [Dir]);
    Summary := SurfaceSummary(Diff);
    Ms := MilliSecondsBetween(Now, Started);
    try
      if Ms >= 2000 then
        Fail('100k lines took ' + IntToStr(Ms) + ' ms');
      AssertTrue(Summary.Find('surface_auth') <> nil);
      AssertTrue(Summary.Find('surface_auth').AsInteger > 0);
    finally
      Summary.Free;
    end;
  finally
    DeleteFile(Path);
    RemoveDir(Dir);
  end;
end;

procedure TTestKpReviewTier0.TestSyntheticDiffNearTotalCapStaysFast;
var
  Dir, SmallDir, Path, Diff: string;
  i: Integer;
  SmallMs, LargeMs: Int64;
  Started: TDateTime;
  Summary: TJSONObject;
begin
  { One file is an eighth of the eight-file tree. Linear work stays near 8x.
    Quadratic work lands near 64x. 32x still fails that regression and does
    not use a fixed wall clock. }
  SmallDir := SynthDir('kp-synth-1m');
  Dir := SynthDir('kp-synth-8m');
  try
    SaveShortLines(IncludeTrailingPathDelimiter(SmallDir) + 'f.py',
      'abcdefgh', 116000, 'token = "Bearer kpworst"');
    Started := Now;
    Diff := ReviewSurfaceDiff('', SmallDir, [SmallDir]);
    Summary := SurfaceSummary(Diff);
    SmallMs := MilliSecondsBetween(Now, Started);
    Summary.Free;
    Summary := nil;
    if SmallMs < 1 then
      SmallMs := 1;
    for i := 1 to 7 do
      SaveShortLines(IncludeTrailingPathDelimiter(Dir) + 'f' + IntToStr(i) + '.py',
        'abcdefgh', 116000, '');
    SaveShortLines(IncludeTrailingPathDelimiter(Dir) + 'f8.py',
      'abcdefgh', 116000, 'token = "Bearer kpworst"');
    Started := Now;
    Diff := ReviewSurfaceDiff('', Dir, [Dir]);
    Summary := SurfaceSummary(Diff);
    LargeMs := MilliSecondsBetween(Now, Started);
    try
      if LargeMs >= SmallMs * 32 then
        Fail('near 8 MiB took ' + IntToStr(LargeMs) + ' ms against ' +
          IntToStr(SmallMs) + ' ms for one eighth');
      AssertTrue(Summary.Find('surface_auth') <> nil);
      AssertTrue(Summary.Find('surface_auth').AsInteger > 0);
    finally
      Summary.Free;
    end;
  finally
    DeleteFile(IncludeTrailingPathDelimiter(SmallDir) + 'f.py');
    RemoveDir(SmallDir);
    for i := 1 to 8 do
    begin
      Path := IncludeTrailingPathDelimiter(Dir) + 'f' + IntToStr(i) + '.py';
      DeleteFile(Path);
    end;
    RemoveDir(Dir);
  end;
end;

initialization
  RegisterTest(TTestKpReviewTier0);
end.
