unit testkpphasedllmpool;

{$mode objfpc}{$H+}

{ 5.45 D5.45-10 (peak concurrency) and D5.45-19 (KP_REVIEW_PHASED_PARALLEL parsing). }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedLlmPool = class(TTestCase)
  published
    procedure TestD54519PrEmptyDefault;
    procedure TestD54519BaseModesDefault;
    procedure TestD54519ExplicitOne;
    procedure TestD54519InvalidUsesDefault;
    procedure TestD54510PeakFourNeverFive;
    procedure TestD54510PeakThreeJobs;
    procedure TestD54519AcpParallelForcesExec;
    procedure TestD54516ChildProviderEnv;
    procedure TestD54510HarnessPoolPeakFour;
    procedure TestD54510HarnessPoolPeakThree;
    procedure TestRunHarnessCallSlot;
    procedure TestHarnessExecOverlapPeakTwo;
    procedure TestHarnessExecFinishPreservesJobIxText;
    procedure TestHarnessExecFinishJobIxMinusOne;
    procedure TestHarnessExecFinishTimeoutNotEmptyAnswer;
  end;

implementation

uses
  fpjson, jsonparser, kpcommon, kptesttmp, kpphasedrunstate, kpphasedllmpool, kpphasedcall, kpphasedmatrix;

procedure TTestPhasedLlmPool.TestD54519PrEmptyDefault;
begin
  AssertEquals(PhasedParallelDefaultPr, PhasedParallelOf('', True));
  AssertEquals(PhasedParallelDefaultPr, PhasedParallelOf('abc', True));
  AssertEquals(PhasedParallelDefaultPr, PhasedParallelOf('0', True));
  AssertEquals(PhasedParallelDefaultPr, PhasedParallelOf('17', True));
end;

procedure TTestPhasedLlmPool.TestD54519BaseModesDefault;
begin
  AssertEquals(1, PhasedParallelOf('', False));
  AssertEquals(1, PhasedParallelOf('oops', False));
end;

procedure TTestPhasedLlmPool.TestD54519ExplicitOne;
begin
  AssertEquals(1, PhasedParallelOf('1', True));
  AssertEquals(16, PhasedParallelOf('16', True));
end;

procedure TTestPhasedLlmPool.TestD54519InvalidUsesDefault;
begin
  AssertEquals(PhasedParallelDefaultPr, PhasedParallelOf('-1', True));
end;

procedure TTestPhasedLlmPool.TestD54510PeakFourNeverFive;
var
  G: TLlmPoolGate;
begin
  LlmPoolGateInit(G, 4);
  LlmPoolSimulateJobs(G, 20);
  AssertEquals(4, G.Peak);
  AssertTrue(G.Peak < 5);
end;

procedure TTestPhasedLlmPool.TestD54510PeakThreeJobs;
var
  G: TLlmPoolGate;
begin
  LlmPoolGateInit(G, 4);
  LlmPoolSimulateJobs(G, 3);
  AssertEquals(3, G.Peak);
end;

function KpRepoRoot: string;
begin
  Result := ExpandFileName('..' + DirectorySeparator + '..');
end;

function StubLogProvider(const Line: string): string;
var
  D: TJSONData;
begin
  Result := '';
  D := GetJSON(Line);
  if D = nil then
    Exit;
  try
    if D is TJSONObject then
      Result := TJSONObject(D).Get('provider', '');
  finally
    D.Free;
  end;
end;

{ D5.45-16: ZERO_PROVIDER on the child Environment; the KP process env stays unchanged. }
procedure TTestPhasedLlmPool.TestD54516ChildProviderEnv;
var
  Dir, Log, Master, SaveMaster, SaveHarness, SaveStubLog: string;
  R: TCallResult;
  Sess: TSessionPlan;
  SL: TStringList;
