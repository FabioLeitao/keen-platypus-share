unit testkpphasedstage2coord;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpcunit, testregistry;

type
  TTestPhasedStage2Coord = class(TTestCase)
  published
    procedure TestPickApplyWaitsForEarlierIndex;
    procedure TestSimulateOrderedApplyOutOfOrderFinish;
    procedure TestSimulateOrderedApplySerialFinish;
    procedure TestSimulateSerialDispatchMatchesPlan;
    procedure TestStagesAllPerFileBatched;
    procedure TestCoordinatedPeakTwoLots;
    procedure TestD5421PoolShutdownOnRaise;
    procedure TestD5420ProbeAloneReturns;
    procedure TestFormatErrorsSameAtP1AndP2;
    procedure TestD5456NoClaimsOutsideLoteIsNoClaim;
  end;

implementation

uses
  BaseUnix, Classes, fpjson, jsonparser, kpcommon, kptesttmp, kpharnessacp, kpphasedargs, kpphaseddiff, kpphasedmatrix,
  kpphasedbatch, kpphasedclaims, kpphasedprofiles, kpphasedreport, kpphasedrunstate, kpphasedcall,
  kpphasedstage2coord;

const
  { the one local profile the zero-phased stub answers for }
  ProvShutdown = '{"providers":[{"name":"p1","baseUrl":"http://127.0.0.1:8091/v1","model":"llama3","active":true}]}';

var
  GShutdownStubLog: string = '';

type
  EPoolTurnTest = class(Exception);

function StubLogLines(const Path: string): TStringList;
begin
  Result := TStringList.Create;
  if FileExists(Path) then
    Result.LoadFromFile(Path);
end;

{ raises in the middle of the pool, once the stub logged two exec children (both still asleep) }
procedure RaiseWhenTwoRunning;
var
  SL: TStringList;
  k: Integer;
begin
  SL := StubLogLines(GShutdownStubLog);
  try
    k := SL.Count;
  finally
    SL.Free;
  end;
  if k >= 2 then
    raise EPoolTurnTest.Create('falha no meio do pool (D5.45-21)');
end;

{ kp-phased-prompt.* entries in the temp dir the harness children use }
function PromptTempCount: Integer;
var
  R: TSearchRec;
begin
  Result := 0;
  if FindFirst(IncludeTrailingPathDelimiter(GetTempDir) + 'kp-phased-prompt.*', faAnyFile or faDirectory, R) = 0 then
  try
    repeat
      Inc(Result);
    until FindNext(R) <> 0;
  finally
    FindClose(R);
  end;
end;

{ alive = /proc/<pid>/stat exists and the state is not Z (zombie) nor X (dead) }
function PidAlive(Pid: Integer): Boolean;
var
  SL: TStringList;
  Line: string;
  p: Integer;
begin
  Result := False;
  if not FileExists('/proc/' + IntToStr(Pid) + '/stat') then
    Exit;
  SL := TStringList.Create;
  try
    try
      SL.LoadFromFile('/proc/' + IntToStr(Pid) + '/stat');
    except
      Exit;
    end;
    if SL.Count = 0 then
      Exit;
    Line := SL[0];
    p := LastDelimiter(')', Line);
    Result := (p > 0) and (p + 2 <= Length(Line)) and not (Line[p + 2] in ['Z', 'X', 'x']);
  finally
    SL.Free;
  end;
end;

procedure TTestPhasedStage2Coord.TestPickApplyWaitsForEarlierIndex;
var
  LadderDone, Applied: array of Boolean;
begin
  SetLength(LadderDone, 3);
  SetLength(Applied, 3);
  LadderDone[0] := False;
  LadderDone[1] := True;
  LadderDone[2] := False;
  AssertEquals(-1, Stage2PickApplyJob(LadderDone, Applied));
  LadderDone[0] := True;
  AssertEquals(0, Stage2PickApplyJob(LadderDone, Applied));
  Applied[0] := True;
  AssertEquals(1, Stage2PickApplyJob(LadderDone, Applied));
  Applied[1] := True;
  AssertEquals(-1, Stage2PickApplyJob(LadderDone, Applied));
  LadderDone[2] := True;
  AssertEquals(2, Stage2PickApplyJob(LadderDone, Applied));
end;

procedure TTestPhasedStage2Coord.TestSimulateOrderedApplyOutOfOrderFinish;
var
  Finish: array of Integer;
  Order: TStage2ApplyOrder;
