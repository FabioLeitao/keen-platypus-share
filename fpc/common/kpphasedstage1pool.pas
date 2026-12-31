unit kpphasedstage1pool;

{$mode objfpc}{$H+}

{ 5.36, contract 0.1 (keen-platypus#515, D5.36-17/18): stage 1 runs one kp-code-review per changed file,
  up to KP_REVIEW_PHASED_STAGE1_PARALLEL at a time, with no threads: one loop starts the children,
  drains their pipes and collects them. Each child has its own private directory for the semgrep and
  scanner JSON, named in its own environment (never in the environment of the KP). The results are kept
  by file index, so the caller joins them in file order, byte for byte like the serial run.
  New code of the phased review goes in a unit of its own (ADR-0023). }

interface

uses
  Classes, SysUtils, kpphasedargs, kpphasedreport, kpphasedrunstate;

const
  Stage1ParallelDefault = 8;
  Stage1ParallelMax = 32;
  Stage1FileTimeoutMs = 300000;

type
  { sjNotStarted: the deadline or a failure stopped the pool before it; sjCut: killed by the deadline }
  TStage1JobState = (sjNotStarted, sjOk, sjFailed, sjCut);

  TStage1JobResult = record
    State: TStage1JobState;
    Output: string;       { stdout and stderr of kp-code-review, combined (the serial ScanOne) }
    SemgrepJson: string;  { this file's piece, as TakeCodeReviewSemgrepJson gives it }
    ScannerJson: string;  { this file's piece, as TakeCodeReviewScannerJson gives it }
    GitleaksJson: string; { 5.36: the raw gitleaks report of the --set job (the per-file ones defer it) }
    Code: Integer;
  end;
  TStage1JobResults = array of TStage1JobResult;

{ KP_REVIEW_PHASED_STAGE1_PARALLEL: 1..Stage1ParallelMax; empty or invalid = min(8, CPUs) }
function Stage1ParallelOf(const S: string): Integer;

{ Runs kp-code-review once per path (UserArgs [path]), at most Parallel at a time, in path order. The
  timeout of each child is min(300 s, what is left of the deadline of the run, PhasedDeadlineRemainingMs).
  - A child that exits non-zero or passes its own 300 s failed: no new child starts, the ones in flight
    end, and FailedIdx is the lowest failed index, with ErrMsg the line of RunKpBin (the cano reads it).
  - When the deadline ends, the children in flight are killed (sjCut) and no new one starts
    (sjNotStarted); Cut is True. That is not a failure.
  False only on a failure (FailedIdx >= 0); a kp-code-review that cannot be resolved fails index 0.
  CrAbs is the resolved binary. }
function RunStage1Pool(const Argv0: string; const Paths: array of string; Parallel: Integer;
  out CrAbs: string; out Results: TStage1JobResults; out FailedIdx: Integer; out Cut: Boolean;
  out ErrMsg: string): Boolean;

{ 5.36, contract 8: RunStage1Pool with the --set job. With SetList <> '' (a private 0600 file of NUL
  separated absolute paths) the set job (kp-code-review --set -- SetList) is job 0 and starts first; the
  per-file children get KP_CODE_REVIEW_SET_SCANNERS=deferred in their own environment. Parallel bounds
  the total, the set job included. A set job that exits non-zero or passes its own timeout failed:
  SetFailed, the function is False and ErrMsg names --set. SetRes is the set job (its state sjCut or
  sjNotStarted when the deadline ended first). With SetList = '' it is RunStage1Pool. SetRoot <> '' (the
  --diff-only private dir) adds --root SetRoot to the set job. }
function RunStage1PoolWithSet(const Argv0: string; const Paths: array of string; const SetList, SetRoot: string;
  Parallel: Integer; out CrAbs: string; out Results: TStage1JobResults; out SetRes: TStage1JobResult;
  out FailedIdx: Integer; out SetFailed, Cut: Boolean; out ErrMsg: string): Boolean;

{ D5.36-18: the deadline cut stage 1, so stage 2 does not run. Records the run (history) and writes the
  report: status partial, no claims, the files not scanned in unanswered (stage1, budget_exhausted),
  outcome.stage1 partial and outcome.llm not_run. TextOut is the stdout after the stage 1 block; the exit
  code stays 0. Stage1Record must have run. }
procedure WritePhasedStage1CutRun(const Opt: TPhasedOptions; const MxRun: TPhasedMatrixRun;
  const Unanswered: TUnansweredList; out TextOut: string; var TextErr: string);

implementation

uses
  process, kpcommon, kpsecuretemp, kpreviewtier0, kpphasedclaims, kpphasedoutcome, kpphasedhistory,
  kpphasedstage1, kpcodereviewset;

const
  CrName = 'kp-code-review';
  CrEnvVar = 'KP_CODE_REVIEW_BIN';
  { the JSON files a child writes, by the variable that names them (BeginCodeReview*Json) }
  JsonVars: array[0..4] of string = ('KP_CODE_REVIEW_SEMGREP_JSON', 'KP_CODE_REVIEW_RUFF_JSON',
    'KP_CODE_REVIEW_SHELLCHECK_JSON', 'KP_CODE_REVIEW_BANDIT_JSON', 'KP_CODE_REVIEW_GITLEAKS_JSON');
  JsonFiles: array[0..4] of string = ('semgrep.json', 'ruff.json', 'shellcheck.json', 'bandit.json',
    'gitleaks.json');

type
  TSlot = record
    Proc: TProcess;
    Job: Integer;
    Dir: string;
    Buf: string;
    T0: QWord;
    LimitMs: Int64;
    ByDeadline: Boolean;  { the limit is the deadline of the run, not the 300 s of the file }
    Spawned, Killed: Boolean;
    Args: array of string;
  end;

{$IFDEF UNIX}
function libc_sysconf(Name: LongInt): PtrInt; cdecl; external 'c' name 'sysconf';
{$ENDIF}

{ the CPUs online, from the OS: TThread.ProcessorCount is 1 on FPC 3.2.2/Linux (the 1st real run of
  the correction came out serial because of it) }
function OnlineCPUs: Integer;
{$IFDEF UNIX}
const
{$IFDEF LINUX}
  ScNprocessorsOnln = 84;
{$ELSE}
  ScNprocessorsOnln = 58;  { Darwin and the BSDs }
{$ENDIF}
var
  N: PtrInt;
{$ENDIF}
begin
  Result := TThread.ProcessorCount;
{$IFDEF UNIX}
  N := libc_sysconf(ScNprocessorsOnln);
  if (N >= 1) and (N <= 4096) then
    Result := N;
{$ENDIF}
  if Result < 1 then
    Result := 1;
end;

function Stage1ParallelOf(const S: string): Integer;
var
  N: Integer;
begin
  if TryStrToInt(Trim(S), N) and (N >= 1) and (N <= Stage1ParallelMax) then
    Exit(N);
  Result := Stage1ParallelDefault;
  if OnlineCPUs < Result then
    Result := OnlineCPUs;
end;

procedure Drain(var S: TSlot);
var
  Chunk: string;
  N: Integer;
begin
  while S.Proc.Output.NumBytesAvailable > 0 do
  begin
    N := S.Proc.Output.NumBytesAvailable;
    SetLength(Chunk, N);
    N := S.Proc.Output.Read(Chunk[1], N);
    if N <= 0 then
      Break;
    SetLength(Chunk, N);
    S.Buf := S.Buf + Chunk;
  end;
end;

procedure DropEnv(P: TProcess; const Name: string);
var
  i: Integer;
  Prefix: string;
begin
  Prefix := Name + '=';
  i := 0;
  while i < P.Environment.Count do
    if Copy(P.Environment[i], 1, Length(Prefix)) = Prefix then
      P.Environment.Delete(i)
    else
      Inc(i);
end;

{ the environment of the KP (ApplyEnvOverrides) with the JSON variables of this child only. The set job
  writes the semgrep and gitleaks JSON only; a per-file child of a run with a set job defers those two
  (5.36, contract 8). The inherited KP_CODE_REVIEW_SET_SCANNERS never reaches a child. }
procedure SetChildEnv(P: TProcess; const Dir: string; IsSet, Deferred: Boolean);
var
  j: Integer;
begin
  ApplyEnvOverrides(P);
  DropEnv(P, CodeReviewSetEnv);
  for j := 0 to High(JsonVars) do
  begin
    DropEnv(P, JsonVars[j]);
    if IsSet and (j <> 0) and (j <> 4) then
      Continue;
    if Dir <> '' then
      P.Environment.Add(JsonVars[j] + '=' + IncludeTrailingPathDelimiter(Dir) + JsonFiles[j]);
  end;
  if Deferred then
    P.Environment.Add(CodeReviewSetEnv + '=' + CodeReviewSetDeferred);
end;

function ReadRaw(const Path: string): string;
var
  F: TFileStream;
begin
  Result := '';
  if not FileExists(Path) then
    Exit;
  try
    F := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
    try
      SetLength(Result, F.Size);
      if F.Size > 0 then
        F.ReadBuffer(Result[1], F.Size);
    finally
      F.Free;
    end;
  except
    Result := '';
  end;
end;

function RunPool(const Argv0: string; const Paths: array of string; const SetList, SetRoot: string;
  Parallel: Integer; out CrAbs: string; out Results: TStage1JobResults; out FailedIdx: Integer;
  out Cut: Boolean; out ErrMsg: string): Boolean;
var
  Slots: array of TSlot;
  Off, Jobs: Integer;
  Next, Running, i, k: Integer;
  Stop: Boolean;
  ArgSL: TStringList;
  Remaining, Limit: Int64;
  Err: string;

  function JobTarget(j: Integer): string;
  begin
    if (Off = 1) and (j = 0) then
      Result := '--set'
    else
      Result := Paths[j - Off];
  end;

  procedure Finish(var S: TSlot; State: TStage1JobState; Code: Integer);
  var
    j: Integer;

    function AppendBangLines(const Buf: string; const BaseErr: string): string;
    var
      SL: TStringList;
      i, Added: Integer;
      Line: string;
    begin
      Result := BaseErr;
      SL := TStringList.Create;
      try
        SL.Text := Buf;
        Added := 0;
        for i := 0 to SL.Count - 1 do
        begin
          Line := Trim(SL[i]);
          if (Length(Line) > 2) and (Copy(Line, 1, 2) = '[!') and (Pos(Line, Result) = 0) then
          begin
            if Length(Line) > 200 then
              Line := Copy(Line, 1, 200);
            if Result <> '' then
              Result := Result + LineEnding;
            Result := Result + Line;
            Inc(Added);
            if Added >= 10 then
              Break;
          end;
        end;
      finally
        SL.Free;
      end;
    end;

  begin
    j := S.Job;
    if (Off = 1) and (j = 0) then
      Results[j].GitleaksJson := ReadRaw(IncludeTrailingPathDelimiter(S.Dir) + JsonFiles[4]);
    { the run log (5.28) gets a tool line per child, in the order they end }
    NotifyProcessObserver(CrAbs, S.Args, Code, S.T0, S.Spawned, S.Killed);
    Results[j].State := State;
    Results[j].Code := Code;
    Results[j].Output := S.Buf;
    if State = sjOk then
    begin
      Results[j].SemgrepJson := TakeCodeReviewSemgrepJson(S.Dir);
      Results[j].ScannerJson := TakeCodeReviewScannerJson(S.Dir);
    end
    else if (State = sjFailed) and ((FailedIdx < 0) or (j < FailedIdx)) then
    begin
      FailedIdx := j;
      if Code = 124 then
        ErrMsg := FormatKpBinRunFailure(CrName, [JobTarget(j)], 124, 'timeout')
      else
        ErrMsg := AppendBangLines(S.Buf, FormatKpBinRunFailure(CrName, [JobTarget(j)], Code, S.Buf));
    end;
    if S.Dir <> '' then
      RemovePrivateTempDir(S.Dir);
    S.Proc.Free;
    S.Proc := nil;
    S.Dir := '';
    S.Buf := '';
    Dec(Running);
  end;

  procedure Start(var S: TSlot; j: Integer; LimitMs: Int64; ByDeadline: Boolean);
  var
    a: Integer;
  begin
    S.Job := j;
    S.Buf := '';
    S.Dir := '';
    if not MakePrivateTempDir('kp-s1-json', S.Dir, Err) then
      S.Dir := '';
    S.Proc := TProcess.Create(nil);
    S.Proc.Executable := CrAbs;
    ArgSL.Clear;
    if (Off = 1) and (j = 0) and (SetRoot <> '') then
      BuildKpBinArgv(CrName, ['--set', '--root', SetRoot, '--', SetList], ArgSL)
    else if (Off = 1) and (j = 0) then
      BuildKpBinArgv(CrName, ['--set', SetList], ArgSL)
    else
      BuildKpBinArgv(CrName, [Paths[j - Off]], ArgSL);
    SetLength(S.Args, ArgSL.Count);
    for a := 0 to ArgSL.Count - 1 do
    begin
      S.Proc.Parameters.Add(ArgSL[a]);
      S.Args[a] := ArgSL[a];
    end;
    S.Spawned := False;
    S.Killed := False;
    S.Proc.Options := [poUsePipes, poStdErrToOutPut];
    S.Proc.ShowWindow := swoHIDE;
    SetChildEnv(S.Proc, S.Dir, (Off = 1) and (j = 0), (Off = 1) and (j > 0));
    S.T0 := GetTickCount64;
    S.LimitMs := LimitMs;
    S.ByDeadline := ByDeadline;
    Inc(Running);
    try
      S.Proc.Execute;
      S.Spawned := True;
    except
      on E: Exception do
      begin
        S.Buf := E.Message;
        Finish(S, sjFailed, 127);
      end;
    end;
  end;

begin
  Off := 0;
  if SetList <> '' then
    Off := 1;
  Jobs := Length(Paths) + Off;
  Results := nil;
  SetLength(Results, Jobs);
  for i := 0 to High(Results) do
  begin
    Results[i].State := sjNotStarted;
    Results[i].Code := 0;
  end;
  FailedIdx := -1;
  Cut := False;
  ErrMsg := '';
  CrAbs := '';
  if Jobs = 0 then
    Exit(True);
  if not ResolveKpBinPath(CrName, Argv0, CrEnvVar, CrAbs, ErrMsg) or not PathIsAbsolute(CrAbs) then
  begin
    if ErrMsg = '' then
      ErrMsg := 'kp-bin: caminho resolvido não é absoluto: ' + CrAbs;
    CrAbs := '';
    FailedIdx := 0;
    Results[0].State := sjFailed;
    Exit(False);
  end;
  if Parallel < 1 then
    Parallel := 1;
  if Parallel > Jobs then
    Parallel := Jobs;
  SetLength(Slots, Parallel);
  for i := 0 to High(Slots) do
    Slots[i].Proc := nil;
  Next := 0;
  Running := 0;
  Stop := False;
  ArgSL := TStringList.Create;
  try
    repeat
      { start new children while there is room, no failure and time left }
      for i := 0 to High(Slots) do
        if (Slots[i].Proc = nil) and (Next < Jobs) and not Stop and (FailedIdx < 0) then
        begin
          Remaining := PhasedDeadlineRemainingMs;
          if Remaining = 0 then
          begin
            Cut := True;
            Stop := True;
            Break;
          end;
          Limit := Stage1FileTimeoutMs;
          if (Remaining > 0) and (Remaining < Limit) then
            Start(Slots[i], Next, Remaining, True)
          else
            Start(Slots[i], Next, Limit, False);
          Inc(Next);
        end;
      { collect the ones that ended; kill the ones past their limit }
      for i := 0 to High(Slots) do
        if Slots[i].Proc <> nil then
        begin
          Drain(Slots[i]);
          if not Slots[i].Proc.Running then
          begin
            Slots[i].Proc.WaitOnExit;
            Drain(Slots[i]);
            k := Slots[i].Proc.ExitCode;
            if k = 0 then
              Finish(Slots[i], sjOk, 0)
            else
              Finish(Slots[i], sjFailed, k);
          end
          else if Int64(GetTickCount64 - Slots[i].T0) > Slots[i].LimitMs then
          begin
            Slots[i].Killed := True;
            Slots[i].Proc.Terminate(1);
            Slots[i].Proc.WaitOnExit;
            if Slots[i].ByDeadline then
            begin
              Cut := True;
              Stop := True;
              Finish(Slots[i], sjCut, 124);
            end
            else
              Finish(Slots[i], sjFailed, 124);
          end;
        end;
      { the deadline ended: every child in flight is cut }
      if Stop then
        for i := 0 to High(Slots) do
          if Slots[i].Proc <> nil then
          begin
            Slots[i].Killed := True;
            Slots[i].Proc.Terminate(1);
            Slots[i].Proc.WaitOnExit;
            Finish(Slots[i], sjCut, 124);
          end;
      if Running = 0 then
        if Stop or (FailedIdx >= 0) or (Next >= Jobs) then
          Break;
      if Running > 0 then
        Sleep(5);
    until False;
  finally
    for i := 0 to High(Slots) do
      if Slots[i].Proc <> nil then
      begin
        Slots[i].Killed := True;
        Slots[i].Proc.Terminate(1);
        Slots[i].Proc.WaitOnExit;
        Finish(Slots[i], sjCut, 124);
      end;
    ArgSL.Free;
  end;
  Result := FailedIdx < 0;
end;

function RunStage1Pool(const Argv0: string; const Paths: array of string; Parallel: Integer;
  out CrAbs: string; out Results: TStage1JobResults; out FailedIdx: Integer; out Cut: Boolean;
  out ErrMsg: string): Boolean;
begin
  Result := RunPool(Argv0, Paths, '', '', Parallel, CrAbs, Results, FailedIdx, Cut, ErrMsg);
end;

function RunStage1PoolWithSet(const Argv0: string; const Paths: array of string; const SetList, SetRoot: string;
  Parallel: Integer; out CrAbs: string; out Results: TStage1JobResults; out SetRes: TStage1JobResult;
  out FailedIdx: Integer; out SetFailed, Cut: Boolean; out ErrMsg: string): Boolean;
var
  All: TStage1JobResults;
  i: Integer;
begin
  SetRes := Default(TStage1JobResult);
  SetFailed := False;
  if SetList = '' then
    Exit(RunPool(Argv0, Paths, '', '', Parallel, CrAbs, Results, FailedIdx, Cut, ErrMsg));
  Result := RunPool(Argv0, Paths, SetList, SetRoot, Parallel, CrAbs, All, FailedIdx, Cut, ErrMsg);
  SetRes := All[0];
  SetLength(Results, Length(Paths));
  for i := 0 to High(Paths) do
    Results[i] := All[i + 1];
  SetFailed := FailedIdx = 0;
  if FailedIdx > 0 then
    Dec(FailedIdx);
end;

procedure WritePhasedStage1CutRun(const Opt: TPhasedOptions; const MxRun: TPhasedMatrixRun;
  const Unanswered: TUnansweredList; out TextOut: string; var TextErr: string);
var
  Extras: TPhasedReportExtras;
  NoClaims: TClaims;
  NoVerdicts: array of TVerdict;
  NoStr: TStrArr;
begin
  Stage1MarkLlmNotRun;
  NoteBudgetExhausted(nil);
  FreezePhasedElapsed;
  Extras := Default(TPhasedReportExtras);
  { the fields of a stage 2 report, empty, so unanswered[] carries the files not scanned; the LLM state
    is not_run by Stage1MarkLlmNotRun }
  Extras.Stage2Ran := True;
  Extras.Unanswered := Unanswered;
  NoClaims := nil;
  NoVerdicts := nil;
  NoStr := nil;
  RecordPhasedHistory(MxRun.Mode, MxRun.Repo, 'partial', ComputeOutcome('partial', Unanswered, 0, 0, nil,
    Length(MxRun.Isolated)), Extras, TextErr);
  WritePhasedStage2Report(Opt, MxRun, 'partial', 0, 0, 0, 0, 0, NoClaims, NoVerdicts, NoStr, NoStr, Extras,
    TextErr);
  TextOut := MxRun.ReportHeading + LineEnding + LineEnding +
    '- **pass_id:** ' + MxRun.PassID + LineEnding +
    MxRun.SubjectBullet +
    '- **grounding:** ' + MxRun.Grounding + LineEnding + LineEnding +
    ResultMarker + LineEnding + LineEnding +
    '- **status:** partial' + LineEnding +
    '- **stage1:** cortado pelo prazo (KP_REVIEW_PHASED_DEADLINE_S); o estágio 2 não rodou' + LineEnding +
    PhasedRunLines('', Unanswered) + ChronicStdoutLine(Extras) + Stage1OutcomeLine;
end;

end.