begin
  Master := 'master-keep';
  SaveMaster := KpGetenv('ZERO_PROVIDER');
  SaveHarness := KpGetenv('KP_HARNESS_CMD');
  SaveStubLog := KpGetenv('KP_ZERO_STUB_LOG');
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-54516-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  Log := IncludeTrailingPathDelimiter(Dir) + 'zero.jsonl';
  KpSetEnv('ZERO_PROVIDER', Master);
  KpSetEnv('KP_HARNESS_CMD', ExpandFileName(KpRepoRoot + '/tests/fixtures/bin-stubs/zero-phased'));
  KpSetEnv('KP_ZERO_STUB_LOG', Log);
  KpSetEnv('KP_ZERO_STUB_CLAIMS', 'NO_CLAIMS');
  KpSetEnv('KP_HARNESS_TRANSPORT', 'exec');
  try
    Sess := PlanSession('', '', '', '');
    R := CallHarness('tier-a', Dir, 'Stage CANDIDATES file-a', '', '', Sess, 30, 1);
    AssertTrue(R.Ok or (R.Text <> ''));
    AssertEquals(Master, KpGetenv('ZERO_PROVIDER'));
    R := CallHarness('tier-b', Dir, 'Stage CANDIDATES file-b', '', '', Sess, 30, 1);
    AssertEquals(Master, KpGetenv('ZERO_PROVIDER'));
    SL := TStringList.Create;
    try
      AssertTrue(FileExists(Log));
      SL.LoadFromFile(Log);
      AssertEquals(2, SL.Count);
      AssertEquals('tier-a', StubLogProvider(SL[0]));
      AssertEquals('tier-b', StubLogProvider(SL[1]));
    finally
      SL.Free;
    end;
  finally
    KpSetEnv('ZERO_PROVIDER', SaveMaster);
    KpSetEnv('KP_HARNESS_CMD', SaveHarness);
    KpSetEnv('KP_ZERO_STUB_LOG', SaveStubLog);
    RemoveTestTree(Dir);
  end;
end;

procedure TTestPhasedLlmPool.TestD54510HarnessPoolPeakFour;
var
  Jobs: array of TLlmHarnessJob;
  Results: array of TLlmHarnessJobResult;
  i, Peak: Integer;
  Dir, SaveHarness, SaveSleepP, SaveSleepS, SaveClaims, SaveLog: string;
begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-54510-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  SaveHarness := KpGetenv('KP_HARNESS_CMD');
  SaveSleepP := KpGetenv('KP_ZERO_STUB_SLEEP_PROVIDER');
  SaveSleepS := KpGetenv('KP_ZERO_STUB_SLEEP_S');
  SaveClaims := KpGetenv('KP_ZERO_STUB_CLAIMS');
  SaveLog := KpGetenv('KP_ZERO_STUB_LOG');
  KpSetEnv('KP_HARNESS_CMD', ExpandFileName(KpRepoRoot + '/tests/fixtures/bin-stubs/zero-phased'));
  KpSetEnv('KP_ZERO_STUB_SLEEP_PROVIDER', 'p-sleep');
  KpSetEnv('KP_ZERO_STUB_SLEEP_S', '0.15');
  KpSetEnv('KP_ZERO_STUB_CLAIMS', 'NO_CLAIMS');
  KpSetEnv('KP_ZERO_STUB_LOG', '');
  SetLength(Jobs, 20);
  for i := 0 to High(Jobs) do
  begin
    Jobs[i].Profile := 'p-sleep';
    Jobs[i].Prompt := 'Stage CANDIDATES file-' + IntToStr(i);
    Jobs[i].Cwd := Dir;
    Jobs[i].TimeoutMs := 60000;
    Jobs[i].MaxTurns := 1;
  end;
  try
    AssertTrue(RunLlmHarnessPool(Jobs, 4, Results, Peak));
    AssertEquals(20, Length(Results));
    AssertEquals(4, Peak);
    AssertTrue(Peak < 5);
    for i := 0 to High(Results) do
      AssertTrue(Results[i].Ok);
  finally
    KpSetEnv('KP_HARNESS_CMD', SaveHarness);
    KpSetEnv('KP_ZERO_STUB_SLEEP_PROVIDER', SaveSleepP);
    KpSetEnv('KP_ZERO_STUB_SLEEP_S', SaveSleepS);
    KpSetEnv('KP_ZERO_STUB_CLAIMS', SaveClaims);
    KpSetEnv('KP_ZERO_STUB_LOG', SaveLog);
    RemoveTestTree(Dir);
  end;