begin
  SetLength(Finish, 3);
  Finish[0] := 2;
  Finish[1] := 0;
  Finish[2] := 1;
  AssertTrue(Stage2SimulateOrderedApply(3, Finish, Order));
  AssertEquals(3, Length(Order));
  AssertEquals(0, Order[0]);
  AssertEquals(1, Order[1]);
  AssertEquals(2, Order[2]);
end;

procedure TTestPhasedStage2Coord.TestSimulateOrderedApplySerialFinish;
var
  Finish: array of Integer;
  Order: TStage2ApplyOrder;
  i: Integer;
begin
  SetLength(Finish, 4);
  for i := 0 to 3 do
    Finish[i] := i;
  AssertTrue(Stage2SimulateOrderedApply(4, Finish, Order));
  AssertEquals(4, Length(Order));
  for i := 0 to 3 do
    AssertEquals(i, Order[i]);
end;

procedure TTestPhasedStage2Coord.TestSimulateSerialDispatchMatchesPlan;
var
  Jobs: TStage2LlmJobs;
  Order: TStage2ApplyOrder;
  i: Integer;
begin
  SetLength(Jobs, 4);
  Jobs[0].BatchIx := 0;
  Jobs[0].BatchCount := 2;
  Jobs[1].BatchIx := 0;
  Jobs[1].BatchCount := 2;
  Jobs[2].BatchIx := 1;
  Jobs[2].BatchCount := 2;
  Jobs[3].BatchIx := 1;
  Jobs[3].BatchCount := 2;
  AssertTrue(Stage2SimulateSerialDispatchOrder(Jobs, Order));
  AssertEquals(4, Length(Order));
  for i := 0 to 3 do
    AssertEquals(i, Order[i]);
end;

procedure TTestPhasedStage2Coord.TestCoordinatedPeakTwoLots;
var
  Jobs: TStage2LlmJobs;
  Peak: Integer;
begin
  SetLength(Jobs, 4);
  Jobs[0].BatchIx := 0;
  Jobs[0].StageIx := 0;
  Jobs[0].BatchCount := 2;
  Jobs[1].BatchIx := 0;
  Jobs[1].StageIx := 1;
  Jobs[1].BatchCount := 2;
  Jobs[2].BatchIx := 1;
  Jobs[2].StageIx := 0;
  Jobs[2].BatchCount := 2;
  Jobs[3].BatchIx := 1;
  Jobs[3].StageIx := 1;
  Jobs[3].BatchCount := 2;
  Peak := Stage2SimulateCoordinatedPeak(Jobs, 2);
  AssertEquals(2, Peak);
  Peak := Stage2SimulateCoordinatedPeak(Jobs, 1);
  AssertEquals(1, Peak);
end;

procedure TTestPhasedStage2Coord.TestStagesAllPerFileBatched;
var
  Stages: TStageList;
begin
  SetLength(Stages, 2);
  Stages[0].Scope := 'per_file';
  Stages[0].BatchMaxFiles := 2;
  Stages[1].Scope := 'per_file';
  Stages[1].BatchMaxFiles := 2;
  AssertTrue(StagesAllPerFileBatched(Stages));
  Stages[1].BatchMaxFiles := 0;
  AssertFalse(StagesAllPerFileBatched(Stages));
end;

{ three one-file candidates batches over the zero-phased stub answering Answer, no latency; returns the run's
  FormatErrors counter and, in ClaimCount, how many claims the run kept }
function CoordFormatErrors(Parallel: Integer; const Answer: string; out ClaimCount: Integer): Integer;
const
  Names_: array[0..5] of string = ('KP_HARNESS_CMD', 'KP_HARNESS_TRANSPORT', 'KP_ZERO_STUB_LOG',
    'KP_ZERO_STUB_PROVIDERS', 'KP_ZERO_STUB_CLAIMS', 'KP_ZERO_STUB_SLEEP_PROVIDER');
var
  Saved: array[0..5] of string;
  Dir, Redact, Err, TextErr, Status: string;
  Stages: TStageList;
  Diffs: TFileDiffs;
  Skipped: TSkippedFiles;
  Jobs: TStage2LlmJobs;
  Mx: TPhasedMatrixRun;
  Opt: TPhasedOptions;
  Profiles: TProfileList;
  Names, ScanNames, ScanTexts, FileSess: TStrArr;
  Acp: TAcpHelper;
  Log, Denied: TStringList;
  All: TClaims;
  Extras: TPhasedReportExtras;
  Unanswered: TUnansweredList;
  RunFailed, PromptFailed: Boolean;
  OkC, FailC, Consent, Fmt, Seq, Shown, Flushed, Usage, SP, SC, SCo, i: Integer;
