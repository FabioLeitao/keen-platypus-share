unit testkpcodereview;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestCodeReview = class(TTestCase)
  published
    procedure TestHelp;
    procedure TestMissingTarget;
    procedure TestCargoWalk;
    procedure TestHasExtFile;
    procedure TestSemgrepExecFailureIsCoverageGap;
    procedure TestSemgrepLintFindingIsNotCoverageGap;
    procedure TestSemgrepReportedErrorLineAnchored;
    procedure TestSemgrepReportedErrorTracebackAnchored;
    procedure TestSemgrepEnvRestoredAfterCodeReview;
    procedure TestSemgrepJsonOutputOnlyWhenEnvIsSet;
    procedure TestScannerJsonStaysOutOfTheHumanReport;
    procedure TestHasExtDashDirectoryDoesNotDelete;
    procedure TestArgSafePathDashRelative;
    procedure TestArgSafePathAbsoluteUnchanged;
    procedure TestArgSafePathDotSlash;
    procedure TestExtensionlessShebangRoutesAndSkipsBinary;
    procedure TestRuffTrustedArgsIgnoreHostileTree;
    procedure TestPyprojectRuffTable;
    procedure TestReviewTrustFlags;
    procedure TestBanditSkipsWhenTrustHasNoIni;
    procedure TestBanditSkipsWhenArmFails;
    procedure TestSecretSkipsWhenBaseCopyMissing;
    procedure TestSemgrepNegationSkipsTheScan;
    procedure TestSemgrepArgsCarryBaseExcludes;
    procedure TestSecretBaseSurvivesHostileTreeAndGitDir;
    procedure TestHiddenDirShebangScriptOnce;
    procedure TestBanditJsonKeepsExtensionlessShebangFinding;
    procedure TestGitleaksMissingIsSkipped;
    procedure TestGitleaksExitAboveOneDropsTheReport;
    procedure TestGitleaksExitOneKeepsTheReport;
    procedure TestMalformedSkipDirsFallBack;
  end;

implementation

uses
  fpjson, jsonparser, kpcommon, kpcodereview, kpcodereviewset, kpcodereviewpr, kpreviewtier0,
  kpreviewphased, kpsecuretemp, BaseUnix;

function BanditFailTempName(const Prefix: string): string;
begin
  Result := '/proc/kp-bandit-not-a-dir/' + Prefix;
end;

type
  TTempEnv = array[0..2] of string;

const
  TempEnvNames: array[0..2] of string = ('TMPDIR', 'TMP', 'TEMP');