end;

procedure TTestPhasedLlmPool.TestD54510HarnessPoolPeakThree;
var
  Jobs: array of TLlmHarnessJob;
  Results: array of TLlmHarnessJobResult;
  i, Peak: Integer;
  Dir, SaveHarness, SaveSleepP, SaveSleepS, SaveClaims: string;
begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-54510b-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  SaveHarness := KpGetenv('KP_HARNESS_CMD');
  SaveSleepP := KpGetenv('KP_ZERO_STUB_SLEEP_PROVIDER');
  SaveSleepS := KpGetenv('KP_ZERO_STUB_SLEEP_S');
  SaveClaims := KpGetenv('KP_ZERO_STUB_CLAIMS');
  KpSetEnv('KP_HARNESS_CMD', ExpandFileName(KpRepoRoot + '/tests/fixtures/bin-stubs/zero-phased'));
  KpSetEnv('KP_ZERO_STUB_SLEEP_PROVIDER', 'p-sleep');
  KpSetEnv('KP_ZERO_STUB_SLEEP_S', '0.05');
  KpSetEnv('KP_ZERO_STUB_CLAIMS', 'NO_CLAIMS');
  SetLength(Jobs, 3);
  for i := 0 to High(Jobs) do
  begin
    Jobs[i].Profile := 'p-sleep';
    Jobs[i].Prompt := 'Stage CANDIDATES x';
    Jobs[i].Cwd := Dir;
    Jobs[i].TimeoutMs := 30000;
    Jobs[i].MaxTurns := 1;
  end;
  try
    AssertTrue(RunLlmHarnessPool(Jobs, 4, Results, Peak));
    AssertEquals(3, Peak);
  finally
    KpSetEnv('KP_HARNESS_CMD', SaveHarness);
    KpSetEnv('KP_ZERO_STUB_SLEEP_PROVIDER', SaveSleepP);
    KpSetEnv('KP_ZERO_STUB_SLEEP_S', SaveSleepS);
    KpSetEnv('KP_ZERO_STUB_CLAIMS', SaveClaims);
    RemoveTestTree(Dir);
  end;
end;

procedure TTestPhasedLlmPool.TestRunHarnessCallSlot;
var
  Dir, SaveHarness, SaveClaims, SaveStubLog, Err: string;
  R: TCallResult;
  Sess: TSessionPlan;
begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-hslot-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  SaveHarness := KpGetenv('KP_HARNESS_CMD');
  SaveClaims := KpGetenv('KP_ZERO_STUB_CLAIMS');
  SaveStubLog := KpGetenv('KP_ZERO_STUB_LOG');
  KpSetEnv('KP_HARNESS_CMD', ExpandFileName(KpRepoRoot + '/tests/fixtures/bin-stubs/zero-phased'));
  KpSetEnv('KP_ZERO_STUB_LOG', '');
  KpSetEnv('KP_ZERO_STUB_SLEEP_PROVIDER', 'p-sleep');
  KpSetEnv('KP_ZERO_STUB_SLEEP_S', '0.02');
  KpSetEnv('KP_ZERO_STUB_CLAIMS', 'CLAIM|slot-ping:1|MEDIUM|slot stub');
  Sess := PlanSession('', '', '', '');
  GPhasedParallel := 4;
  GPhasedLlmSlot := 2;
  try
    R := RunHarnessCallSlot('p-sleep', Dir, 'Stage CANDIDATES slot-ping', '', '', Sess, 30, 1, 2, Err);
    AssertTrue(R.Ok);
    AssertTrue(Length(Trim(R.Text)) > 0);
  finally
    GPhasedParallel := 1;
    GPhasedLlmSlot := 0;
    KpSetEnv('KP_HARNESS_CMD', SaveHarness);
    KpSetEnv('KP_ZERO_STUB_SLEEP_S', '');
    KpSetEnv('KP_ZERO_STUB_CLAIMS', SaveClaims);
    KpSetEnv('KP_ZERO_STUB_LOG', SaveStubLog);
    RemoveTestTree(Dir);
  end;
