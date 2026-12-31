unit kpphasedstage2coord;

{$mode objfpc}{$H+}

{ 5.45 (keen-platypus#533): stage-2 coordinator helpers — ordered apply after parallel ladders. }

interface

uses
  Classes, SysUtils, kpharnessacp, kpphasedargs, kpphasedprofiles, kpphasedclaims, kpphaseddiff, kpphasedmatrix,
  kpphasedbatch, kpphasedcall, kpphasedreport, kpphasedstage2job, kpphasedrunstate;

type
  TStage2ApplyOrder = array of Integer;

  TStage2PendingLadder = record
    LadderOk, PromptFailed: Boolean;
    BatchLabel, FileList, Used, Own: string;
    Res: TCallResult;
  end;

  { D5.45-21 test seam: called once per turn of the pool loop, inside its try/finally. Nil in production;
    a test sets it to raise in the middle of the pool. }
  TStage2PoolTurnHook = procedure;

var
  Stage2PoolTurnHook: TStage2PoolTurnHook = nil;

{ Lowest job index whose ladder finished and is not applied yet, while every earlier index is applied.
  Returns -1 when nothing can apply yet or all jobs are applied. }
function Stage2PickApplyJob(const LadderDone, Applied: array of Boolean): Integer;

{ Deterministic test helper: given jobs 0..JobCount-1 and the order ladder completions arrive,
  returns the sequence of apply indices (always ascending, gap-free from 0). }
function Stage2SimulateOrderedApply(JobCount: Integer; const LadderFinishOrder: array of Integer;
  out ApplyOrder: TStage2ApplyOrder): Boolean;

function Stage2SimulateSerialDispatchOrder(const Jobs: TStage2LlmJobs; out Order: TStage2ApplyOrder): Boolean;

function Stage2SimulateCoordinatedPeak(const Jobs: TStage2LlmJobs; Parallel: Integer): Integer;

{ Stage 2 batch jobs via dispatch pick and ordered apply (ladder/apply split). With Parallel > 1 and exec
  transport, RunStage2CoordinatedJobsPool multiplexes TLadderAsync harness children across P slots. }
function RunStage2CoordinatedJobs(Parallel: Integer; const JobPlan: TStage2LlmJobs; const MxRun: TPhasedMatrixRun;
  const Opt: TPhasedOptions; const RootDir, SessPrefix: string; const Profiles: TProfileList; const Names: TStrArr;
  const Stages: TStageList; const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  MaxClaims, TimeoutS, MaxTurns: Integer; var Acp: TAcpHelper; var Log: TStringList; var TextErr, Status: string;
  var RunFailed: Boolean; var FileSess: TStrArr; var All: TClaims; var Extras: TPhasedReportExtras;
  var Unanswered: TUnansweredList; var OkCalls, FailCalls, ConsentDenied, FormatErrors, SessSeq: Integer;
  var LogShown, TextFlushed, UsageCalls, SumPrompt, SumCached, SumComp: Integer;
  DeniedAll: TStringList; out PromptFailed: Boolean): Boolean;

implementation

uses
  kpphasedladderasync, kpphasedprobe;

function Stage2AllDone(const Done: array of Boolean): Boolean; forward;

type
  TStage2PoolSlot = record
    JobIx, StageIx, StTimeout: Integer;
    Ladder: TLadderAsync;
    StageNames: TStrArr;
    StageModel, SessId, Prompt: string;
  end;

function RunStage2CoordinatedJobsPool(Parallel: Integer; const JobPlan: TStage2LlmJobs; const MxRun: TPhasedMatrixRun;
  const Opt: TPhasedOptions; const RootDir, SessPrefix: string; const Profiles: TProfileList; const Names: TStrArr;
  const Stages: TStageList; const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  MaxClaims, TimeoutS, MaxTurns: Integer; var Log: TStringList; var TextErr, Status: string;
  var RunFailed: Boolean; var FileSess: TStrArr; var All: TClaims; var Extras: TPhasedReportExtras;
  var Unanswered: TUnansweredList; var OkCalls, FailCalls, ConsentDenied, FormatErrors, SessSeq: Integer;
  var LogShown, TextFlushed, UsageCalls, SumPrompt, SumCached, SumComp: Integer;
  DeniedAll: TStringList; out PromptFailed: Boolean): Boolean;
var
  n, BatchCount, Pick, ApplyIx, StageIx, Running, Slot, j, i, StTurns, LotCap: Integer;
  Done, LadderDone, Applied, BatchInFlight, DispatchMask: array of Boolean;
  Slots: array of TStage2PoolSlot;
  Pending: array of TStage2PendingLadder;
  NeedSleep: Boolean;
  Probe: TParallelProbe;
  ProbeNames: TStrArr;

  procedure PoolShutdown;
  var
    S: Integer;
  begin
    ParallelProbeCancel(Probe);
    GParallelProbeDeferred := False;
    for S := 0 to High(Slots) do
      LadderAsyncCancel(Slots[S].Ladder);
  end;

begin
  PromptFailed := False;
  Result := True;
  ParallelProbeInit(Probe);
  n := Length(JobPlan);
  if n = 0 then
  begin
    if GParallelProbeDeferred and (Length(Names) > 0) then
    begin
      SetLength(ProbeNames, 1);
      ProbeNames[0] := Names[0];
      try
        ParallelProbeStart(Probe, ProbeNames, Profiles, nil, Opt.AllowExternal, RootDir, PhasedProbePromptText,
          Opt.Model, SessPrefix, TimeoutS, MaxTurns, SessSeq, Log);
        { the coordinator has nothing else to do: it waits for the probe }
        while not ParallelProbeTick(Probe, SessSeq) do
          Sleep(50);
      finally
        ParallelProbeCancel(Probe);
      end;
    end;
    GParallelProbeDeferred := False;
    Exit(True);
  end;
  BatchCount := JobPlan[0].BatchCount;
  SetLength(Done, n);
  SetLength(LadderDone, n);
  SetLength(Applied, n);
  SetLength(Pending, n);
  SetLength(BatchInFlight, BatchCount);
  SetLength(DispatchMask, n);
  SetLength(Slots, Parallel);
  for Slot := 0 to High(Slots) do
  begin
    Slots[Slot].JobIx := -1;
    LadderAsyncInit(Slots[Slot].Ladder);
  end;
  try
  { contract 13 (S6 of the blind review): the probe starts inside the try whose finally cancels it }
  if GParallelProbeDeferred and (Length(Names) > 0) then
  begin
    SetLength(ProbeNames, 1);
    ProbeNames[0] := Names[0];
    ParallelProbeStart(Probe, ProbeNames, Profiles, nil, Opt.AllowExternal, RootDir, PhasedProbePromptText, Opt.Model,
      SessPrefix, TimeoutS, MaxTurns, SessSeq, Log);
  end;
  repeat
    if Assigned(Stage2PoolTurnHook) then
      Stage2PoolTurnHook();
    repeat
      ApplyIx := Stage2PickApplyJob(LadderDone, Applied);
      if ApplyIx < 0 then
        Break;
      StageIx := JobPlan[ApplyIx].StageIx;
      ApplyStage2BatchLadderOutcome(Stages[StageIx], JobPlan[ApplyIx], Diffs, MaxClaims, Pending[ApplyIx].BatchLabel,
        Pending[ApplyIx].FileList, Pending[ApplyIx].Used, Pending[ApplyIx].LadderOk, Pending[ApplyIx].Res, FileSess,
        All, Extras, Unanswered, OkCalls, FailCalls, ConsentDenied, Log, LogShown, UsageCalls, SumPrompt, SumCached,
        SumComp, DeniedAll, Pending[ApplyIx].Own);
      Applied[ApplyIx] := True;
      Done[ApplyIx] := True;
    until False;
    if Stage2AllDone(Done) then
      Break;
    NeedSleep := False;
    Running := 0;
    for Slot := 0 to High(Slots) do
    begin
      if Slots[Slot].JobIx < 0 then
        Continue;
      Inc(Running);
      if Slots[Slot].Ladder.WaitingExec then
        NeedSleep := True;
      while Slots[Slot].JobIx >= 0 do
      begin
        if not LadderAsyncTick(Slots[Slot].Ladder, SessSeq) then
          Break;
        if not Slots[Slot].Ladder.Done then
          Continue;
        j := Slots[Slot].JobIx;
        FinishStage2BatchLadderAsync(Slots[Slot].Ladder, Pending[j].Res, Pending[j].Used, Pending[j].Own,
          Pending[j].LadderOk, FormatErrors);
        LadderDone[j] := True;
        BatchInFlight[JobPlan[j].BatchIx] := False;
        Slots[Slot].JobIx := -1;
        LadderAsyncCancel(Slots[Slot].Ladder);
        Break;
      end;
      if (Slots[Slot].JobIx >= 0) and Slots[Slot].Ladder.WaitingExec then
        NeedSleep := True;
    end;
    Running := 0;
    for Slot := 0 to High(Slots) do
      if Slots[Slot].JobIx >= 0 then
        Inc(Running);
    { contract 13: while the probe lives it holds channel P, and the lots have channels 1 to P - 1 }
    LotCap := Parallel;
    if Probe.Active then
      LotCap := Parallel - 1;
    if Running < LotCap then
    begin
      for i := 0 to n - 1 do
      begin
        DispatchMask[i] := Done[i];
        if LadderDone[i] and ((i > High(Applied)) or not Applied[i]) then
          DispatchMask[i] := True;
        for Slot := 0 to High(Slots) do
          if Slots[Slot].JobIx = i then
            DispatchMask[i] := True;
      end;
      Pick := Stage2PickDispatchJob(JobPlan, DispatchMask, Applied, BatchCount, BatchInFlight);
      if Pick >= 0 then
      begin
        JobPlan[Pick].SubIdx := BatchFilesForStage(Stages[JobPlan[Pick].StageIx], Diffs, All, JobPlan[Pick].LoteIdx);
        if Length(JobPlan[Pick].SubIdx) = 0 then
        begin
          Applied[Pick] := True;
          Done[Pick] := True;
        end
        else
        begin
        Slot := -1;
        for j := 0 to LotCap - 1 do
          if Slots[j].JobIx < 0 then
          begin
            Slot := j;
            Break;
          end;
        if Slot >= 0 then
        begin
          StageIx := JobPlan[Pick].StageIx;
          BatchInFlight[JobPlan[Pick].BatchIx] := True;
          Slots[Slot].JobIx := Pick;
          Slots[Slot].StageIx := StageIx;
          if not PrepareStage2BatchLadder(Pick + 1, MxRun, Opt, RootDir, SessPrefix, Profiles, Names, Stages[StageIx],
            JobPlan[Pick], Diffs, ScanNames, ScanTexts, MaxClaims, TimeoutS, MaxTurns, FileSess, All, Log, TextErr,
            Status, RunFailed, TextFlushed, LogShown, Pending[Pick].BatchLabel, Pending[Pick].FileList,
            Pending[Pick].Own, Slots[Slot].Prompt, Slots[Slot].StageModel, Slots[Slot].SessId, Slots[Slot].StageNames,
            Slots[Slot].StTimeout, StTurns, Pending[Pick].PromptFailed) then
          begin
            BatchInFlight[JobPlan[Pick].BatchIx] := False;
            Slots[Slot].JobIx := -1;
            if Pending[Pick].PromptFailed then
              PromptFailed := True;
            Exit(False);
          end;
          StartStage2BatchLadderAsync(Slots[Slot].Ladder, Pick + 1, Slot + 1, Stages[StageIx], JobPlan[Pick],
            Pending[Pick].BatchLabel, Slots[Slot].Prompt, Slots[Slot].StageModel, Slots[Slot].SessId, SessPrefix,
            Slots[Slot].StageNames, Profiles, Opt.AllowExternal, RootDir, Slots[Slot].StTimeout, MaxTurns, SessSeq,
            Log);
        end;
        end;
      end;
    end;
    if Probe.Active then
      ParallelProbeTick(Probe, SessSeq);
    if NeedSleep or Probe.Active then
      Sleep(50);
  until False;
  { contract 13: stage 2 ends only after the probe, whose result feeds the breaker of the tier stage 3 uses; the
    wait is bounded by the probe cap and the budget (its call is born with CappedCallTimeoutS) }
  while Probe.Active and not ParallelProbeTick(Probe, SessSeq) do
    Sleep(50);
  if not Stage2AllDone(Done) then
  begin
    Status := 'error';
    RunFailed := True;
    Log.Add('  - estágio 2 em lote: coordenador parou com jobs pendentes');
    Result := False;
  end
  else
    Result := not RunFailed;
  finally
    PoolShutdown;
  end;
end;

function Stage2AllDone(const Done: array of Boolean): Boolean;
var
  i: Integer;
begin
  for i := 0 to High(Done) do
    if not Done[i] then
      Exit(False);
  Result := True;
end;

function Stage2PickApplyJob(const LadderDone, Applied: array of Boolean): Integer;
var
  i: Integer;
begin
  Result := -1;
  if Length(LadderDone) <> Length(Applied) then
    Exit;
  for i := 0 to High(Applied) do
  begin
    if Applied[i] then
      Continue;
    if not LadderDone[i] then
      Exit(-1);
    Exit(i);
  end;
end;

function Stage2SimulateOrderedApply(JobCount: Integer; const LadderFinishOrder: array of Integer;
  out ApplyOrder: TStage2ApplyOrder): Boolean;
var
  LadderDone, Applied: array of Boolean;
  i, j, Pick: Integer;
begin
  Result := False;
  SetLength(ApplyOrder, 0);
  if JobCount < 1 then
    Exit(True);
  SetLength(LadderDone, JobCount);
  SetLength(Applied, JobCount);
  for i := 0 to High(LadderFinishOrder) do
  begin
    j := LadderFinishOrder[i];
    if (j < 0) or (j >= JobCount) then
      Exit;
    if LadderDone[j] then
      Exit;
    LadderDone[j] := True;
    repeat
      Pick := Stage2PickApplyJob(LadderDone, Applied);
      if Pick < 0 then
        Break;
      Applied[Pick] := True;
      SetLength(ApplyOrder, Length(ApplyOrder) + 1);
      ApplyOrder[High(ApplyOrder)] := Pick;
    until False;
  end;
  for i := 0 to JobCount - 1 do
    if not Applied[i] then
      Exit;
  Result := True;
end;

function Stage2SimulateSerialDispatchOrder(const Jobs: TStage2LlmJobs; out Order: TStage2ApplyOrder): Boolean;
var
  Done, BatchInFlight: array of Boolean;
  BatchCount, Pick, i: Integer;
begin
  SetLength(Order, 0);
  if Length(Jobs) = 0 then
    Exit(True);
  BatchCount := Jobs[0].BatchCount;
  SetLength(Done, Length(Jobs));
  SetLength(BatchInFlight, BatchCount);
  for i := 0 to High(BatchInFlight) do
    BatchInFlight[i] := False;
  repeat
    Pick := Stage2PickDispatchJob(Jobs, Done, Done, BatchCount, BatchInFlight);
    if Pick < 0 then
      Exit(Stage2AllDone(Done));
    SetLength(Order, Length(Order) + 1);
    Order[High(Order)] := Pick;
    Done[Pick] := True;
  until False;
end;

function Stage2SimulateCoordinatedPeak(const Jobs: TStage2LlmJobs; Parallel: Integer): Integer;
var
  Done, LadderDone, Applied, BatchInFlight: array of Boolean;
  InFlightJob: array of Integer;
  BatchCount, Peak, Running, Pick, ApplyIx, i, j, Slot, MinIx: Integer;
  AllDone: Boolean;
begin
  Result := 0;
  if Length(Jobs) = 0 then
    Exit;
  if Parallel < 1 then
    Parallel := 1;
  BatchCount := Jobs[0].BatchCount;
  SetLength(Done, Length(Jobs));
  SetLength(LadderDone, Length(Jobs));
  SetLength(Applied, Length(Jobs));
  SetLength(BatchInFlight, BatchCount);
  SetLength(InFlightJob, Parallel);
  Peak := 0;
  repeat
    repeat
      ApplyIx := Stage2PickApplyJob(LadderDone, Applied);
      if ApplyIx < 0 then
        Break;
      Applied[ApplyIx] := True;
      Done[ApplyIx] := True;
    until False;
    AllDone := True;
    for i := 0 to High(Jobs) do
      if not Done[i] then
      begin
        AllDone := False;
        Break;
      end;
    if AllDone then
      Break;
    Running := 0;
    for i := 0 to High(InFlightJob) do
      if InFlightJob[i] >= 0 then
        Inc(Running);
    Pick := Stage2PickDispatchJob(Jobs, Done, Applied, BatchCount, BatchInFlight);
    if (Pick >= 0) and (Running < Parallel) then
    begin
      for Slot := 0 to High(InFlightJob) do
        if InFlightJob[Slot] < 0 then
        begin
          InFlightJob[Slot] := Pick;
          LadderDone[Pick] := True;
          if Jobs[Pick].BatchIx <= High(BatchInFlight) then
            BatchInFlight[Jobs[Pick].BatchIx] := True;
          Inc(Running);
          if Running > Peak then
            Peak := Running;
          Break;
        end;
    end
    else if Running > 0 then
    begin
      MinIx := Length(Jobs);
      Slot := -1;
      for j := 0 to High(InFlightJob) do
        if (InFlightJob[j] >= 0) and (InFlightJob[j] < MinIx) then
        begin
          MinIx := InFlightJob[j];
          Slot := j;
        end;
      if Slot >= 0 then
      begin
        if Jobs[MinIx].BatchIx <= High(BatchInFlight) then
          BatchInFlight[Jobs[MinIx].BatchIx] := False;
        InFlightJob[Slot] := -1;
      end;
    end
    else
      Break;
  until False;
  Result := Peak;
end;

function RunStage2CoordinatedJobs(Parallel: Integer; const JobPlan: TStage2LlmJobs; const MxRun: TPhasedMatrixRun;
  const Opt: TPhasedOptions; const RootDir, SessPrefix: string; const Profiles: TProfileList; const Names: TStrArr;
  const Stages: TStageList; const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  MaxClaims, TimeoutS, MaxTurns: Integer; var Acp: TAcpHelper; var Log: TStringList; var TextErr, Status: string;
  var RunFailed: Boolean; var FileSess: TStrArr; var All: TClaims; var Extras: TPhasedReportExtras;
  var Unanswered: TUnansweredList; var OkCalls, FailCalls, ConsentDenied, FormatErrors, SessSeq: Integer;
  var LogShown, TextFlushed, UsageCalls, SumPrompt, SumCached, SumComp: Integer;
  DeniedAll: TStringList; out PromptFailed: Boolean): Boolean;
var
  n, BatchCount, Pick, ApplyIx, StageIx, Running, Slot, j: Integer;
  Done, LadderDone, Applied: array of Boolean;
  BatchInFlight: array of Boolean;
  InFlightJob: array of Integer;
  Pending: array of TStage2PendingLadder;
  Prompt: string;
begin
  if Parallel < 1 then
    Parallel := 1;
  if (Parallel > 1) and (Acp = nil) then
    Exit(RunStage2CoordinatedJobsPool(Parallel, JobPlan, MxRun, Opt, RootDir, SessPrefix, Profiles, Names, Stages,
      Diffs, ScanNames, ScanTexts, MaxClaims, TimeoutS, MaxTurns, Log, TextErr, Status, RunFailed, FileSess, All,
      Extras, Unanswered, OkCalls, FailCalls, ConsentDenied, FormatErrors, SessSeq, LogShown, TextFlushed, UsageCalls,
      SumPrompt, SumCached, SumComp, DeniedAll, PromptFailed));
  PromptFailed := False;
  Result := True;
  n := Length(JobPlan);
  if n = 0 then
    Exit(True);
  BatchCount := JobPlan[0].BatchCount;
  SetLength(Done, n);
  SetLength(LadderDone, n);
  SetLength(Applied, n);
  SetLength(Pending, n);
  SetLength(BatchInFlight, BatchCount);
  SetLength(InFlightJob, Parallel);
  for Slot := 0 to High(InFlightJob) do
    InFlightJob[Slot] := -1;
  while not Stage2AllDone(Done) do
  begin
    repeat
      ApplyIx := Stage2PickApplyJob(LadderDone, Applied);
      if ApplyIx < 0 then
        Break;
      StageIx := JobPlan[ApplyIx].StageIx;
      ApplyStage2BatchLadderOutcome(Stages[StageIx], JobPlan[ApplyIx], Diffs, MaxClaims, Pending[ApplyIx].BatchLabel,
        Pending[ApplyIx].FileList, Pending[ApplyIx].Used, Pending[ApplyIx].LadderOk, Pending[ApplyIx].Res, FileSess,
        All, Extras, Unanswered, OkCalls, FailCalls, ConsentDenied, Log, LogShown, UsageCalls, SumPrompt, SumCached,
        SumComp, DeniedAll, Pending[ApplyIx].Own);
      Applied[ApplyIx] := True;
      Done[ApplyIx] := True;
    until False;
    if Stage2AllDone(Done) then
      Break;
    Running := 0;
    for Slot := 0 to High(InFlightJob) do
      if InFlightJob[Slot] >= 0 then
        Inc(Running);
    if Running >= Parallel then
      Break;
    Pick := Stage2PickDispatchJob(JobPlan, Done, Applied, BatchCount, BatchInFlight);
    if Pick < 0 then
      Break;
    JobPlan[Pick].SubIdx := BatchFilesForStage(Stages[JobPlan[Pick].StageIx], Diffs, All, JobPlan[Pick].LoteIdx);
    if Length(JobPlan[Pick].SubIdx) = 0 then
    begin
      Applied[Pick] := True;
      Done[Pick] := True;
      Continue;
    end;
    Slot := -1;
    for j := 0 to High(InFlightJob) do
      if InFlightJob[j] < 0 then
      begin
        Slot := j;
        Break;
      end;
    if Slot < 0 then
      Break;
    StageIx := JobPlan[Pick].StageIx;
    BatchInFlight[JobPlan[Pick].BatchIx] := True;
    InFlightJob[Slot] := Pick;
    GPhasedLlmJob := Pick + 1;
    if Parallel > 1 then
      GPhasedLlmSlot := Slot + 1
    else
      GPhasedLlmSlot := 0;
    if not RunStage2BatchLadder(Pick + 1, MxRun, Opt, RootDir, SessPrefix, Profiles, Names, Stages[StageIx], JobPlan[Pick],
      Diffs, ScanNames, ScanTexts, MaxClaims, TimeoutS, MaxTurns, Acp, Log, TextErr, Status, RunFailed, FileSess, All,
      SessSeq, FormatErrors, LogShown, TextFlushed, Pending[Pick].BatchLabel, Pending[Pick].FileList,
      Pending[Pick].Used, Pending[Pick].Own, Prompt, Pending[Pick].Res, Pending[Pick].LadderOk,
      Pending[Pick].PromptFailed) then
    begin
      BatchInFlight[JobPlan[Pick].BatchIx] := False;
      InFlightJob[Slot] := -1;
      GPhasedLlmSlot := 0;
      if Pending[Pick].PromptFailed then
        PromptFailed := True;
      Exit(False);
    end;
    BatchInFlight[JobPlan[Pick].BatchIx] := False;
    InFlightJob[Slot] := -1;
    GPhasedLlmSlot := 0;
    LadderDone[Pick] := True;
    if RunFailed then
      Exit(False);
  end;
  if not Stage2AllDone(Done) then
  begin
    Status := 'error';
    RunFailed := True;
    Log.Add('  - estágio 2 em lote: coordenador parou com jobs pendentes');
    Exit(False);
  end;
  Result := not RunFailed;
end;

end.