begin
  for i := 0 to High(Names_) do
    Saved[i] := KpGetenv(Names_[i]);
  Redact := GRedactBin;
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-fmt-' + IntToStr(GetProcessID) + '-' +
    IntToStr(Random(999999));
  ForceDirectories(Dir);
  Log := TStringList.Create;
  Denied := TStringList.Create;
  try
    KpSetEnv('KP_HARNESS_CMD', ExpandFileName('../../tests/fixtures/bin-stubs/zero-phased'));
    KpSetEnv('KP_HARNESS_TRANSPORT', 'exec');
    KpSetEnv('KP_ZERO_STUB_LOG', Dir + '/zero.jsonl');
    KpSetEnv('KP_ZERO_STUB_PROVIDERS', ProvShutdown);
    KpSetEnv('KP_ZERO_STUB_CLAIMS', Answer);
    KpSetEnv('KP_ZERO_STUB_SLEEP_PROVIDER', '');
    GRedactBin := '/bin/cat';
    ResetPhasedRunState;
    Err := '';
    if not ParseStageMatrix('{"stages":[{"id":"candidates","scope":"per_file","answer":"claims",' +
      '"skill":"review-candidates","prompt":"Stage CANDIDATES: review {{files}}","batch":{"max_files":1,"max_bytes":20000}}]}',
      Stages, Err) then
      raise Exception.Create('matrix: ' + Err);
    Diffs := SplitDiffByFile(
      'diff --git a/a.sh b/a.sh' + LineEnding + '--- a/a.sh' + LineEnding + '+++ b/a.sh' + LineEnding +
      '@@ -0,0 +1 @@' + LineEnding + '+echo a' + LineEnding +
      'diff --git a/b.sh b/b.sh' + LineEnding + '--- a/b.sh' + LineEnding + '+++ b/b.sh' + LineEnding +
      '@@ -0,0 +1 @@' + LineEnding + '+echo b' + LineEnding +
      'diff --git a/c.sh b/c.sh' + LineEnding + '--- a/c.sh' + LineEnding + '+++ b/c.sh' + LineEnding +
      '@@ -0,0 +1 @@' + LineEnding + '+echo c' + LineEnding);
    Skipped := nil;
    ScanNames := nil;
    ScanTexts := nil;
    All := nil;
    Jobs := PlanStage2LlmJobs(Stages, Diffs, All, PlanBatchesWithScanner(Diffs, Skipped, ScanNames, ScanTexts, 0, 1));
    FillChar(Mx, SizeOf(Mx), 0);
    Mx.Mode := pmmPr;
    Opt := ParsePhasedArgs(['--pr', '1', '--repo', 'o/r']);
    Profiles := ParseProviderProfiles(ProvShutdown);
    SetLength(Names, 1);
    Names[0] := 'p1';
    SetLength(FileSess, Length(Diffs));
    FillChar(Extras, SizeOf(Extras), 0);
    Unanswered := nil;
    Acp := nil;
    TextErr := '';
    Status := '';
    RunFailed := False;
    OkC := 0; FailC := 0; Consent := 0; Fmt := 0; Seq := 0; Shown := 0; Flushed := 0; Usage := 0;
    SP := 0; SC := 0; SCo := 0;
    GParallelProbeDeferred := False;
    GPhasedParallel := Parallel;
    RunStage2CoordinatedJobs(Parallel, Jobs, Mx, Opt, ExpandFileName('../..'), 'kp-fmt', Profiles, Names, Stages,
      Diffs, ScanNames, ScanTexts, 10, 120, 4, Acp, Log, TextErr, Status, RunFailed, FileSess, All, Extras,
      Unanswered, OkC, FailC, Consent, Fmt, Seq, Shown, Flushed, Usage, SP, SC, SCo, Denied, PromptFailed);
    Result := Fmt;
    ClaimCount := Length(All);
  finally
    Log.Free;
    Denied.Free;
    for i := 0 to High(Names_) do
      KpSetEnv(Names_[i], Saved[i]);
    GRedactBin := Redact;
    ResetPhasedRunState;
    RemoveTestTree(Dir);
  end;
end;

{ the format_errors counter does not depend on the transport: three batches answered off-contract count 3 format
  errors serially (P = 1) and through the exec pool (P = 2) }