end;

procedure TTestPhasedLlmPool.TestHarnessExecOverlapPeakTwo;
var
  Dir, SaveHarness, SaveSleepP, SaveSleepS, Err: string;
  H0, H1: THarnessExecHandle;
  Job0, Job1: TLlmHarnessJob;
  R: TCallResult;
  Running, Peak: Integer;
begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-exec2-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  SaveHarness := KpGetenv('KP_HARNESS_CMD');
  SaveSleepP := KpGetenv('KP_ZERO_STUB_SLEEP_PROVIDER');
  SaveSleepS := KpGetenv('KP_ZERO_STUB_SLEEP_S');
  KpSetEnv('KP_HARNESS_CMD', ExpandFileName(KpRepoRoot + '/tests/fixtures/bin-stubs/zero-phased'));
  KpSetEnv('KP_ZERO_STUB_SLEEP_PROVIDER', 'p-sleep');
  KpSetEnv('KP_ZERO_STUB_SLEEP_S', '0.15');
  Job0.Profile := 'p-sleep';
  Job0.Prompt := 'job0';
  Job0.Cwd := Dir;
  Job0.TimeoutMs := 60000;
  Job0.MaxTurns := 1;
  Job1 := Job0;
  Job1.Prompt := 'job1';
  Peak := 0;
  try
    AssertTrue(HarnessExecStart(H0, Job0, 0, 1, Err));
    AssertTrue(HarnessExecStart(H1, Job1, 1, 2, Err));
    repeat
      Running := 0;
      if H0.Started and (H0.Slot.Proc <> nil) and H0.Slot.Proc.Running then
        Inc(Running);
      if H1.Started and (H1.Slot.Proc <> nil) and H1.Slot.Proc.Running then
        Inc(Running);
      if Running > Peak then
        Peak := Running;
      if H0.Started then
      begin
        if HarnessExecPoll(H0) then
          AssertTrue(HarnessExecFinish(H0, R));
      end;
      if H1.Started then
      begin
        if HarnessExecPoll(H1) then
          AssertTrue(HarnessExecFinish(H1, R));
      end;
      if H0.Started or H1.Started then
        Sleep(20);
    until (not H0.Started) and (not H1.Started);
    AssertEquals(2, Peak);
  finally
    KpSetEnv('KP_HARNESS_CMD', SaveHarness);
    KpSetEnv('KP_ZERO_STUB_SLEEP_PROVIDER', SaveSleepP);
    KpSetEnv('KP_ZERO_STUB_SLEEP_S', SaveSleepS);
    RemoveTestTree(Dir);
  end;
end;

procedure TTestPhasedLlmPool.TestHarnessExecFinishPreservesJobIxText;
var
  Dir, SaveHarness, Err: string;
  H: THarnessExecHandle;
  Job: TLlmHarnessJob;
  R: TCallResult;
begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-exec-ix-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  SaveHarness := KpGetenv('KP_HARNESS_CMD');
  KpSetEnv('KP_HARNESS_CMD', ExpandFileName(KpRepoRoot + '/tests/fixtures/bin-stubs/zero-phased'));
  Job.Profile := 'p-other';
  Job.Prompt := 'plain prompt without stage banner';
  Job.Cwd := Dir;
  Job.TimeoutMs := 60000;
  Job.MaxTurns := 1;
  try
    AssertTrue(HarnessExecStart(H, Job, 2, 1, Err));
    repeat
      Sleep(20);
    until HarnessExecPoll(H);
    AssertTrue(HarnessExecFinish(H, R));
    AssertTrue(R.Ok);
    AssertEquals('OK', Trim(R.Text));
  finally
    KpSetEnv('KP_HARNESS_CMD', SaveHarness);
    RemoveTestTree(Dir);
  end;
