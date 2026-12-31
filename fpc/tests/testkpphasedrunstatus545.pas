unit testkpphasedrunstatus545;

{$mode objfpc}{$H+}

{ 5.45 (docs/desenho/5.45.md, revisão de 03/dez, 2ª), D5.45-33: contract 12, a file of stage 2 left out of the
  answer of its batch never leaves the status of the run ok. The batch job counts it apart
  (Extras.Stage2Omitted); OkCalls, FailCalls and ConsentDenied (the tier line, the breaker and calls[]) do not
  change. The status is the pure function PhasedRunStatus. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedRunStatus545 = class(TTestCase)
  published
    procedure TestD54533BatchAnsweredOnlyForAIsPartial;
    procedure TestD54533BareNoClaimsInBatchOfThreeIsPartial;
    procedure TestD54533BatchCoveringAllFilesIsOk;
    procedure TestD54533BareNoClaimsInBatchOfOneIsOk;
    procedure TestD54533FailedCallDoesNotCountAsOmitted;
    procedure TestD54533StatusOrderIsUnchanged;
  end;

implementation

uses
  kpphasedclaims, kpphaseddiff, kpphasedmatrix, kpphasedbatch, kpphasedapply, kpphasedcall, kpphasedstage2job,
  kpphasedreport, kpphasedrunstate, kpphasedrunstatus;

type
  TJobRun = record
    Unanswered: TUnansweredList;
    Extras: TPhasedReportExtras;
    OkCalls, FailCalls, ConsentDenied: Integer;
  end;

{ one batch job over Files (all in the batch), answered with Answer; LadderOk False is a failed call }
function RunBatchJob(const Files: array of string; const Answer: string; LadderOk: Boolean): TJobRun;
var
  St: TStage;
  Job: TStage2LlmJob;
  Diffs: TFileDiffs;
  All: TClaims;
  Log: TStringList;
  Res: TCallResult;
  LogShown, UsageCalls, SumPrompt, SumCached, SumComp, i: Integer;
  FileSess: TStrArr;
begin
  Result := Default(TJobRun);
  SetLength(Diffs, Length(Files));
  Job := Default(TStage2LlmJob);
  SetLength(Job.SubIdx, Length(Files));
  for i := 0 to High(Files) do
  begin
    Diffs[i].Name := Files[i];
    Diffs[i].Text := 'diff';
    Job.SubIdx[i] := i;
  end;
  Job.BatchNo := 1;
  Job.BatchCount := 1;
  St := Default(TStage);
  St.Id := 'candidates';
  All := nil;
  SetLength(FileSess, Length(Files));
  Res := Default(TCallResult);
  Res.Ok := LadderOk;
  Res.Text := Answer;
  if not LadderOk then
    Res.Reason := 'harness_error';
  LogShown := 0;
  UsageCalls := 0;
  SumPrompt := 0;
  SumCached := 0;
  SumComp := 0;
  Log := TStringList.Create;
  try
    ApplyStage2BatchLadderOutcome(St, Job, Diffs, 12, 'candidates lote 1/1', 'files', 'p1', LadderOk, Res, FileSess,
      All, Result.Extras, Result.Unanswered, Result.OkCalls, Result.FailCalls, Result.ConsentDenied, Log, LogShown,
      UsageCalls, SumPrompt, SumCached, SumComp, nil, '');
  finally
    Log.Free;
  end;
end;

function StatusOf(const R: TJobRun): string;
begin
  Result := PhasedRunStatus(R.OkCalls, R.FailCalls, R.ConsentDenied, R.Extras.Stage2Omitted);
end;

function UnansweredTargets(const U: TUnansweredList): string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(U) do
    Result := Result + U[i].Target + '=' + U[i].Reason + ';';
end;

procedure TTestPhasedRunStatus545.TestD54533BatchAnsweredOnlyForAIsPartial;
var
  R: TJobRun;
begin
  R := RunBatchJob(['A', 'B', 'C'], 'CLAIM|A:1|MEDIUM|a real finding', True);
  AssertEquals('B and C unanswered with format_error', 'B=format_error;C=format_error;',
    UnansweredTargets(R.Unanswered));
  AssertEquals('the call answered', 1, R.OkCalls);
  AssertEquals('an omitted file is not a failed call', 0, R.FailCalls);
  AssertEquals(0, R.ConsentDenied);
  AssertEquals('the omitted files are counted apart', 2, R.Extras.Stage2Omitted);
  AssertEquals('partial', StatusOf(R));
end;

procedure TTestPhasedRunStatus545.TestD54533BareNoClaimsInBatchOfThreeIsPartial;
var
  R: TJobRun;
begin
  R := RunBatchJob(['A', 'B', 'C'], 'NO_CLAIMS', True);
  AssertEquals('A=format_error;B=format_error;C=format_error;', UnansweredTargets(R.Unanswered));
  AssertEquals(1, R.OkCalls);
  AssertEquals(0, R.FailCalls);
  AssertEquals(3, R.Extras.Stage2Omitted);
  AssertEquals('partial', StatusOf(R));
end;

procedure TTestPhasedRunStatus545.TestD54533BatchCoveringAllFilesIsOk;
var
  R: TJobRun;
begin
  R := RunBatchJob(['A', 'B', 'C'], 'NO_CLAIMS|A' + LineEnding + 'NO_CLAIMS|B' + LineEnding +
    'CLAIM|C:2|LOW|a finding', True);
  AssertEquals('', UnansweredTargets(R.Unanswered));
  AssertEquals(1, R.OkCalls);
  AssertEquals(0, R.FailCalls);
  AssertEquals(0, R.Extras.Stage2Omitted);
  AssertEquals('ok', StatusOf(R));
end;

procedure TTestPhasedRunStatus545.TestD54533BareNoClaimsInBatchOfOneIsOk;
var
  R: TJobRun;
begin
  R := RunBatchJob(['A'], 'NO_CLAIMS', True);
  AssertEquals('', UnansweredTargets(R.Unanswered));
  AssertEquals(1, R.OkCalls);
  AssertEquals(0, R.Extras.Stage2Omitted);
  AssertEquals('ok', StatusOf(R));
end;

{ a failed call leaves its files unanswered through FailCalls, as before 5.45, never through the omitted counter }
procedure TTestPhasedRunStatus545.TestD54533FailedCallDoesNotCountAsOmitted;
var
  R: TJobRun;
begin
  R := RunBatchJob(['A', 'B', 'C'], '', False);
  AssertEquals(0, R.OkCalls);
  AssertEquals(1, R.FailCalls);
  AssertEquals(0, R.Extras.Stage2Omitted);
  AssertEquals(3, Length(R.Unanswered));
end;

procedure TTestPhasedRunStatus545.TestD54533StatusOrderIsUnchanged;
begin
  AssertEquals('external_not_authorized', PhasedRunStatus(0, 2, 2, 0));
  AssertEquals('failed', PhasedRunStatus(0, 2, 1, 0));
  AssertEquals('failed wins over omitted', 'failed', PhasedRunStatus(0, 1, 0, 3));
  AssertEquals('partial', PhasedRunStatus(3, 1, 0, 0));
  AssertEquals('partial', PhasedRunStatus(3, 0, 0, 1));
  AssertEquals('nothing_reviewed', PhasedRunStatus(0, 0, 0, 0));
  AssertEquals('ok', PhasedRunStatus(3, 0, 0, 0));
end;

initialization
  RegisterTest(TTestPhasedRunStatus545);
end.
