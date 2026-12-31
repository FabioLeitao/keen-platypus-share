unit kpphasedllmpool;

{$mode objfpc}{$H+}

{ 5.45 (keen-platypus#533): bounded LLM parallelism — slot gate and harness exec pool (no threads). }

interface

uses
  Classes, Process, SysUtils, kpphasedclaims, kpphasedmatrix, kpphasedcall, kpphasedrunstate;

type
  TLlmPoolGate = record
    Limit: Integer;
    Active: Integer;
    Peak: Integer;
  end;

  { one harness exec child for the pool (coordinator channels) }
  TLlmHarnessJob = record
    Profile: string;
    Prompt: string;
    Cwd: string;
    Model: string;
    Effort: string;
    Sess: TSessionPlan;
    TimeoutMs: Integer;
    MaxTurns: Integer;
  end;

  TLlmHarnessJobResult = record
    JobIx: Integer;
    SlotIx: Integer;
    Raw: string;
    Code: Integer;
    Ok: Boolean;
  end;
  TLlmHarnessJobResults = array of TLlmHarnessJobResult;

  TLlmSlot = record
    Proc: TProcess;
    JobIx: Integer;
    SlotIx: Integer;
    ChildEnv: TStringList;
    TempDir: string;
    Buf: string;
    T0: QWord;
    TimeoutMs: Integer;
    Spawned: Boolean;
    Killed: Boolean;
    { contract 13 (revisão de 03/dez): the output of the child passed MaxBytes; never Killed (124, timeout) }
    Overflow: Boolean;
    MaxBytes: Int64;
    Exe: string;
    Args: TStrArr;
  end;

  { One non-blocking harness exec child for the stage-2 coordinator. }
  THarnessExecHandle = record
    Slot: TLlmSlot;
    Started: Boolean;
    T0: QWord;
  end;

procedure LlmPoolGateInit(var G: TLlmPoolGate; Limit: Integer);
function LlmPoolGateFull(const G: TLlmPoolGate): Boolean;
procedure LlmPoolGateEnter(var G: TLlmPoolGate);
procedure LlmPoolGateLeave(var G: TLlmPoolGate);
{ Deterministic simulation helper for tests: run Jobs steps each holding one slot, never above Limit. }
procedure LlmPoolSimulateJobs(var G: TLlmPoolGate; Jobs: Integer);
{ D5.45-19: with P > 1, the LLM pool uses exec only; sets GPhasedParallel and may rewrite Transport. }
function PhasedParallelPrepareTransport(const EnvParallel: string; PrMode: Boolean;
  var Transport: string; out Notice: string): Integer;
{ Runs KP_HARNESS_CMD exec jobs with at most Limit concurrent children. Peak is max in-flight;
  Results are indexed by job order (0..High(Jobs)). D5.45-10 / pool coordinator skeleton. }
function RunLlmHarnessPool(const Jobs: array of TLlmHarnessJob; Limit: Integer;
  out Results: TLlmHarnessJobResults; out Peak: Integer): Boolean;

{ One blocking harness exec call through the pool slot path (child env, pipes). Used by RunLadder when P>1. }
function RunHarnessCallSlot(const Profile, Cwd, Prompt, Model, Effort: string; const Sess: TSessionPlan;
  TimeoutS, MaxTurns: Integer; SlotIx: Integer; out Err: string): TCallResult;

procedure HarnessExecHandleInit(out H: THarnessExecHandle);
{ contract 13: KP_REVIEW_PHASED_MAX_OUTPUT_BYTES, 65536..67108864, default 8 MiB; the cap of the stdout and stderr
  of each pool child }
function PhasedMaxOutputBytes: Int64;
function HarnessExecStart(var H: THarnessExecHandle; const Job: TLlmHarnessJob; JobIx, SlotIx: Integer;
  out Err: string): Boolean;
function HarnessExecPoll(var H: THarnessExecHandle): Boolean;
function HarnessExecFinish(var H: THarnessExecHandle; out Res: TCallResult): Boolean;
{ kills a started child (if still running), reaps it, frees its process, env and prompt temp dir; resets H }
procedure HarnessExecCancel(var H: THarnessExecHandle);

implementation

uses
  DateUtils, kpcommon, kpsecuretemp, kpharnessinvoke;

const
  MaxOutputDefault = 8388608;
  MaxOutputMin = 65536;
  MaxOutputMax = 67108864;

{ contract 13 (revisão de 03/dez): the output of one pool child never grows past S.MaxBytes. Past it, the child is
  killed, the buffer is dropped unread and the slot is marked Overflow (never Killed: that is the timeout, 124).
  The loop reads at most the cap, so not even a child that writes nonstop holds the coordinator. }
procedure DrainSlot(var S: TLlmSlot);
var
  Chunk: string;
  N: Integer;
begin
  if (S.Proc = nil) or (S.Proc.Output = nil) or S.Overflow then
    Exit;
  while S.Proc.Output.NumBytesAvailable > 0 do
  begin
    N := S.Proc.Output.NumBytesAvailable;
    if (S.MaxBytes > 0) and (Int64(Length(S.Buf)) + N > S.MaxBytes) then
    begin
      S.Overflow := True;
      S.Buf := '';
      if S.Proc.Running then
        S.Proc.Terminate(1);
      Exit;
    end;
    SetLength(Chunk, N);
    N := S.Proc.Output.Read(Chunk[1], N);
    if N <= 0 then
      Break;
    SetLength(Chunk, N);
    S.Buf := S.Buf + Chunk;
  end;
end;

procedure FreeSlot(var S: TLlmSlot);
begin
  if S.Proc <> nil then
  begin
    if S.Proc.Running then
    begin
      S.Killed := True;
      S.Proc.Terminate(1);
      S.Proc.WaitOnExit;
    end;
    S.Proc.Free;
    S.Proc := nil;
  end;
  if S.ChildEnv <> nil then
  begin
    S.ChildEnv.Free;
    S.ChildEnv := nil;
  end;
  if S.TempDir <> '' then
  begin
    RemovePrivateTempDir(S.TempDir);
    S.TempDir := '';
  end;
end;

function PhasedParallelPrepareTransport(const EnvParallel: string; PrMode: Boolean;
  var Transport: string; out Notice: string): Integer;
begin
  Result := PhasedParallelOf(EnvParallel, PrMode);
  GPhasedParallel := Result;
  Notice := '';
  if (Result > 1) and (LowerCase(Trim(Transport)) = 'acp') then
  begin
    Transport := 'exec';
    Notice := 'paralelo: P=' + IntToStr(Result) + ' (exec; KP_HARNESS_TRANSPORT=acp ignorado)';
  end;
end;

procedure LlmPoolGateInit(var G: TLlmPoolGate; Limit: Integer);
begin
  if Limit < 1 then
    Limit := 1;
  G.Limit := Limit;
  G.Active := 0;
  G.Peak := 0;
end;

function LlmPoolGateFull(const G: TLlmPoolGate): Boolean;
begin
  Result := G.Active >= G.Limit;
end;

procedure LlmPoolGateEnter(var G: TLlmPoolGate);
begin
  if G.Active < G.Limit then
  begin
    Inc(G.Active);
    if G.Active > G.Peak then
      G.Peak := G.Active;
  end;
end;

procedure LlmPoolGateLeave(var G: TLlmPoolGate);
begin
  if G.Active > 0 then
    Dec(G.Active);
end;

procedure LlmPoolSimulateJobs(var G: TLlmPoolGate; Jobs: Integer);
var
  done: Integer;
begin
  done := 0;
  while done < Jobs do
  begin
    while (not LlmPoolGateFull(G)) and (done < Jobs) do
    begin
      LlmPoolGateEnter(G);
      Inc(done);
    end;
    while G.Active > 0 do
      LlmPoolGateLeave(G);
  end;
end;

function StartHarnessSlot(var S: TLlmSlot; const Job: TLlmHarnessJob; JobIx, SlotIx: Integer;
  const HarnessExe: string; out Err: string): Boolean;
var
  PromptFile, Why: string;
  SL: TStringList;
  Extra: TStrArr;
  Sess: TSessionPlan;
  i: Integer;
begin
  Result := False;
  Err := '';
  S.JobIx := JobIx;
  S.SlotIx := SlotIx;
  S.Buf := '';
  S.Overflow := False;
  S.MaxBytes := PhasedMaxOutputBytes;
  S.TimeoutMs := Job.TimeoutMs;
  if S.TimeoutMs < 1 then
    S.TimeoutMs := 1000;
  S.TempDir := '';
  if not MakePrivateTempDir('kp-phased-prompt', S.TempDir, Why) then
  begin
    Err := Why;
    Exit;
  end;
  PromptFile := IncludeTrailingPathDelimiter(S.TempDir) + 'prompt.txt';
  SL := TStringList.Create;
  try
    SL.Text := Job.Prompt;
    SL.SaveToFile(PromptFile);
  finally
    SL.Free;
  end;
  if (Job.Model <> '') or (Job.Effort <> '') or (Job.Sess.Init <> '') or (Job.Sess.Resume <> '') or
    (Job.Sess.Fork <> '') then
    Sess := Job.Sess
  else
    Sess := PlanSession('', '', '', '');
  Extra := PhasedExecArgs(PromptFile, Job.Cwd, Job.Model, Job.Effort, Sess, Job.MaxTurns, GPhasedStageTools);
  S.ChildEnv := TStringList.Create;
  if Job.Profile <> '' then
    S.ChildEnv.Values['ZERO_PROVIDER'] := Job.Profile;
  S.Exe := HarnessExe;
  SL := TStringList.Create;
  try
    FillHarnessArgv(Extra, SL);
    SetLength(S.Args, SL.Count);
    for i := 0 to SL.Count - 1 do
      S.Args[i] := SL[i];
  finally
    SL.Free;
  end;
  S.Proc := TProcess.Create(nil);
  S.Proc.Executable := HarnessExe;
  for i := 0 to High(S.Args) do
    S.Proc.Parameters.Add(S.Args[i]);
  if Job.Cwd <> '' then
    S.Proc.CurrentDirectory := Job.Cwd;
  S.Proc.Options := [poUsePipes, poStdErrToOutPut];
  S.Proc.ShowWindow := swoHIDE;
  ApplyEnvOverrides(S.Proc);
  ApplyChildEnvironment(S.Proc, S.ChildEnv);
  S.T0 := GetTickCount64;
  S.Spawned := False;
  S.Killed := False;
  try
    S.Proc.Execute;
    S.Spawned := True;
    Result := True;
  except
    on E: Exception do
    begin
      Err := E.Message;
      FreeSlot(S);
    end;
  end;
end;

procedure FinishSlot(var S: TLlmSlot; var Results: TLlmHarnessJobResults);
var
  Code: Integer;
  P: TCallResult;
begin
  DrainSlot(S);
  if S.Overflow then
    { a harness error, never the timeout code; the truncated output is never parsed as an answer }
    Code := 1
  else if S.Killed then
    Code := 124
  else if S.Spawned then
  begin
    Code := S.Proc.ExitCode;
    NotifyProcessObserver(S.Exe, S.Args, Code, S.T0, S.Spawned, S.Killed);
  end
  else
    Code := 127;
  if S.Overflow then
  begin
    S.Buf := '';
    P.Ok := False;
  end
  else
    P := ParseHarnessEvents(S.Buf, Code);
  Results[S.JobIx].JobIx := S.JobIx;
  Results[S.JobIx].SlotIx := S.SlotIx;
  Results[S.JobIx].Raw := S.Buf;
  Results[S.JobIx].Code := Code;
  Results[S.JobIx].Ok := P.Ok;
  FreeSlot(S);
end;

function RunLlmHarnessPool(const Jobs: array of TLlmHarnessJob; Limit: Integer;
  out Results: TLlmHarnessJobResults; out Peak: Integer): Boolean;
var
  Slots: array of TLlmSlot;
  HarnessExe, Err: string;
  Code: Integer;
  i, Next, Running: Integer;
  Gate: TLlmPoolGate;
begin
  Peak := 0;
  Result := False;
  SetLength(Results, Length(Jobs));
  for i := 0 to High(Results) do
  begin
    Results[i].JobIx := i;
    Results[i].SlotIx := 0;
    Results[i].Raw := '';
    Results[i].Code := 127;
    Results[i].Ok := False;
  end;
  if Length(Jobs) = 0 then
    Exit(True);
  if not HarnessExecutable(HarnessExe, Err, Code) then
    Exit;
  if not RecordHarnessEvidence(HarnessExe, Err) then
    Exit;
  if Limit < 1 then
    Limit := 1;
  if Limit > Length(Jobs) then
    Limit := Length(Jobs);
  SetLength(Slots, Limit);
  for i := 0 to High(Slots) do
  begin
    Slots[i].Proc := nil;
    Slots[i].ChildEnv := nil;
    Slots[i].TempDir := '';
  end;
  LlmPoolGateInit(Gate, Limit);
  Next := 0;
  Running := 0;
  try
    repeat
      for i := 0 to High(Slots) do
        if (Slots[i].Proc = nil) and (Next < Length(Jobs)) then
        begin
          if StartHarnessSlot(Slots[i], Jobs[Next], Next, i + 1, HarnessExe, Err) then
          begin
            Inc(Running);
            LlmPoolGateEnter(Gate);
            if Gate.Peak > Peak then
              Peak := Gate.Peak;
            if Running > Peak then
              Peak := Running;
            GPhasedLlmJob := Next + 1;
            GPhasedLlmSlot := i + 1;
            Inc(Next);
          end
          else
          begin
            Results[Next].Raw := Err;
            Results[Next].Code := 127;
            Inc(Next);
          end;
        end;
      for i := 0 to High(Slots) do
        if Slots[i].Proc <> nil then
        begin
          DrainSlot(Slots[i]);
          if Slots[i].Overflow or not Slots[i].Proc.Running then
          begin
            Slots[i].Proc.WaitOnExit;
            DrainSlot(Slots[i]);
            FinishSlot(Slots[i], Results);
            LlmPoolGateLeave(Gate);
            Dec(Running);
            if Gate.Peak > Peak then
              Peak := Gate.Peak;
          end
          else if Int64(GetTickCount64 - Slots[i].T0) > Slots[i].TimeoutMs then
          begin
            Slots[i].Killed := True;
            Slots[i].Proc.Terminate(1);
            Slots[i].Proc.WaitOnExit;
            DrainSlot(Slots[i]);
            Results[Slots[i].JobIx].Code := 124;
            FinishSlot(Slots[i], Results);
            LlmPoolGateLeave(Gate);
            Dec(Running);
          end;
        end;
      if Running > 0 then
        Sleep(50);
    until (Next >= Length(Jobs)) and (Running = 0);
    Result := True;
  finally
    for i := 0 to High(Slots) do
      if Slots[i].Proc <> nil then
      begin
        Slots[i].Killed := True;
        Slots[i].Proc.Terminate(1);
        Slots[i].Proc.WaitOnExit;
        FinishSlot(Slots[i], Results);
        LlmPoolGateLeave(Gate);
        if Running > 0 then
          Dec(Running);
      end;
    GPhasedLlmJob := 0;
    GPhasedLlmSlot := 0;
  end;
  if Gate.Peak > Peak then
    Peak := Gate.Peak;
end;

function PhasedMaxOutputBytes: Int64;
var
  V: Int64;
begin
  if TryStrToInt64(Trim(KpGetenv('KP_REVIEW_PHASED_MAX_OUTPUT_BYTES')), V) and (V >= MaxOutputMin) and
    (V <= MaxOutputMax) then
    Result := V
  else
    Result := MaxOutputDefault;
end;

procedure HarnessExecCancel(var H: THarnessExecHandle);
begin
  H.Slot.Killed := True;
  FreeSlot(H.Slot);
  HarnessExecHandleInit(H);
end;

procedure HarnessExecHandleInit(out H: THarnessExecHandle);
begin
  H.Slot.Proc := nil;
  H.Slot.ChildEnv := nil;
  H.Slot.TempDir := '';
  H.Started := False;
  H.T0 := 0;
end;

function HarnessExecStart(var H: THarnessExecHandle; const Job: TLlmHarnessJob; JobIx, SlotIx: Integer;
  out Err: string): Boolean;
var
  HarnessExe: string;
  Code: Integer;
begin
  HarnessExecHandleInit(H);
  if not HarnessExecutable(HarnessExe, Err, Code) then
    Exit(False);
  if not StartHarnessSlot(H.Slot, Job, JobIx, SlotIx, HarnessExe, Err) then
    Exit(False);
  H.Started := True;
  H.T0 := GetTickCount64;
  GPhasedLlmJob := JobIx + 1;
  GPhasedLlmSlot := SlotIx;
  Result := True;
end;

function HarnessExecPoll(var H: THarnessExecHandle): Boolean;
begin
  Result := False;
  if not H.Started then
    Exit;
  DrainSlot(H.Slot);
  if H.Slot.Overflow or (H.Slot.Proc = nil) or (not H.Slot.Proc.Running) then
    Exit(True);
  if Int64(GetTickCount64 - H.Slot.T0) > H.Slot.TimeoutMs then
  begin
    H.Slot.Killed := True;
    H.Slot.Proc.Terminate(1);
    Exit(True);
  end;
end;

function HarnessExecFinish(var H: THarnessExecHandle; out Res: TCallResult): Boolean;
var
  Results: TLlmHarnessJobResults;
  Idx: Integer;
  Ov: Boolean;
  OvBytes: Int64;
begin
  Result := False;
  Res.Ok := False;
  Res.Text := '';
  Res.Code := 1;
  Res.Secs := 0;
  if not H.Started then
    Exit;
  Ov := H.Slot.Overflow;
  OvBytes := H.Slot.MaxBytes;
  if (H.Slot.Proc <> nil) and H.Slot.Proc.Running then
  begin
    { an overflowing child was already terminated by DrainSlot; it is never marked Killed (timeout) }
    if not Ov then
      H.Slot.Killed := True;
    H.Slot.Proc.Terminate(1);
  end;
  if H.Slot.Proc <> nil then
  begin
    H.Slot.Proc.WaitOnExit;
    DrainSlot(H.Slot);
  end;
  Idx := H.Slot.JobIx;
  if Idx < 0 then
    Idx := 0;
  { B2: FinishSlot escreve em Results[S.JobIx]; garantir que o slot tenha índice válido }
  H.Slot.JobIx := Idx;
  SetLength(Results, Idx + 1);
  FinishSlot(H.Slot, Results);
  Res := ParseHarnessEvents(Results[Idx].Raw, Results[Idx].Code);
  Res.Secs := Round((GetTickCount64 - H.T0) / 1000);
  if Res.Secs < 1 then
    Res.Secs := 1;
  if Ov then
  begin
    { contract 13: a harness_error (CallFailureClass), not a timeout, so no 5.44 retry }
    Res.Ok := False;
    Res.Text := '';
    Res.Code := 1;
    Res.ErrMsg := 'saída do harness passou de ' + IntToStr(OvBytes) + ' bytes';
  end
  else if (not Res.Ok) and (Res.ErrMsg = '') then
  begin
    if Results[Idx].Code = 124 then
      Res.ErrMsg := 'timeout'
    else if Res.Code = 0 then
      Res.ErrMsg := 'resposta final vazia'
    else
      Res.ErrMsg := Copy(Trim(Results[Idx].Raw), 1, 160);
  end;
  HarnessExecHandleInit(H);
  Result := True;
end;

function RunHarnessCallSlot(const Profile, Cwd, Prompt, Model, Effort: string; const Sess: TSessionPlan;
  TimeoutS, MaxTurns: Integer; SlotIx: Integer; out Err: string): TCallResult;
var
  H: THarnessExecHandle;
  Job: TLlmHarnessJob;
begin
  Result.Ok := False;
  Result.Text := '';
  Result.Code := 1;
  Result.Secs := 0;
  Err := '';
  if SlotIx < 1 then
    SlotIx := 1;
  Job.Profile := Profile;
  Job.Prompt := Prompt;
  Job.Cwd := Cwd;
  Job.Model := Model;
  Job.Effort := Effort;
  Job.Sess := Sess;
  if TimeoutS < 1 then
    TimeoutS := 1;
  Job.TimeoutMs := TimeoutS * 1000;
  Job.MaxTurns := MaxTurns;
  if not HarnessExecStart(H, Job, 0, SlotIx, Err) then
  begin
    Result.ErrMsg := Err;
    Exit;
  end;
  repeat
    Sleep(50);
  until HarnessExecPoll(H);
  if not HarnessExecFinish(H, Result) then
    Result.ErrMsg := 'harness finish';
end;

end.