end;

procedure TTestPhasedLlmPool.TestHarnessExecFinishJobIxMinusOne;
var
  Dir, SaveHarness, Err: string;
  H: THarnessExecHandle;
  Job: TLlmHarnessJob;
  R: TCallResult;
begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-exec-m1-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  SaveHarness := KpGetenv('KP_HARNESS_CMD');
  KpSetEnv('KP_HARNESS_CMD', ExpandFileName(KpRepoRoot + '/tests/fixtures/bin-stubs/zero-phased'));
  Job.Profile := 'p-other';
  Job.Prompt := 'plain prompt without stage banner';
  Job.Cwd := Dir;
  Job.TimeoutMs := 60000;
  Job.MaxTurns := 1;
  try
    { JobIx = -1 reproduz o caminho da sonda (B2). Não deve crashar. }
    AssertTrue(HarnessExecStart(H, Job, -1, 1, Err));
    repeat
      Sleep(20);
    until HarnessExecPoll(H);
    AssertTrue(HarnessExecFinish(H, R));
    AssertTrue(R.Ok);
    AssertEquals('OK', Trim(R.Text));
  finally
    KpSetEnv('KP_HARNESS_CMD', SaveHarness);
    RemoveTestTree(Dir);
  end;
end;

procedure TTestPhasedLlmPool.TestHarnessExecFinishTimeoutNotEmptyAnswer;
var
  Dir, SaveHarness, SaveSleepP, SaveSleepS, Err: string;
  H: THarnessExecHandle;
  Job: TLlmHarnessJob;
  R: TCallResult;
  Cls: string;
begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-exec-to-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  SaveHarness := KpGetenv('KP_HARNESS_CMD');
  SaveSleepP := KpGetenv('KP_ZERO_STUB_SLEEP_PROVIDER');
  SaveSleepS := KpGetenv('KP_ZERO_STUB_SLEEP_S');
  KpSetEnv('KP_HARNESS_CMD', ExpandFileName(KpRepoRoot + '/tests/fixtures/bin-stubs/zero-phased'));
  KpSetEnv('KP_ZERO_STUB_SLEEP_PROVIDER', 'p-sleep');
  KpSetEnv('KP_ZERO_STUB_SLEEP_S', '2');
  Job.Profile := 'p-sleep';
  Job.Prompt := 'wait';
  Job.Cwd := Dir;
  Job.TimeoutMs := 500;
  Job.MaxTurns := 1;
  try
    AssertTrue(HarnessExecStart(H, Job, 0, 1, Err));
    repeat
      Sleep(30);
    until HarnessExecPoll(H);
    AssertTrue(HarnessExecFinish(H, R));
    AssertEquals(124, R.Code);
    Cls := CallFailureClass(R.ErrMsg, R.Code, False);
    AssertEquals('timeout', Cls);
  finally
    KpSetEnv('KP_HARNESS_CMD', SaveHarness);
    KpSetEnv('KP_ZERO_STUB_SLEEP_PROVIDER', SaveSleepP);
    KpSetEnv('KP_ZERO_STUB_SLEEP_S', SaveSleepS);
    RemoveTestTree(Dir);
  end;
end;

procedure TTestPhasedLlmPool.TestD54519AcpParallelForcesExec;
var
  T, N: string;
  P: Integer;
begin
  T := 'acp';
  P := PhasedParallelPrepareTransport('4', True, T, N);
  AssertEquals(4, P);
  AssertEquals('exec', T);
  AssertTrue(Pos('KP_HARNESS_TRANSPORT=acp', N) > 0);
  T := 'acp';
  N := 'x';
  P := PhasedParallelPrepareTransport('1', True, T, N);
  AssertEquals(1, P);
  AssertEquals('acp', T);
  AssertEquals('', N);
  T := 'exec';
  P := PhasedParallelPrepareTransport('4', True, T, N);
  AssertEquals('exec', T);
end;

initialization

  RegisterTest(TTestPhasedLlmPool);

end.