{ keen-platypus#463: the real semgrep writes $TMPDIR/semgrep-mcp on every run.
  A test that runs it points TMPDIR, TMP and TEMP at a private dir of its own
  (removed in its finally), so nothing is left in the run's temp dir. }
procedure PushTempEnv(const Dir: string; out Prev: TTempEnv);
var
  i: Integer;
begin
  for i := 0 to High(TempEnvNames) do
  begin
    Prev[i] := KpGetenv(TempEnvNames[i]);
    KpSetEnv(TempEnvNames[i], Dir);
  end;
end;

procedure PopTempEnv(const Prev: TTempEnv);
var
  i: Integer;
begin
  for i := 0 to High(TempEnvNames) do
    KpSetEnv(TempEnvNames[i], Prev[i]);
end;

procedure WriteTextFile(const Path, Body: string);
var
  F: TextFile;
begin
  AssignFile(F, Path);
  Rewrite(F);
  try
    Write(F, Body);
  finally
    CloseFile(F);
  end;
end;

procedure TTestCodeReview.TestHelp;
var
  OutT, ErrT: string;
  Code: Integer;
begin
  AssertTrue(RunCodeReview(['--help'], OutT, ErrT, Code));
  AssertEquals(0, Code);
  AssertTrue(Pos('uso: kp-code-review', OutT) > 0);
end;

procedure TTestCodeReview.TestMissingTarget;
var
  OutT, ErrT: string;
  Code: Integer;
begin
  AssertFalse(RunCodeReview([], OutT, ErrT, Code));
  AssertEquals(ExitCRUsage, Code);
end;

procedure TTestCodeReview.TestCargoWalk;
var
  Root, Manifest: string;
begin
  Root := GetEnvironmentVariable('KP_TEST_FIXTURE_ROOT');
  if Root = '' then
    Root := ExpandFileName(ExtractFilePath(ParamStr(0)) + '../../tests/fixtures/rust-mini-crate/src/lib.rs');
  if not FileExists(Root) then
  begin
    Root := ExpandFileName(GetCurrentDir + '/tests/fixtures/rust-mini-crate/src/lib.rs');
    if not FileExists(Root) then
      Exit;
  end;
  Manifest := FindNearestCargoManifest(Root);
  AssertTrue(Pos('Cargo.toml', Manifest) > 0);
end;

procedure TTestCodeReview.TestHasExtDashDirectoryDoesNotDelete;
var
  Work, OldCwd, Keep: string;
begin
  Work := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-hasext-dash-' + IntToStr(GetProcessID);
  OldCwd := GetCurrentDir;
  Keep := IncludeTrailingPathDelimiter(Work) + 'keep.py';
  try
    ForceDirectories(Work);
    SetCurrentDir(Work);
    ForceDirectories('-delete');
    with TStringList.Create do
    try
      Add('x = 1');
      SaveToFile(Keep);
    finally
      Free;
    end;
    AssertTrue(FileExists(Keep));
    HasExt('-delete', 'py');
    AssertTrue('keep.py survived find', FileExists(Keep));
  finally
    SetCurrentDir(OldCwd);
    DeleteFile(Keep);
    RemoveDir(IncludeTrailingPathDelimiter(Work) + '-delete');
    RemoveDir(Work);
  end;
end;

procedure TTestCodeReview.TestArgSafePathDashRelative;
var
  Work, OldCwd, Got: string;
begin
  Work := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-arg-safe-' + IntToStr(GetProcessID);
  OldCwd := GetCurrentDir;
  try
    ForceDirectories(Work);
    SetCurrentDir(Work);
    ForceDirectories('-delete');
    Got := ArgSafePath('-delete');
    AssertTrue(Length(Got) > 0);
    AssertTrue(Got[1] <> '-');
    AssertEquals(ExpandFileName('-delete'), Got);
    AssertTrue(DirectoryExists(Got));
  finally
    SetCurrentDir(OldCwd);
    RemoveDir(IncludeTrailingPathDelimiter(Work) + '-delete');
    RemoveDir(Work);
  end;
end;

procedure TTestCodeReview.TestArgSafePathAbsoluteUnchanged;
var
  Abs, Got: string;
begin
  Abs := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-arg-safe-abs-' + IntToStr(GetProcessID);
  ForceDirectories(Abs);
  try
    Got := ArgSafePath(Abs);
    AssertEquals(ExpandFileName(Abs), Got);
  finally
    RemoveDir(Abs);
  end;
end;

procedure TTestCodeReview.TestArgSafePathDotSlash;
var
  Work, OldCwd, Rel, Got: string;
begin
  Work := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-arg-safe-rel-' + IntToStr(GetProcessID);
  OldCwd := GetCurrentDir;
  try
    ForceDirectories(Work);
    SetCurrentDir(Work);
    Rel := './kp-dot-x';
    with TStringList.Create do
    try
      Add('x');
      SaveToFile(Work + DirectorySeparator + 'kp-dot-x');
    finally
      Free;
    end;
    Got := ArgSafePath(Rel);
    AssertTrue(Got[1] <> '-');
    AssertEquals(ExpandFileName(Rel), Got);
    AssertTrue(FileExists(Got));
  finally
    SetCurrentDir(OldCwd);
    DeleteFile(IncludeTrailingPathDelimiter(Work) + 'kp-dot-x');
    RemoveDir(Work);
  end;
end;

procedure TTestCodeReview.TestHasExtFile;
var
  F: string;
begin
  F := GetTempFileName;
  with TStringList.Create do
  try
    Add('print(1)');
    SaveToFile(F + '.py');
    AssertTrue(HasExt(F + '.py', 'py'));
    AssertFalse(HasExt(F + '.py', 'rs'));
  finally
    Free;
    DeleteFile(F + '.py');
  end;
end;

procedure TTestCodeReview.TestSemgrepExecFailureIsCoverageGap;
var
  Review, Line: string;
begin
  Review :=
    '--- semgrep p/default + p/secrets ---' + LineEnding +
    '[ERROR]: Cannot create auto config when metrics are off' + LineEnding +
    '[!] semgrep: falhou — erro de execução (exit 2), não é achado de lint' +
    LineEnding;
  Line := ScannerCoverageLine(Review);
  AssertEquals('Cobertura: 0/1 scanners (semgrep: falhou)', Line);
  AssertTrue(Pos('achado real de lint', Line) = 0);
end;

procedure TTestCodeReview.TestSemgrepLintFindingIsNotCoverageGap;
var
  Review: string;
begin
  Review :=
    '--- semgrep p/python + p/secrets ---' + LineEnding +
    'finding' + LineEnding +
    '[!] semgrep p/python + p/secrets: exit != 0 (achado real de lint, ou timeout 60s — ver saída acima)' +
    LineEnding;
  AssertEquals('', ScannerCoverageLine(Review));
end;

procedure TTestCodeReview.TestSemgrepReportedErrorLineAnchored;
const
  Msg = '[ERROR] Cannot create auto config when metrics are off';
begin
  AssertTrue(SemgrepReportedError(Msg));
  AssertTrue(SemgrepReportedError('noise' + #10 + Msg));
  AssertFalse(SemgrepReportedError('  12│ log("[ERROR] disk full")'));
  AssertFalse(SemgrepReportedError('rule message mentions [ERROR] mid-line'));
  AssertFalse(SemgrepReportedError(''));
end;

procedure TTestCodeReview.TestSemgrepReportedErrorTracebackAnchored;
const
  Tb = 'Traceback (most recent call last):';
begin
  AssertTrue(SemgrepReportedError(Tb + #10 + '  File "x.py", line 1' + #10 +
    'OSError: [Errno 30] Read-only file system'));
  AssertTrue(SemgrepReportedError('noise' + #10 + Tb + #10 + 'OSError: [Errno 30]'));
  AssertFalse(SemgrepReportedError('  12│ log("Traceback (most recent call last):")'));
  AssertFalse(SemgrepReportedError('rule cites Traceback (most recent call last): mid-line'));
end;

procedure TTestCodeReview.TestSemgrepEnvRestoredAfterCodeReview;
var
  OutT, ErrT, Md, Stub, PrevPath: string;
  Code: Integer;
begin
  Stub := GetEnvironmentVariable('KP_TEST_FIXTURE_ROOT');
  if Stub <> '' then
    Stub := IncludeTrailingPathDelimiter(Stub) + 'bin-stubs'
  else
    Stub := ExpandFileName(ExtractFilePath(ParamStr(0)) + '../../tests/fixtures/bin-stubs');
  if not FileExists(IncludeTrailingPathDelimiter(Stub) + 'semgrep') then
    Fail('semgrep stub not found at ' + Stub + ' (set KP_TEST_FIXTURE_ROOT or run from fpc/tests)');
  Md := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-cr-semgrep-env-' + IntToStr(GetProcessID) + '.md';
  with TStringList.Create do
  try
    Add('# sample');
    SaveToFile(Md);
  finally
    Free;
  end;
  PrevPath := KpGetenv('PATH');
  { PathSeparator (':'), not PathDelim ('/'): with '/' the stub dir never
    reached PATH and the real semgrep ran, leaving semgrep-mcp behind (#463). }
  KpSetEnv('PATH', Stub + PathSeparator + PrevPath);
  KpSetEnv('SEMGREP_SETTINGS_FILE', '');
  KpSetEnv('SEMGREP_LOG_FILE', '');
  KpSetEnv('SEMGREP_ENABLE_VERSION_CHECK', '');
  KpSetEnv('KP_SEMGREP_STUB_EXIT', '0');
  try
    AssertTrue(RunCodeReview([Md], OutT, ErrT, Code));
    AssertEquals('', KpGetenv('SEMGREP_SETTINGS_FILE'));
    AssertEquals('', KpGetenv('SEMGREP_LOG_FILE'));
    AssertEquals('', KpGetenv('SEMGREP_ENABLE_VERSION_CHECK'));
  finally
    KpSetEnv('PATH', PrevPath);
    KpSetEnv('KP_SEMGREP_STUB_EXIT', '');
    DeleteFile(Md);
  end;
end;

procedure TTestCodeReview.TestSemgrepJsonOutputOnlyWhenEnvIsSet;
var
  OutT, ErrT, Md, Stub, PrevPath, Log: string;
  Code: Integer;
  SL: TStringList;
begin
  Stub := GetEnvironmentVariable('KP_TEST_FIXTURE_ROOT');
  if Stub <> '' then
    Stub := IncludeTrailingPathDelimiter(Stub) + 'bin-stubs'
  else
    Stub := ExpandFileName(ExtractFilePath(ParamStr(0)) + '../../tests/fixtures/bin-stubs');
  if not FileExists(IncludeTrailingPathDelimiter(Stub) + 'semgrep') then
    Fail('semgrep stub not found at ' + Stub);
  Md := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-cr-semgrep-json-' + IntToStr(GetProcessID) + '.md';
  Log := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-cr-semgrep-json-' + IntToStr(GetProcessID) + '.log';
  with TStringList.Create do
  try
    Add('# sample');
    SaveToFile(Md);
  finally
    Free;
  end;
  PrevPath := KpGetenv('PATH');
  KpSetEnv('PATH', IncludeTrailingPathDelimiter(Stub) + ':' + PrevPath);
  KpSetEnv('KP_SEMGREP_STUB_LOG', Log);
  KpSetEnv('KP_SEMGREP_STUB_EXIT', '0');
  KpSetEnv('KP_CODE_REVIEW_SEMGREP_JSON', '');
  SL := TStringList.Create;
  try
    DeleteFile(Log);
    AssertTrue(RunCodeReview([Md], OutT, ErrT, Code));
    SL.LoadFromFile(Log);
    AssertEquals(0, Pos('--json-output=', SL.Text));
    DeleteFile(Log);
    KpSetEnv('KP_CODE_REVIEW_SEMGREP_JSON', '/tmp/kp-semgrep-json-test/semgrep.json');
    AssertTrue(RunCodeReview([Md], OutT, ErrT, Code));
    SL.LoadFromFile(Log);
    AssertTrue(Pos('--json-output=/tmp/kp-semgrep-json-test/semgrep.json', SL.Text) > 0);
    AssertEquals(0, Pos('semgrep.json', OutT));
  finally
    SL.Free;
    KpSetEnv('PATH', PrevPath);
    KpSetEnv('KP_SEMGREP_STUB_LOG', '');
    KpSetEnv('KP_SEMGREP_STUB_EXIT', '');
    KpSetEnv('KP_CODE_REVIEW_SEMGREP_JSON', '');
    DeleteFile(Md);
    DeleteFile(Log);
  end;
end;

procedure TTestCodeReview.TestScannerJsonStaysOutOfTheHumanReport;
var
  OutT, ErrT, Bin, JsonDir, Py, PrevPath, Body: string;
  Code: Integer;
  SL: TStringList;
  Names: array[0..4] of string;
  i: Integer;
begin
  Bin := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-scan-bin-' + IntToStr(GetProcessID);
  JsonDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-scan-json-' + IntToStr(GetProcessID);
  AssertEquals(0, fpMkdir(Bin, &700));
  AssertEquals(0, fpMkdir(JsonDir, &700));
  Names[0] := 'ruff';
  Names[1] := 'shellcheck';
  Names[2] := 'bandit';
  Names[3] := 'gitleaks';
  Names[4] := 'semgrep';
  Body :=
    '#!/bin/sh' + LineEnding +
    'report=""' + LineEnding +
    'prev=""' + LineEnding +
    'json=0' + LineEnding +
    'for a in "$@"; do' + LineEnding +
    '  if [ "$prev" = "--report-path" ]; then report=$a; fi' + LineEnding +
    '  case "$a" in' + LineEnding +
    '    --output-format|-f|--report-format) json=1 ;;' + LineEnding +
    '  esac' + LineEnding +
    '  prev=$a' + LineEnding +
    'done' + LineEnding +
    'if [ -n "$report" ]; then' + LineEnding +
    '  printf ''%s\n'' ''[{"RuleID":"generic-api-key","File":"src/app.py","StartLine":1}]'' > "$report"' +
    LineEnding +
    'fi' + LineEnding +
    'if [ "$json" = 1 ]; then' + LineEnding +
    '  printf ''%s\n'' ''[{"code":"F401","filename":"src/app.py","location":{"row":1,"column":1}}]''' +
    LineEnding +
    'else' + LineEnding +
    '  printf ''%s\n'' "HUMAN-$(basename "$0")"' + LineEnding +
    'fi' + LineEnding +
    'exit 0' + LineEnding;
  SL := TStringList.Create;
  try
    SL.Text := Body;
    for i := 0 to 4 do
    begin
      SL.SaveToFile(IncludeTrailingPathDelimiter(Bin) + Names[i]);
      fpChmod(IncludeTrailingPathDelimiter(Bin) + Names[i], &755);
    end;
    Py := IncludeTrailingPathDelimiter(JsonDir) + 'sample.py';
    SL.Text := 'print(1)' + LineEnding;
    SL.SaveToFile(Py);
  finally
    SL.Free;
  end;
  PrevPath := KpGetenv('PATH');
  KpSetEnv('PATH', IncludeTrailingPathDelimiter(Bin) + ':' + PrevPath);
  KpSetEnv('KP_CODE_REVIEW_RUFF_JSON', IncludeTrailingPathDelimiter(JsonDir) + 'ruff.json');
  KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_JSON', IncludeTrailingPathDelimiter(JsonDir) + 'shellcheck.json');
  KpSetEnv('KP_CODE_REVIEW_BANDIT_JSON', IncludeTrailingPathDelimiter(JsonDir) + 'bandit.json');
  KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', IncludeTrailingPathDelimiter(JsonDir) + 'gitleaks.json');
  try
    AssertTrue(RunCodeReview([Py], OutT, ErrT, Code));
    AssertTrue(Pos('HUMAN-ruff', OutT) > 0);
    AssertEquals(0, Pos('F401', OutT));
    AssertEquals(0, Pos('generic-api-key', OutT));
    SL := TStringList.Create;
    try
      SL.LoadFromFile(IncludeTrailingPathDelimiter(JsonDir) + 'ruff.json');
      AssertTrue(Pos('F401', SL.Text) > 0);
      SL.LoadFromFile(IncludeTrailingPathDelimiter(JsonDir) + 'gitleaks.json');
      AssertTrue(Pos('generic-api-key', SL.Text) > 0);
      SL.LoadFromFile(IncludeTrailingPathDelimiter(JsonDir) + 'bandit.json');
      AssertTrue(Pos('F401', SL.Text) > 0);
    finally
      SL.Free;
    end;
  finally
    KpSetEnv('PATH', PrevPath);
    KpSetEnv('KP_CODE_REVIEW_RUFF_JSON', '');
    KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_JSON', '');
    KpSetEnv('KP_CODE_REVIEW_BANDIT_JSON', '');
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', '');
    for i := 0 to 4 do
      DeleteFile(IncludeTrailingPathDelimiter(Bin) + Names[i]);
    DeleteFile(Py);
    DeleteFile(IncludeTrailingPathDelimiter(JsonDir) + 'ruff.json');
    DeleteFile(IncludeTrailingPathDelimiter(JsonDir) + 'shellcheck.json');
    DeleteFile(IncludeTrailingPathDelimiter(JsonDir) + 'bandit.json');
    DeleteFile(IncludeTrailingPathDelimiter(JsonDir) + 'gitleaks.json');
    RemoveDir(Bin);
    RemoveDir(JsonDir);
  end;
end;

procedure WriteExe(const Path, Body: string);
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
  fpChmod(Path, &755);
end;

procedure TTestCodeReview.TestBanditJsonKeepsExtensionlessShebangFinding;
var
  Work, Bin, JsonPath, PrevPath, OutT, ErrT, Piece: string;
  Code: Integer;
  InRec: TReviewTier0Input;
  Manifest, Finding: TJSONObject;
  Findings: TJSONArray;
  i: Integer;
  Seen: Boolean;
begin
  Work := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-bandit-shebang-' + IntToStr(GetProcessID);
  Bin := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-bandit-stub-' + IntToStr(GetProcessID);
  JsonPath := IncludeTrailingPathDelimiter(Work) + 'bandit.json';
  AssertEquals(0, fpMkdir(Work, &700));
  AssertEquals(0, fpMkdir(Bin, &700));
  WriteExe(IncludeTrailingPathDelimiter(Work) + 'runpy',
    '#!/usr/bin/env python3' + LineEnding + 'assert True' + LineEnding);
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'ruff', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'shellcheck', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'semgrep', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'gitleaks', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  { The runner does not install bandit. The stub records the extensionless
    file on the JSON argv and prints the B101 the manifest must keep. }
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'bandit',
    '#!/bin/sh' + LineEnding +
    'json=0' + LineEnding +
    'found=0' + LineEnding +
    'for a in "$@"; do' + LineEnding +
    '  case "$a" in' + LineEnding +
    '    json) json=1 ;;' + LineEnding +
    '    */runpy|runpy) found=1 ;;' + LineEnding +
    '  esac' + LineEnding +
    'done' + LineEnding +
    'if [ "$json" -eq 1 ] && [ "$found" -eq 1 ]; then' + LineEnding +
    '  printf ''%s\n'' ''{"results":[{"test_id":"B101","filename":"runpy","line_number":2,"issue_severity":"LOW","issue_confidence":"HIGH"}]}''' + LineEnding +
    'fi' + LineEnding +
    'exit 0' + LineEnding);
  PrevPath := KpGetenv('PATH');
  KpSetEnv('PATH', IncludeTrailingPathDelimiter(Bin) + ':' + PrevPath);
  KpSetEnv('KP_CODE_REVIEW_BANDIT_JSON', JsonPath);
  try
    AssertTrue(RunCodeReview([Work], OutT, ErrT, Code));
    AssertTrue('bandit json exists', FileExists(JsonPath));
    with TStringList.Create do
    try
      LoadFromFile(JsonPath);
      Piece := Text;
    finally
      Free;
    end;
    FillChar(InRec, SizeOf(InRec), 0);
    InRec.RootDir := Work;
    InRec.ScannerJson := '{"bandit":' + Piece + '}';
    Manifest := GetJSON(BuildReviewManifest(InRec)) as TJSONObject;
    try
      Findings := Manifest.Find('findings') as TJSONArray;
      Seen := False;
      for i := 0 to Findings.Count - 1 do
      begin
        Finding := Findings.Objects[i];
        if (Finding.Get('source_type', '') = 'bandit') and
          (Finding.Get('pattern', '') = 'B101') and
          (Finding.Get('location', '') = 'runpy:2') then
          Seen := True;
      end;
      AssertTrue('B101 runpy:2 in the manifest', Seen);
    finally
      Manifest.Free;
    end;
  finally
    KpSetEnv('PATH', PrevPath);
    KpSetEnv('KP_CODE_REVIEW_BANDIT_JSON', '');
    DeleteFile(IncludeTrailingPathDelimiter(Work) + 'runpy');
    DeleteFile(JsonPath);
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'ruff');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'shellcheck');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'semgrep');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'gitleaks');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'bandit');
    RemoveDir(Bin);
    RemoveDir(Work);
  end;
end;

procedure InstallClosedPath(const Bin: string);
begin
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'ruff', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'bandit', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'shellcheck', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'semgrep', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  if fpSymlink(PChar('/bin/sh'), PChar(IncludeTrailingPathDelimiter(Bin) + 'sh')) <> 0 then
    raise Exception.Create('symlink sh');
  if fpSymlink(PChar('/usr/bin/env'), PChar(IncludeTrailingPathDelimiter(Bin) + 'env')) <> 0 then
    raise Exception.Create('symlink env');
  if fpSymlink(PChar('/usr/bin/find'), PChar(IncludeTrailingPathDelimiter(Bin) + 'find')) <> 0 then
    raise Exception.Create('symlink find');
end;

function GitleaksReportStub(const WriteBody, ExitCode: string): string;
begin
  Result :=
    '#!/bin/sh' + LineEnding +
    'report=""' + LineEnding +
    'prev=""' + LineEnding +
    'for a in "$@"; do' + LineEnding +
    '  if [ "$prev" = "--report-path" ]; then report=$a; fi' + LineEnding +
    '  prev=$a' + LineEnding +
    'done' + LineEnding +
    'printf ''%s\n'' ''' + WriteBody + ''' > "$report"' + LineEnding +
    'exit ' + ExitCode + LineEnding;
end;

procedure TTestCodeReview.TestGitleaksMissingIsSkipped;
var
  Work, Bin, JsonPath, PrevPath, OutT, ErrT, Manifest: string;
  Code: Integer;
  InRec: TReviewTier0Input;
  Root: TJSONObject;
begin
  Work := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-gitleaks-miss-' + IntToStr(GetProcessID);
  Bin := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-gitleaks-miss-bin-' + IntToStr(GetProcessID);
  JsonPath := IncludeTrailingPathDelimiter(Work) + 'gitleaks.json';
  AssertEquals(0, fpMkdir(Work, &700));
  AssertEquals(0, fpMkdir(Bin, &700));
  WriteExe(IncludeTrailingPathDelimiter(Work) + 'sample.py', 'print(1)' + LineEnding);
  InstallClosedPath(Bin);
  PrevPath := KpGetenv('PATH');
  KpSetEnv('PATH', ExcludeTrailingPathDelimiter(Bin));
  KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', JsonPath);
  try
    AssertTrue(RunCodeReview([IncludeTrailingPathDelimiter(Work) + 'sample.py'], OutT, ErrT, Code));
    AssertTrue('absent marker', Pos('[!] gitleaks não instalado', OutT) > 0);
    FillChar(InRec, SizeOf(InRec), 0);
    InRec.ScannerText := OutT;
    Manifest := BuildReviewManifest(InRec);
    Root := GetJSON(Manifest) as TJSONObject;
    try
      AssertTrue(Pos('gitleaks', Root.Find('summary').FindPath('tools_skipped').AsString) > 0);
    finally
      Root.Free;
    end;
    Manifest := IncompleteCoverageReason(Manifest);
    AssertTrue(Pos('cobertura incompleta:', Manifest) = 1);
    AssertTrue(Pos('gitleaks', Manifest) > 0);
  finally
    KpSetEnv('PATH', PrevPath);
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', '');
    DeleteFile(IncludeTrailingPathDelimiter(Work) + 'sample.py');
    DeleteFile(JsonPath);
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'ruff');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'bandit');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'shellcheck');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'semgrep');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'gitleaks');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'sh');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'env');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'find');
    RemoveDir(Bin);
    RemoveDir(Work);
  end;
end;

procedure TTestCodeReview.TestGitleaksExitAboveOneDropsTheReport;
var
  Work, Bin, JsonPath, PrevPath, OutT, ErrT, Manifest: string;
  Code: Integer;
  InRec: TReviewTier0Input;
  Root: TJSONObject;
begin
  Work := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-gitleaks-fail-' + IntToStr(GetProcessID);
  Bin := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-gitleaks-fail-bin-' + IntToStr(GetProcessID);
  JsonPath := IncludeTrailingPathDelimiter(Work) + 'gitleaks.json';
  AssertEquals(0, fpMkdir(Work, &700));
  AssertEquals(0, fpMkdir(Bin, &700));
  WriteExe(IncludeTrailingPathDelimiter(Work) + 'sample.py', 'print(1)' + LineEnding);
  InstallClosedPath(Bin);
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'gitleaks', GitleaksReportStub('[]', '2'));
  PrevPath := KpGetenv('PATH');
  KpSetEnv('PATH', ExcludeTrailingPathDelimiter(Bin));
  KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', JsonPath);
  try
    AssertTrue(RunCodeReview([IncludeTrailingPathDelimiter(Work) + 'sample.py'], OutT, ErrT, Code));
    AssertFalse('report still present after exit 2', FileExists(JsonPath));
    AssertTrue('exit 2 marker', Pos('gitleaks: exit 2', OutT) > 0);
    FillChar(InRec, SizeOf(InRec), 0);
    InRec.ScannerText := OutT;
    Manifest := BuildReviewManifest(InRec);
    Root := GetJSON(Manifest) as TJSONObject;
    try
      AssertTrue(Pos('gitleaks', Root.Find('summary').FindPath('tools_unparsed').AsString) > 0);
    finally
      Root.Free;
    end;
    Manifest := IncompleteCoverageReason(Manifest);
    AssertTrue(Pos('cobertura incompleta:', Manifest) = 1);
    AssertTrue(Pos('gitleaks', Manifest) > 0);
  finally
    KpSetEnv('PATH', PrevPath);
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', '');
    DeleteFile(IncludeTrailingPathDelimiter(Work) + 'sample.py');
    DeleteFile(JsonPath);
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'ruff');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'bandit');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'shellcheck');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'semgrep');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'gitleaks');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'sh');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'env');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'find');
    RemoveDir(Bin);
    RemoveDir(Work);
  end;
end;

procedure TTestCodeReview.TestGitleaksExitOneKeepsTheReport;
var
  Work, Bin, JsonPath, PrevPath, OutT, ErrT, Body: string;
  Code: Integer;
  SL: TStringList;
begin
  Work := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-gitleaks-hit-' + IntToStr(GetProcessID);
  Bin := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-gitleaks-hit-bin-' + IntToStr(GetProcessID);
  JsonPath := IncludeTrailingPathDelimiter(Work) + 'gitleaks.json';
  AssertEquals(0, fpMkdir(Work, &700));
  AssertEquals(0, fpMkdir(Bin, &700));
  WriteExe(IncludeTrailingPathDelimiter(Work) + 'sample.py', 'print(1)' + LineEnding);
  InstallClosedPath(Bin);
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'gitleaks',
    GitleaksReportStub('[{"RuleID":"generic-api-key","File":"sample.py","StartLine":1}]', '1'));
  PrevPath := KpGetenv('PATH');
  KpSetEnv('PATH', ExcludeTrailingPathDelimiter(Bin));
  KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', JsonPath);
  try
    AssertTrue(RunCodeReview([IncludeTrailingPathDelimiter(Work) + 'sample.py'], OutT, ErrT, Code));
    AssertEquals('exit 1 is a finding, not a failed run', 0, Pos('gitleaks: exit', OutT));
    AssertTrue('exit 1 report stays', FileExists(JsonPath));
    SL := TStringList.Create;
    try
      SL.LoadFromFile(JsonPath);
      Body := SL.Text;
    finally
      SL.Free;
    end;
    AssertTrue(Pos('generic-api-key', Body) > 0);
  finally
    KpSetEnv('PATH', PrevPath);
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', '');
    DeleteFile(IncludeTrailingPathDelimiter(Work) + 'sample.py');
    DeleteFile(JsonPath);
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'ruff');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'bandit');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'shellcheck');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'semgrep');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'gitleaks');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'sh');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'env');
    DeleteFile(IncludeTrailingPathDelimiter(Bin) + 'find');
    RemoveDir(Bin);
    RemoveDir(Work);
  end;
end;

function Listed(const Files: TStringList; const Name: string): Boolean;
var
  i: Integer;
begin
  Result := False;
  if Files = nil then
    Exit;
  for i := 0 to Files.Count - 1 do
    if ExtractFileName(Files[i]) = Name then
      Exit(True);
end;

function ArgvHasBase(const Args: TCodeReviewArgv; const Name: string): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to High(Args) do
    if ExtractFileName(Args[i]) = Name then
      Exit(True);
end;

procedure TTestCodeReview.TestExtensionlessShebangRoutesAndSkipsBinary;
var
  Dir, Marker, Blob: string;
  PythonFiles, ShellFiles, Unassigned: TStringList;
  Ruff, BanditExtra, ShellArgv: TCodeReviewArgv;
  Report: string;

  procedure WriteText(const Name, Body: string; Executable: Boolean);
  var
    SL: TStringList;
    P: string;
  begin
    P := IncludeTrailingPathDelimiter(Dir) + Name;
    SL := TStringList.Create;
    try
      SL.Text := Body;
      SL.SaveToFile(P);
    finally
      SL.Free;
    end;
    if Executable then
      fpChmod(P, &755);
  end;

begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-shebang-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  Marker := IncludeTrailingPathDelimiter(Dir) + 'executed-marker';
  PythonFiles := TStringList.Create;
  ShellFiles := TStringList.Create;
  Unassigned := TStringList.Create;
  try
    WriteText('runbash', '#!/usr/bin/env bash' + LineEnding + 'touch ' + Marker + LineEnding, True);
    WriteText('runpy', '#!/usr/bin/env python3' + LineEnding + 'print(1)' + LineEnding, True);
    WriteText('kept.py', 'print(1)' + LineEnding, False);
    WriteText('notes', 'plain text' + LineEnding, False);
    Blob := IncludeTrailingPathDelimiter(Dir) + 'blob';
    with TFileStream.Create(Blob, fmCreate) do
    try
      WriteByte(127);
      WriteBuffer('ELF', 3);
      WriteByte(0);
    finally
      Free;
    end;
    fpChmod(Blob, &755);
    CollectCodeReviewFiles(Dir, PythonFiles, ShellFiles, Unassigned);
    AssertFalse('shebang detection must not execute the file', FileExists(Marker));
    AssertTrue('bash shebang enters shellcheck', Listed(ShellFiles, 'runbash'));
    AssertTrue('python shebang enters python lint', Listed(PythonFiles, 'runpy'));
    AssertTrue('directory still scans .py', Listed(PythonFiles, 'kept.py'));
    AssertTrue('binary without shebang is named', Listed(Unassigned, 'blob'));
    AssertFalse(Listed(ShellFiles, 'blob'));
    AssertFalse(Listed(ShellFiles, 'runpy'));
    AssertFalse(Listed(PythonFiles, 'blob'));
    AssertFalse(Listed(PythonFiles, 'runbash'));
    AssertFalse(Listed(Unassigned, 'runbash'));
    AssertFalse(Listed(Unassigned, 'runpy'));
    AssertFalse(Listed(Unassigned, 'kept.py'));
    AssertFalse('non-executable text is not a silent extra', Listed(Unassigned, 'notes'));
    Ruff := CodeReviewRuffArgs(Dir, PythonFiles);
    AssertEquals('check', Ruff[0]);
    AssertEquals(Dir, Ruff[1]);
    AssertTrue(ArgvHasBase(Ruff, 'runpy'));
    AssertFalse(ArgvHasBase(Ruff, 'blob'));
    BanditExtra := CodeReviewBanditExtraArgs(PythonFiles);
    AssertTrue(ArgvHasBase(BanditExtra, 'runpy'));
    AssertFalse(ArgvHasBase(BanditExtra, 'kept.py'));
    AssertFalse(ArgvHasBase(BanditExtra, 'blob'));
    ShellArgv := CodeReviewShellShebangArgs(ShellFiles);
    AssertTrue(ArgvHasBase(ShellArgv, 'runbash'));
    AssertFalse(ArgvHasBase(ShellArgv, 'blob'));
    Report := FormatCodeReviewFileList(ShellFiles) + FormatCodeReviewFileList(PythonFiles) +
      FormatCodeReviewFileList(Unassigned);
    AssertTrue(Pos('runbash', Report) > 0);
    AssertTrue(Pos('runpy', Report) > 0);
    AssertTrue(Pos('kept.py', Report) > 0);
    AssertTrue(Pos('blob', Report) > 0);
  finally
    PythonFiles.Free;
    ShellFiles.Free;
    Unassigned.Free;
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'runbash');
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'runpy');
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'kept.py');
    DeleteFile(IncludeTrailingPathDelimiter(Dir) + 'notes');
    DeleteFile(Blob);
    DeleteFile(Marker);
    RemoveDir(Dir);
  end;
end;

procedure TTestCodeReview.TestReviewTrustFlags;
var
  Files, EmptyFiles: TStringList;
  Extra, FindArgs: TCodeReviewArgv;
  PrevST, PrevRC, PrevBT, PrevIni, Ini, Dir: string;
begin
  PrevST := KpGetenv('KP_CODE_REVIEW_SHELLCHECK_TRUST');
  PrevRC := KpGetenv('KP_CODE_REVIEW_SHELLCHECK_RC');
  PrevBT := KpGetenv('KP_CODE_REVIEW_BANDIT_TRUST');
  PrevIni := KpGetenv('KP_CODE_REVIEW_BANDIT_INI');
  try
    KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_TRUST', '');
    KpSetEnv('KP_CODE_REVIEW_BANDIT_TRUST', '');
    FindArgs := FindShellcheckArgv('/work');
    AssertEquals('/work', FindArgs[0]);
    AssertEquals('shellcheck', FindArgs[11]);
    AssertEquals('{}', FindArgs[12]);
    AssertEquals('+', FindArgs[13]);
    EmptyFiles := TStringList.Create;
    try
      Extra := CodeReviewBanditExtraArgs(EmptyFiles);
      AssertEquals(0, Length(Extra));
    finally
      EmptyFiles.Free;
    end;
    KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_TRUST', '1');
    KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_RC', '');
    FindArgs := FindShellcheckArgv('/work');
    AssertEquals('shellcheck', FindArgs[11]);
    AssertEquals('--norc', FindArgs[12]);
    AssertEquals('{}', FindArgs[13]);
    AssertEquals('+', FindArgs[14]);
    KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_RC', '/base/.shellcheckrc');
    FindArgs := FindShellcheckArgv('/work');
    AssertEquals('--rcfile=/base/.shellcheckrc', FindArgs[12]);
    KpSetEnv('KP_CODE_REVIEW_BANDIT_TRUST', '1');
    KpSetEnv('KP_CODE_REVIEW_BANDIT_INI', '/base/bandit.ini');
    Files := TStringList.Create;
    try
      Files.Add('/work/runpy');
      Extra := CodeReviewBanditExtraArgs(Files);
      AssertTrue(Length(Extra) > 0);
      { The text pass prepends only after this list is non-empty. }
      PrependArgv(Extra, BanditTrustFlags);
      AssertEquals('--ini', Extra[0]);
      AssertEquals('/base/bandit.ini', Extra[1]);
    finally
      Files.Free;
    end;
    KpSetEnv('KP_CODE_REVIEW_BANDIT_TRUST', '1');
    EmptyFiles := TStringList.Create;
    try
      Extra := CodeReviewBanditExtraArgs(EmptyFiles);
      AssertEquals('empty shebang list stays empty before any prepend', 0, Length(Extra));
    finally
      EmptyFiles.Free;
    end;
    AssertTrue(MaterializeEmptyReviewConfig(Ini, Dir));
    try
      AssertTrue(FileExists(Ini));
    finally
      RemovePrivateTempDir(Dir);
    end;
  finally
    KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_TRUST', PrevST);
    KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_RC', PrevRC);
    KpSetEnv('KP_CODE_REVIEW_BANDIT_TRUST', PrevBT);
    KpSetEnv('KP_CODE_REVIEW_BANDIT_INI', PrevIni);
  end;
end;

procedure TTestCodeReview.TestBanditSkipsWhenTrustHasNoIni;
var
  Dir, SgTmp, Py, Err, PrevBT, PrevIni, OutT, ErrT: string;
  Code: Integer;
  F: TextFile;
  PrevTmp: TTempEnv;
begin
  PrevBT := KpGetenv('KP_CODE_REVIEW_BANDIT_TRUST');
  PrevIni := KpGetenv('KP_CODE_REVIEW_BANDIT_INI');
  AssertTrue(MakePrivateTempDir('kp-bandit-noini-', Dir, Err));
  AssertTrue(MakePrivateTempDir('kp-bandit-noini-tmp-', SgTmp, Err));
  Py := IncludeTrailingPathDelimiter(Dir) + 'a.py';
  AssignFile(F, Py);
  Rewrite(F);
  try
    WriteLn(F, 'password = "placeholder-not-a-secret"');
  finally
    CloseFile(F);
  end;
  KpSetEnv('KP_CODE_REVIEW_BANDIT_TRUST', '1');
  KpSetEnv('KP_CODE_REVIEW_BANDIT_INI', '');
  PushTempEnv(SgTmp, PrevTmp);
  try
    AssertTrue(RunCodeReview([Dir], OutT, ErrT, Code));
    AssertEquals(ExitCRFail, Code);
    AssertTrue(Pos('[!] bandit: config da base indisponivel, pulando', OutT) > 0);
    AssertTrue('bandit must not run without the base ini', Pos('--- bandit ---', OutT) = 0);
  finally
    PopTempEnv(PrevTmp);
    KpSetEnv('KP_CODE_REVIEW_BANDIT_TRUST', PrevBT);
    KpSetEnv('KP_CODE_REVIEW_BANDIT_INI', PrevIni);
    RemovePrivateTempDir(Dir);
    RemovePrivateTempDir(SgTmp);
  end;
end;

procedure TTestCodeReview.TestBanditSkipsWhenArmFails;
var
  Dir, PrevBT, PrevIni, OutT, ErrT: string;
  Code: Integer;
  PrevGen: TKpSecureTempNameGen;
begin
  PrevBT := KpGetenv('KP_CODE_REVIEW_BANDIT_TRUST');
  PrevIni := KpGetenv('KP_CODE_REVIEW_BANDIT_INI');
  PrevGen := KpSecureTempNameGen;
  AssertTrue(MakePrivateTempDir('kp-bandit-arm-', Dir, ErrT));
  WriteTextFile(IncludeTrailingPathDelimiter(Dir) + 'a.py',
    'password = "placeholder-not-a-secret"' + LineEnding);
  WriteTextFile(IncludeTrailingPathDelimiter(Dir) + '.bandit',
    '[bandit]' + LineEnding + 'skips = B105' + LineEnding);
  try
    ArmTrustedReviewConfig(Dir, 'not-a-sha');
    AssertEquals('1', KpGetenv('KP_CODE_REVIEW_BANDIT_TRUST'));
    AssertEquals('', Trim(KpGetenv('KP_CODE_REVIEW_BANDIT_INI')));
    AssertEquals(0, Length(BanditTrustFlags));
    AssertTrue(RunCodeReview([Dir], OutT, ErrT, Code));
    AssertEquals(ExitCRFail, Code);
    AssertTrue(Pos('[!] bandit: config da base indisponivel, pulando', OutT) > 0);
    AssertTrue(Pos('--- bandit ---', OutT) = 0);

    DisarmTrustedReviewConfig;
    KpSecureTempNameGen := @BanditFailTempName;
    ArmTrustedReviewConfig(Dir, '');
    AssertEquals('1', KpGetenv('KP_CODE_REVIEW_BANDIT_TRUST'));
    AssertEquals('', Trim(KpGetenv('KP_CODE_REVIEW_BANDIT_INI')));
    AssertTrue(RunCodeReview([Dir], OutT, ErrT, Code));
    AssertEquals(ExitCRFail, Code);
    AssertTrue(Pos('[!] bandit: config da base indisponivel, pulando', OutT) > 0);
    AssertTrue(Pos('--- bandit ---', OutT) = 0);
  finally
    KpSecureTempNameGen := PrevGen;
    DisarmTrustedReviewConfig;
    KpSetEnv('KP_CODE_REVIEW_BANDIT_TRUST', PrevBT);
    KpSetEnv('KP_CODE_REVIEW_BANDIT_INI', PrevIni);
    RemovePrivateTempDir(Dir);
  end;
end;

function GitOk(const Repo: string; const Args: array of string): Boolean;
var
  Full: array of string;
  i, Code: Integer;
  OutT: string;
begin
  SetLength(Full, Length(Args) + 2);
  Full[0] := '-C';
  Full[1] := Repo;
  for i := 0 to High(Args) do
    Full[i + 2] := Args[i];
  Result := RunCapture('git', Full, 20000, OutT, Code) and (Code = 0);
end;

procedure TTestCodeReview.TestSecretSkipsWhenBaseCopyMissing;
var
  Dir, Bin, JsonPath, Marker, PrevPath, PrevTrust, PrevReady, PrevJson, OutT, ErrT: string;
  Code: Integer;
begin
  PrevTrust := KpGetenv('KP_CODE_REVIEW_SECRET_TRUST');
  PrevReady := KpGetenv('KP_CODE_REVIEW_SECRET_READY');
  PrevJson := KpGetenv('KP_CODE_REVIEW_GITLEAKS_JSON');
  PrevPath := KpGetenv('PATH');
  Dir := '';
  Bin := '';
  AssertTrue(MakePrivateTempDir('kp-secret-skip-', Dir, ErrT));
  AssertTrue(MakePrivateTempDir('kp-secret-skip-bin-', Bin, ErrT));
  JsonPath := IncludeTrailingPathDelimiter(Dir) + 'gitleaks.json';
  Marker := IncludeTrailingPathDelimiter(Bin) + 'ran';
  WriteTextFile(IncludeTrailingPathDelimiter(Dir) + 'a.py', 'print(1)' + LineEnding);
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'gitleaks',
    '#!/bin/sh' + LineEnding + 'touch "' + Marker + '"' + LineEnding + 'exit 0' + LineEnding);
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'semgrep',
    '#!/bin/sh' + LineEnding + 'touch "' + Marker + '"' + LineEnding + 'exit 0' + LineEnding);
  KpSetEnv('PATH', ExcludeTrailingPathDelimiter(Bin));
  KpSetEnv('KP_CODE_REVIEW_SECRET_TRUST', '1');
  KpSetEnv('KP_CODE_REVIEW_SECRET_READY', '');
  KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', JsonPath);
  try
    AssertTrue(RunCodeReview([Dir], OutT, ErrT, Code));
    AssertEquals(ExitCRFail, Code);
    AssertTrue(Pos('[!] gitleaks: config da base indisponivel, pulando', OutT) > 0);
    AssertTrue(Pos('[!] semgrep: config da base indisponivel, pulando', OutT) > 0);
    AssertEquals(0, Pos('--- semgrep', OutT));
    AssertFalse(FileExists(Marker));
  finally
    KpSetEnv('PATH', PrevPath);
    KpSetEnv('KP_CODE_REVIEW_SECRET_TRUST', PrevTrust);
    KpSetEnv('KP_CODE_REVIEW_SECRET_READY', PrevReady);
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', PrevJson);
    RemovePrivateTempDir(Bin);
    RemovePrivateTempDir(Dir);
  end;
end;

procedure TTestCodeReview.TestSemgrepNegationSkipsTheScan;
var
  Dir, Bin, Marker, PrevPath, PrevTrust, PrevReady, PrevNeg, OutT, ErrT: string;
  Code: Integer;
begin
  PrevTrust := KpGetenv('KP_CODE_REVIEW_SECRET_TRUST');
  PrevReady := KpGetenv('KP_CODE_REVIEW_SECRET_READY');
  PrevNeg := KpGetenv('KP_CODE_REVIEW_SEMGREP_NEGATION');
  PrevPath := KpGetenv('PATH');
  Dir := '';
  Bin := '';
  AssertTrue(MakePrivateTempDir('kp-sg-neg-', Dir, ErrT));
  AssertTrue(MakePrivateTempDir('kp-sg-neg-bin-', Bin, ErrT));
  Marker := IncludeTrailingPathDelimiter(Bin) + 'ran';
  WriteTextFile(IncludeTrailingPathDelimiter(Dir) + 'a.py', 'print(1)' + LineEnding);
  WriteExe(IncludeTrailingPathDelimiter(Bin) + 'semgrep',
    '#!/bin/sh' + LineEnding + 'touch "' + Marker + '"' + LineEnding + 'exit 0' + LineEnding);
  KpSetEnv('PATH', ExcludeTrailingPathDelimiter(Bin) + ':' + PrevPath);
  KpSetEnv('KP_CODE_REVIEW_SECRET_TRUST', '1');
  KpSetEnv('KP_CODE_REVIEW_SECRET_READY', '1');
  KpSetEnv('KP_CODE_REVIEW_SEMGREP_NEGATION', '1');
  try
    AssertTrue(RunCodeReview([Dir], OutT, ErrT, Code));
    AssertEquals(ExitCRFail, Code);
    AssertTrue(Pos('[!] semgrep: .semgrepignore da base tem negacao, pulando', OutT) > 0);
    AssertEquals(0, Pos('--- semgrep', OutT));
    AssertFalse(FileExists(Marker));
  finally
    KpSetEnv('PATH', PrevPath);
    KpSetEnv('KP_CODE_REVIEW_SECRET_TRUST', PrevTrust);
    KpSetEnv('KP_CODE_REVIEW_SECRET_READY', PrevReady);
    KpSetEnv('KP_CODE_REVIEW_SEMGREP_NEGATION', PrevNeg);
    RemovePrivateTempDir(Bin);
    RemovePrivateTempDir(Dir);
  end;
end;

procedure TTestCodeReview.TestSemgrepArgsCarryBaseExcludes;
var
  PrevTrust, PrevReady, PrevEx, Joined, Dir, SgTmp, Rule, Sg, OutT: string;
  Args: TCodeReviewArgv;
  i, Code: Integer;
  PrevTmp: TTempEnv;
  Pushed: Boolean;
begin
  PrevTrust := KpGetenv('KP_CODE_REVIEW_SECRET_TRUST');
  PrevReady := KpGetenv('KP_CODE_REVIEW_SECRET_READY');
  PrevEx := KpGetenv('KP_CODE_REVIEW_SEMGREP_EXCLUDES');
  Dir := '';
  SgTmp := '';
  Pushed := False;
  try
    KpSetEnv('KP_CODE_REVIEW_SECRET_TRUST', '');
    Args := SemgrepArgsWithTrust(['--metrics=off', '--quiet', 'target']);
    Joined := '';
    for i := 0 to High(Args) do
      Joined := Joined + Args[i] + LineEnding;
    AssertEquals(0, Pos('--x-ignore-semgrepignore-files', Joined));
    AssertEquals('target', Args[High(Args)]);

    KpSetEnv('KP_CODE_REVIEW_SECRET_TRUST', '1');
    KpSetEnv('KP_CODE_REVIEW_SECRET_READY', '1');
    KpSetEnv('KP_CODE_REVIEW_SEMGREP_EXCLUDES', 'other.txt');
    Args := SemgrepArgsWithTrust(['--metrics=off', '--quiet', 'target']);
    Joined := '';
    for i := 0 to High(Args) do
      Joined := Joined + Args[i] + LineEnding;
    AssertTrue(Pos('--x-ignore-semgrepignore-files', Joined) > 0);
    AssertTrue(Pos('--exclude=other.txt', Joined) > 0);
    AssertEquals('target', Args[High(Args)]);

    Sg := Which('semgrep');
    if Sg = '' then
    begin
      if KpGetenv('KP_REQUIRE_SEMGREP') = '1' then
        Fail('semgrep is required');
      Exit;
    end;
    AssertTrue(MakePrivateTempDir('kp-sg-live-', Dir, OutT));
    AssertTrue(MakePrivateTempDir('kp-sg-live-tmp-', SgTmp, OutT));
    PushTempEnv(SgTmp, PrevTmp);
    Pushed := True;
    Rule := IncludeTrailingPathDelimiter(Dir) + 'rule.yml';
    WriteTextFile(Rule,
      'rules:' + LineEnding +
      '- id: kp-fixture' + LineEnding +
      '  languages: [generic]' + LineEnding +
      '  severity: INFO' + LineEnding +
      '  message: fixture' + LineEnding +
      '  pattern: kp_fixture_marker' + LineEnding);
    WriteTextFile(IncludeTrailingPathDelimiter(Dir) + 'sample.txt',
      'line kp_fixture_marker' + LineEnding);
    WriteTextFile(IncludeTrailingPathDelimiter(Dir) + '.semgrepignore',
      'sample.txt' + LineEnding);
    KpSetEnv('KP_CODE_REVIEW_SECRET_TRUST', '');
    Args := SemgrepArgsWithTrust(['scan', '--metrics=off', '--disable-version-check',
      '--json', '--config', Rule, Dir]);
    RunCapture(Sg, Args, 60000, OutT, Code);
    AssertEquals('hostile .semgrepignore did not hide sample.txt', 0,
      Pos('sample.txt', OutT));
    KpSetEnv('KP_CODE_REVIEW_SECRET_TRUST', '1');
    KpSetEnv('KP_CODE_REVIEW_SEMGREP_EXCLUDES', 'other.txt');
    Args := SemgrepArgsWithTrust(['scan', '--metrics=off', '--disable-version-check',
      '--json', '--config', Rule, Dir]);
    RunCapture(Sg, Args, 60000, OutT, Code);
    AssertTrue('base excludes did not restore sample.txt: ' + OutT,
      Pos('sample.txt', OutT) > 0);
  finally
    if Pushed then
      PopTempEnv(PrevTmp);
    KpSetEnv('KP_CODE_REVIEW_SECRET_TRUST', PrevTrust);
    KpSetEnv('KP_CODE_REVIEW_SECRET_READY', PrevReady);
    KpSetEnv('KP_CODE_REVIEW_SEMGREP_EXCLUDES', PrevEx);
    RemovePrivateTempDir(Dir);
    RemovePrivateTempDir(SgTmp);
  end;
end;

procedure TTestCodeReview.TestSecretBaseSurvivesHostileTreeAndGitDir;
const
  Q3 = #39#39#39;
var
  Repo, Other, Bin, JsonPath, Sha, Gl, PrevPath, PrevGitDir, PrevJson, PrevBin: string;
  Rule, Allow, OutT, ErrT, Body: string;
  Code: Integer;
  SL: TStringList;
begin
  Gl := ExpandFileName(IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
    '../../scripts/.cache/gitleaks');
  if not FileExists(Gl) then
  begin
    if KpGetenv('KP_REQUIRE_GITLEAKS') = '1' then
      Fail('scripts/.cache/gitleaks is required');
    Exit;
  end;
  Repo := '';
  Other := '';
  Bin := '';
  PrevPath := KpGetenv('PATH');
  PrevGitDir := KpGetenv('GIT_DIR');
  PrevJson := KpGetenv('KP_CODE_REVIEW_GITLEAKS_JSON');
  PrevBin := KpGetenv('KP_CODE_REVIEW_GITLEAKS_BIN');
  Rule := 'title = "fixture"' + LineEnding + '[[rules]]' + LineEnding +
    'id = "kp-fixture"' + LineEnding + 'description = "fixture"' + LineEnding +
    'regex = ' + Q3 + 'kp-fixture-token-[a-z]{8}' + Q3 + LineEnding;
  Allow := Rule + '[allowlist]' + LineEnding +
    'regexes = [' + Q3 + 'kp-fixture-token-[a-z]{8}' + Q3 + ']' + LineEnding;
  try
    AssertTrue(MakePrivateTempDir('kp-secret-e2e-', Repo, ErrT));
    AssertTrue(MakePrivateTempDir('kp-secret-other-', Other, ErrT));
    AssertTrue(MakePrivateTempDir('kp-secret-e2e-bin-', Bin, ErrT));
    JsonPath := IncludeTrailingPathDelimiter(Repo) + 'gitleaks.json';
    AssertTrue(GitOk(Repo, ['init']));
    AssertTrue(GitOk(Repo, ['config', 'user.email', 'kp-test@example.com']));
    AssertTrue(GitOk(Repo, ['config', 'user.name', 'kp-test']));
    WriteTextFile(IncludeTrailingPathDelimiter(Repo) + 'note.txt',
      'note kp-fixture-token-abcdefgh' + LineEnding);
    WriteTextFile(IncludeTrailingPathDelimiter(Repo) + '.gitleaks.toml', Rule);
    WriteTextFile(IncludeTrailingPathDelimiter(Repo) + '.semgrepignore',
      'other.txt' + LineEnding);
    AssertTrue(GitOk(Repo, ['add', 'note.txt', '.gitleaks.toml', '.semgrepignore']));
    AssertTrue(GitOk(Repo, ['commit', '-m', 'base']));
    AssertTrue(RunCapture('git', ['-C', Repo, 'rev-parse', 'HEAD'], 10000, Sha, Code) and
      (Code = 0));
    Sha := Trim(Sha);
    WriteTextFile(IncludeTrailingPathDelimiter(Repo) + '.gitleaks.toml', Allow);
    WriteTextFile(IncludeTrailingPathDelimiter(Repo) + '.gitleaksignore',
      'note.txt:kp-fixture:1' + LineEnding);
    WriteTextFile(IncludeTrailingPathDelimiter(Repo) + '.semgrepignore',
      'sample.txt' + LineEnding);
    RunCaptureExDir(Gl, ['git', '.', '--no-banner', '--report-format', 'json',
      '--report-path', '-'], 30000, '', Repo, OutT, Code);
    AssertEquals('hostile tree config did not silence the control', 0,
      Pos('kp-fixture', OutT));

    ArmTrustedReviewConfig(Repo, Sha);
    AssertEquals('1', KpGetenv('KP_CODE_REVIEW_SECRET_READY'));
    AssertTrue(Pos('other.txt', KpGetenv('KP_CODE_REVIEW_SEMGREP_EXCLUDES')) > 0);
    AssertEquals(0, Pos('sample.txt', KpGetenv('KP_CODE_REVIEW_SEMGREP_EXCLUDES')));

    AssertTrue(GitOk(Other, ['init']));
    KpSetEnv('GIT_DIR', IncludeTrailingPathDelimiter(Other) + '.git');
    InstallClosedPath(Bin);
    KpSetEnv('PATH', ExcludeTrailingPathDelimiter(Bin) + ':' + PrevPath);
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', JsonPath);
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_BIN', Gl);
    AssertTrue(RunCodeReview([Repo], OutT, ErrT, Code));
    AssertEquals('trusted scan skipped: ' + OutT, 0, Pos('pulando', OutT));
    AssertTrue(FileExists(JsonPath));
    SL := TStringList.Create;
    try
      SL.LoadFromFile(JsonPath);
      Body := SL.Text;
    finally
      SL.Free;
    end;
    AssertTrue('base rule did not survive GIT_DIR and the hostile tree: ' + Body,
      Pos('kp-fixture', Body) > 0);
  finally
    DisarmTrustedReviewConfig;
    KpSetEnv('GIT_DIR', PrevGitDir);
    KpSetEnv('PATH', PrevPath);
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', PrevJson);
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_BIN', PrevBin);
    RemovePrivateTempDir(Bin);
    RemovePrivateTempDir(Other);
    RemovePrivateTempDir(Repo);
  end;
end;

procedure TTestCodeReview.TestRuffTrustedArgsIgnoreHostileTree;
var
  Dir, Hostile, Trusted, PrevTrust, PrevCfg, Joined: string;
  PythonFiles: TStringList;
  Ruff: TCodeReviewArgv;
  i: Integer;
  F: TextFile;
begin
  PrevTrust := KpGetenv('KP_CODE_REVIEW_RUFF_TRUST');
  PrevCfg := KpGetenv('KP_CODE_REVIEW_RUFF_CONFIG');
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-ruff-hostile-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  Hostile := IncludeTrailingPathDelimiter(Dir) + 'ruff.toml';
  Trusted := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-ruff-base-' + IntToStr(GetProcessID) + '.toml';
  AssignFile(F, Hostile);
  Rewrite(F);
  try
    WriteLn(F, '[lint]');
    WriteLn(F, 'select = []');
  finally
    CloseFile(F);
  end;
  AssignFile(F, Trusted);
  Rewrite(F);
  try
    WriteLn(F, '[lint]');
    WriteLn(F, 'select = ["F"]');
  finally
    CloseFile(F);
  end;
  PythonFiles := TStringList.Create;
  try
    KpSetEnv('KP_CODE_REVIEW_RUFF_TRUST', '');
    KpSetEnv('KP_CODE_REVIEW_RUFF_CONFIG', '');
    Ruff := CodeReviewRuffArgs(Dir, PythonFiles);
    Joined := '';
    for i := 0 to High(Ruff) do
      Joined := Joined + Ruff[i] + LineEnding;
    AssertEquals('local scan still starts with check', 'check', Ruff[0]);
    AssertTrue('local scan does not isolate', Pos('--isolated', Joined) = 0);
    AssertTrue('local scan does not pin a config', Pos('--config', Joined) = 0);

    KpSetEnv('KP_CODE_REVIEW_RUFF_TRUST', '1');
    KpSetEnv('KP_CODE_REVIEW_RUFF_CONFIG', Trusted);
    Ruff := CodeReviewRuffArgs(Dir, PythonFiles);
    Joined := '';
    for i := 0 to High(Ruff) do
      Joined := Joined + Ruff[i] + LineEnding;
    AssertTrue(Pos('--config', Joined) > 0);
    AssertTrue(Pos(Trusted, Joined) > 0);
    AssertTrue('config and isolated together make ruff exit 2', Pos('--isolated', Joined) = 0);
    AssertTrue(Pos(Hostile, Joined) = 0);

    KpSetEnv('KP_CODE_REVIEW_RUFF_CONFIG', '');
    Ruff := CodeReviewRuffArgs(Dir, PythonFiles);
    Joined := '';
    for i := 0 to High(Ruff) do
      Joined := Joined + Ruff[i] + LineEnding;
    AssertTrue(Pos('--isolated', Joined) > 0);
    AssertTrue(Pos('--config', Joined) = 0);
    AssertTrue(Pos(Hostile, Joined) = 0);
  finally
    KpSetEnv('KP_CODE_REVIEW_RUFF_TRUST', PrevTrust);
    KpSetEnv('KP_CODE_REVIEW_RUFF_CONFIG', PrevCfg);
    PythonFiles.Free;
    DeleteFile(Hostile);
    DeleteFile(Trusted);
    RemoveDir(Dir);
  end;
end;

procedure TTestCodeReview.TestPyprojectRuffTable;
begin
  AssertTrue(PyprojectHasRuffTable('[tool.ruff]' + LineEnding));
  AssertTrue(PyprojectHasRuffTable('  [tool.ruff.format]' + LineEnding));
  AssertTrue(PyprojectHasRuffTable('[tool.ruff.lint.per-file-ignores]' + LineEnding));
  AssertFalse(PyprojectHasRuffTable('[tool.black]' + LineEnding));
  AssertFalse(PyprojectHasRuffTable('[tool.ruffish]' + LineEnding));
end;

function CountBase(const Files: TStringList; const Name: string): Integer;
var
  i: Integer;
begin
  Result := 0;
  if Files = nil then
    Exit;
  for i := 0 to Files.Count - 1 do
    if ExtractFileName(Files[i]) = Name then
      Inc(Result);
end;

procedure TTestCodeReview.TestHiddenDirShebangScriptOnce;
var
  Dir, Script: string;
  PythonFiles, ShellFiles, Unassigned: TStringList;
  SL: TStringList;
begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-dotdir-' + IntToStr(GetProcessID);
  ForceDirectories(IncludeTrailingPathDelimiter(Dir) + '.hidden');
  Script := IncludeTrailingPathDelimiter(Dir) + '.hidden' + DirectorySeparator + 'sweep';
  SL := TStringList.Create;
  PythonFiles := TStringList.Create;
  ShellFiles := TStringList.Create;
  Unassigned := TStringList.Create;
  try
    SL.Text := '#!/usr/bin/env bash' + LineEnding + 'echo hi' + LineEnding;
    SL.SaveToFile(Script);
    fpChmod(Script, &755);
    CollectCodeReviewFiles(Dir, PythonFiles, ShellFiles, Unassigned);
    AssertEquals(1, CountBase(ShellFiles, 'sweep'));
    AssertEquals(0, CountBase(PythonFiles, 'sweep'));
    AssertEquals(0, CountBase(Unassigned, 'sweep'));
    AssertEquals(1, CountBase(ShellFiles, 'sweep') + CountBase(PythonFiles, 'sweep') +
      CountBase(Unassigned, 'sweep'));
  finally
    SL.Free;
    PythonFiles.Free;
    ShellFiles.Free;
    Unassigned.Free;
    DeleteFile(Script);
    RemoveDir(IncludeTrailingPathDelimiter(Dir) + '.hidden');
    RemoveDir(Dir);
  end;
end;

procedure TTestCodeReview.TestMalformedSkipDirsFallBack;
var
  Dirs: TStringList;
  Warning: string;
begin
  Dirs := TStringList.Create;
  try
    LoadReviewSkipDirNames('{', Dirs, Warning);
    AssertTrue('stderr line', Pos('ilegível', Warning) > 0);
    AssertTrue('.git', Dirs.IndexOf('.git') >= 0);
    AssertTrue('node_modules', Dirs.IndexOf('node_modules') >= 0);
  finally
    Dirs.Free;
  end;
end;

initialization
  RegisterTest(TTestCodeReview);
end.