procedure TTestPhasedStage2Coord.TestFormatErrorsSameAtP1AndP2;
var
  Serial, Pool, N: Integer;
begin
  Serial := CoordFormatErrors(1, 'THOUGHT: looks fine to me', N);
  Pool := CoordFormatErrors(2, 'THOUGHT: looks fine to me', N);
  AssertEquals('format errors at P = 1', 3, Serial);
  AssertEquals('format errors at P = 2 (exec pool)', Serial, Pool);
end;

{ D5.45-6: a NO_CLAIMS|<file of another batch> line answers no file and is never a claim. Each one-file batch is
  answered with the NO_CLAIMS line of all three files: no claim reaches the report, serially or in the pool. }
procedure TTestPhasedStage2Coord.TestD5456NoClaimsOutsideLoteIsNoClaim;
const
  AllClean = 'NO_CLAIMS|a.sh' + #10 + 'NO_CLAIMS|b.sh' + #10 + 'NO_CLAIMS|c.sh';
var
  N: Integer;
begin
  CoordFormatErrors(1, AllClean, N);
  AssertEquals('claims at P = 1', 0, N);
  CoordFormatErrors(2, AllClean, N);
  AssertEquals('claims at P = 2 (exec pool)', 0, N);
end;

{ D5.45-21: an exception in the middle of the pool (two exec children asleep) still reaches PoolShutdown in the
  finally, so no harness child outlives the coordinator. Probe off, P = 2, three one-file batches. }
procedure TTestPhasedStage2Coord.TestD5421PoolShutdownOnRaise;
const
  Names_: array[0..6] of string = ('KP_HARNESS_CMD', 'KP_HARNESS_TRANSPORT', 'KP_ZERO_STUB_LOG',
    'KP_ZERO_STUB_PROVIDERS', 'KP_ZERO_STUB_CLAIMS', 'KP_ZERO_STUB_SLEEP_PROVIDER', 'KP_ZERO_STUB_SLEEP_S');
var
  Saved: array[0..6] of string;
  Dir, Redact, Err, TextErr, Status: string;
  Stages: TStageList;
  Diffs: TFileDiffs;
  Skipped: TSkippedFiles;
  Batches: TBatches;
  Jobs: TStage2LlmJobs;
  Mx: TPhasedMatrixRun;
  Opt: TPhasedOptions;
  Profiles: TProfileList;
  Names, ScanNames, ScanTexts, FileSess: TStrArr;
  Acp: TAcpHelper;
  Log, Denied, SL: TStringList;
  All: TClaims;
  Extras: TPhasedReportExtras;
  Unanswered: TUnansweredList;
  RunFailed, PromptFailed, Raised: Boolean;
  OkC, FailC, Consent, Fmt, Seq, Shown, Flushed, Usage, SP, SC, SCo, i, Pid: Integer;
  D: TJSONData;
  Pids: array of Integer;
  Alive: string;
  TempBefore: Integer;
begin
  for i := 0 to High(Names_) do
    Saved[i] := KpGetenv(Names_[i]);
  Redact := GRedactBin;
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-5421-' + IntToStr(GetProcessID) + '-' +
    IntToStr(Random(999999));
  ForceDirectories(Dir);
  GShutdownStubLog := Dir + '/zero.jsonl';
  Log := TStringList.Create;
  Denied := TStringList.Create;
  Pids := nil;
  try
    KpSetEnv('KP_HARNESS_CMD', ExpandFileName('../../tests/fixtures/bin-stubs/zero-phased'));
    KpSetEnv('KP_HARNESS_TRANSPORT', 'exec');
    KpSetEnv('KP_ZERO_STUB_LOG', GShutdownStubLog);
    KpSetEnv('KP_ZERO_STUB_PROVIDERS', ProvShutdown);
    KpSetEnv('KP_ZERO_STUB_CLAIMS', 'NO_CLAIMS');
    KpSetEnv('KP_ZERO_STUB_SLEEP_PROVIDER', 'p1');
    KpSetEnv('KP_ZERO_STUB_SLEEP_S', '30');
    GRedactBin := '/bin/cat';
    ResetPhasedRunState;
    Err := '';
    AssertTrue('matrix: ' + Err, ParseStageMatrix('{"stages":[{"id":"candidates","scope":"per_file","answer":"claims","skill":"review-candidates",' +
      '"prompt":"Stage CANDIDATES: review {{files}}","batch":{"max_files":1,"max_bytes":20000}}]}', Stages, Err));
    Diffs := SplitDiffByFile(
      'diff --git a/a.sh b/a.sh' + LineEnding + '--- a/a.sh' + LineEnding + '+++ b/a.sh' + LineEnding +
      '@@ -0,0 +1 @@' + LineEnding + '+echo a' + LineEnding +
      'diff --git a/b.sh b/b.sh' + LineEnding + '--- a/b.sh' + LineEnding + '+++ b/b.sh' + LineEnding +
      '@@ -0,0 +1 @@' + LineEnding + '+echo b' + LineEnding +
      'diff --git a/c.sh b/c.sh' + LineEnding + '--- a/c.sh' + LineEnding + '+++ b/c.sh' + LineEnding +
      '@@ -0,0 +1 @@' + LineEnding + '+echo c' + LineEnding);
    AssertEquals('diffs', 3, Length(Diffs));
    Skipped := nil;
    ScanNames := nil;
    ScanTexts := nil;
    All := nil;
    Batches := PlanBatchesWithScanner(Diffs, Skipped, ScanNames, ScanTexts, 0, 1);
    Jobs := PlanStage2LlmJobs(Stages, Diffs, All, Batches);
    AssertEquals('jobs', 3, Length(Jobs));
    FillChar(Mx, SizeOf(Mx), 0);
    Mx.Mode := pmmPr;
    Opt := ParsePhasedArgs(['--pr', '1', '--repo', 'o/r']);
    Profiles := ParseProviderProfiles(ProvShutdown);
    SetLength(Names, 1);
    Names[0] := 'p1';
    SetLength(FileSess, Length(Diffs));
    FillChar(Extras, SizeOf(Extras), 0);
    Unanswered := nil;
    Acp := nil;
    TextErr := '';
    Status := '';
    RunFailed := False;
    OkC := 0; FailC := 0; Consent := 0; Fmt := 0; Seq := 0; Shown := 0; Flushed := 0; Usage := 0;
    SP := 0; SC := 0; SCo := 0;
    GParallelProbeDeferred := False;
    { the pool exec path (async children) is on only when the run's P > 1 }
    GPhasedParallel := 2;
    Stage2PoolTurnHook := @RaiseWhenTwoRunning;
    TempBefore := PromptTempCount;
    Raised := False;
    try
      RunStage2CoordinatedJobs(2, Jobs, Mx, Opt, ExpandFileName('../..'), 'kp-5421', Profiles, Names, Stages,
        Diffs, ScanNames, ScanTexts, 10, 120, 4, Acp, Log, TextErr, Status, RunFailed, FileSess, All, Extras,
        Unanswered, OkC, FailC, Consent, Fmt, Seq, Shown, Flushed, Usage, SP, SC, SCo, Denied, PromptFailed);
    except
      on E: EPoolTurnTest do
        Raised := True;
    end;
    Stage2PoolTurnHook := nil;
    AssertTrue('the hook raised in the middle of the pool', Raised);
    SL := StubLogLines(GShutdownStubLog);
    try
      for i := 0 to SL.Count - 1 do
      begin
        if Trim(SL[i]) = '' then
          Continue;
        D := GetJSON(SL[i]);
        try
          SetLength(Pids, Length(Pids) + 1);
          Pids[High(Pids)] := TJSONObject(D).Get('pid', 0);
        finally
          D.Free;
        end;
      end;
    finally
      SL.Free;
    end;
    AssertEquals('two exec children were in flight', 2, Length(Pids));
    Sleep(300);
    Alive := '';
    for Pid in Pids do
      if (Pid > 0) and PidAlive(Pid) then
        Alive := Alive + ' ' + IntToStr(Pid);
    AssertEquals('harness children alive after the pool raised:' + Alive, '', Alive);
    { the cancelled children leave no prompt dir behind either }
    AssertEquals('kp-phased-prompt dirs left by the cancelled children', TempBefore, PromptTempCount);
  finally
    Stage2PoolTurnHook := nil;
    { never leave a sleeping stub behind, even when the assertion above failed: only the pids this test logged }
    for Pid in Pids do
      if (Pid > 0) and PidAlive(Pid) then
        fpKill(Pid, SIGKILL);
    Log.Free;
    Denied.Free;
    for i := 0 to High(Names_) do
      KpSetEnv(Names_[i], Saved[i]);
    GRedactBin := Redact;
    ResetPhasedRunState;
    RemoveTestTree(Dir);
  end;
end;

{ D5.45-20 with no stage-2 job: the deferred probe runs alone in the coordinator and the call returns once the
  probe ladder finished (a finished ladder kept LadderAsyncTick answering True and ParallelProbeTick spun) }
procedure TTestPhasedStage2Coord.TestD5420ProbeAloneReturns;
const
  Names_: array[0..5] of string = ('KP_HARNESS_CMD', 'KP_HARNESS_TRANSPORT', 'KP_ZERO_STUB_LOG',
    'KP_ZERO_STUB_PROVIDERS', 'KP_ZERO_STUB_CLAIMS', 'KP_ZERO_STUB_SLEEP_PROVIDER');
var
  Saved: array[0..5] of string;
  Dir, Redact, TextErr, Status: string;
  Stages: TStageList;
  Diffs: TFileDiffs;
  Jobs: TStage2LlmJobs;
  Mx: TPhasedMatrixRun;
  Opt: TPhasedOptions;
  Profiles: TProfileList;
  Names, ScanNames, ScanTexts, FileSess: TStrArr;
  Acp: TAcpHelper;
  Log, Denied, SL: TStringList;
  All: TClaims;
  Extras: TPhasedReportExtras;
  Unanswered: TUnansweredList;
  RunFailed, PromptFailed, Ok: Boolean;
  OkC, FailC, Consent, Fmt, Seq, Shown, Flushed, Usage, SP, SC, SCo, i: Integer;
begin
  for i := 0 to High(Names_) do
    Saved[i] := KpGetenv(Names_[i]);
  Redact := GRedactBin;
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-5420-' + IntToStr(GetProcessID) + '-' +
    IntToStr(Random(999999));
  ForceDirectories(Dir);
  Log := TStringList.Create;
  Denied := TStringList.Create;
  try
    KpSetEnv('KP_HARNESS_CMD', ExpandFileName('../../tests/fixtures/bin-stubs/zero-phased'));
    KpSetEnv('KP_HARNESS_TRANSPORT', 'exec');
    KpSetEnv('KP_ZERO_STUB_LOG', Dir + '/zero.jsonl');
    KpSetEnv('KP_ZERO_STUB_PROVIDERS', ProvShutdown);
    KpSetEnv('KP_ZERO_STUB_CLAIMS', 'NO_CLAIMS');
    KpSetEnv('KP_ZERO_STUB_SLEEP_PROVIDER', '');
    GRedactBin := '/bin/cat';
    ResetPhasedRunState;
    Stages := nil;
    Diffs := nil;
    Jobs := nil;
    FillChar(Mx, SizeOf(Mx), 0);
    Mx.Mode := pmmPr;
    Opt := ParsePhasedArgs(['--pr', '1', '--repo', 'o/r']);
    Profiles := ParseProviderProfiles(ProvShutdown);
    SetLength(Names, 1);
    Names[0] := 'p1';
    ScanNames := nil;
    ScanTexts := nil;
    FileSess := nil;
    All := nil;
    FillChar(Extras, SizeOf(Extras), 0);
    Unanswered := nil;
    Acp := nil;
    TextErr := '';
    Status := '';
    RunFailed := False;
    OkC := 0; FailC := 0; Consent := 0; Fmt := 0; Seq := 0; Shown := 0; Flushed := 0; Usage := 0;
    SP := 0; SC := 0; SCo := 0;
    GPhasedParallel := 2;
    GParallelProbeDeferred := True;
    Ok := RunStage2CoordinatedJobs(2, Jobs, Mx, Opt, ExpandFileName('../..'), 'kp-5420', Profiles, Names, Stages,
      Diffs, ScanNames, ScanTexts, 10, 120, 4, Acp, Log, TextErr, Status, RunFailed, FileSess, All, Extras,
      Unanswered, OkC, FailC, Consent, Fmt, Seq, Shown, Flushed, Usage, SP, SC, SCo, Denied, PromptFailed);
    AssertTrue('coordinator returned True', Ok);
    AssertEquals('probe result', 'ok', GProbe.Result);
    AssertFalse('probe no longer deferred', GParallelProbeDeferred);
    SL := StubLogLines(Dir + '/zero.jsonl');
    try
      AssertEquals('one probe call', 1, SL.Count);
    finally
      SL.Free;
    end;
  finally
    Log.Free;
    Denied.Free;
    for i := 0 to High(Names_) do
      KpSetEnv(Names_[i], Saved[i]);
    GRedactBin := Redact;
    ResetPhasedRunState;
    RemoveTestTree(Dir);
  end;
end;

initialization
  RegisterTest(TTestPhasedStage2Coord);

end.