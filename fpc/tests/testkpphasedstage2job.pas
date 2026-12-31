unit testkpphasedstage2job;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedStage2Job = class(TTestCase)
  published
    procedure TestApplyBatchNoClaimsSingleFile;
    procedure TestD5456ClaimOutsideLoteIsDropped;
  end;

implementation

uses
  kpphasedclaims, kpphaseddiff, kpphasedmatrix, kpphasedbatch, kpphasedapply, kpphasedcall, kpphasedstage2job,
  kpphasedreport, kpphasedrunstate;

procedure TTestPhasedStage2Job.TestApplyBatchNoClaimsSingleFile;
var
  St: TStage;
  Job: TStage2LlmJob;
  Diffs: TFileDiffs;
  All: TClaims;
  Extras: TPhasedReportExtras;
  Unanswered: TUnansweredList;
  Log: TStringList;
  Res: TCallResult;
  OkCalls, FailCalls, ConsentDenied, LogShown: Integer;
  UsageCalls, SumPrompt, SumCached, SumComp: Integer;
  FileSess: TStrArr;
begin
  SetLength(Diffs, 1);
  Diffs[0].Name := 'a.py';
  Diffs[0].Text := 'diff';
  SetLength(Job.SubIdx, 1);
  Job.SubIdx[0] := 0;
  Job.BatchNo := 1;
  Job.BatchCount := 1;
  St := Default(TStage);
  St.Id := 'candidates';
  SetLength(All, 0);
  Extras.Stage2Ran := True;
  Extras.Skipped := nil;
  Extras.Capped := nil;
  Extras.Opinions := nil;
  Extras.ClaimQs := nil;
  SetLength(Unanswered, 0);
  SetLength(FileSess, 1);
  Log := TStringList.Create;
  try
    Res.Ok := True;
    Res.Text := 'NO_CLAIMS';
    Res.UsageKnown := False;
    OkCalls := 0;
    FailCalls := 0;
    ConsentDenied := 0;
    LogShown := 0;
    UsageCalls := 0;
    SumPrompt := 0;
    SumCached := 0;
    SumComp := 0;
    ApplyStage2BatchLadderOutcome(St, Job, Diffs, 12, 'candidates lote 1/1', 'a.py', 'p1', True, Res, FileSess, All,
      Extras, Unanswered, OkCalls, FailCalls, ConsentDenied, Log, LogShown, UsageCalls, SumPrompt, SumCached, SumComp,
      nil, '');
    AssertEquals(1, OkCalls);
    AssertEquals(0, Length(All));
    AssertEquals(0, Length(Unanswered));
  finally
    Log.Free;
  end;
end;

{ D5.45-6 (the three parts): a CLAIM| for a file outside the batch and a claim without Loc are dropped, counted and
  logged as "fora do lote"; neither is applied to any file of the batch; a NO_CLAIMS|<file outside> answers no file.
  The per-answer excess of the last file is never re-applied by a dropped claim. }
procedure TTestPhasedStage2Job.TestD5456ClaimOutsideLoteIsDropped;
var
  St: TStage;
  Job: TStage2LlmJob;
  Diffs: TFileDiffs;
  All: TClaims;
  Extras: TPhasedReportExtras;
  Unanswered: TUnansweredList;
  Log: TStringList;
  Res: TCallResult;
  OkCalls, FailCalls, ConsentDenied, LogShown: Integer;
  UsageCalls, SumPrompt, SumCached, SumComp: Integer;
  FileSess: TStrArr;
  k: Integer;
begin
  SetLength(Diffs, 3);
  Diffs[0].Name := 'in.py';
  Diffs[0].Text := 'diff';
  Diffs[1].Name := 'in2.py';
  Diffs[1].Text := 'diff';
  Diffs[2].Name := 'out.py';
  Diffs[2].Text := 'diff';
  SetLength(Job.SubIdx, 2);
  Job.SubIdx[0] := 0;
  Job.SubIdx[1] := 1;
  Job.BatchNo := 1;
  Job.BatchCount := 2;
  St := Default(TStage);
  St.Id := 'candidates';
  SetLength(All, 0);
  Extras.Stage2Ran := True;
  Extras.Skipped := nil;
  Extras.Capped := nil;
  Extras.Opinions := nil;
  Extras.ClaimQs := nil;
  SetLength(Unanswered, 0);
  SetLength(FileSess, 3);
  Log := TStringList.Create;
  try
    Res.Ok := True;
    { a per-answer cap of 3 keeps out.py:2, in.py:1 and in2.py:1; in2.py:2 is the excess of the last file of
      the loop, the FileExcess that a dropped claim used to re-apply. The claim without Loc comes before the cap
      is full: the parser only counts a bad line while the answer is under the cap. }
    Res.Text := 'CLAIM|out.py:2|MEDIUM|fora' + LineEnding + 'CLAIM||LOW|sem loc' + LineEnding +
      'CLAIM|in.py:1|HIGH|ok' + LineEnding + 'CLAIM|in2.py:1|LOW|um' + LineEnding + 'CLAIM|in2.py:2|LOW|dois' +
      LineEnding + 'NO_CLAIMS|out.py';
    Res.UsageKnown := False;
    OkCalls := 0;
    FailCalls := 0;
    ConsentDenied := 0;
    LogShown := 0;
    UsageCalls := 0;
    SumPrompt := 0;
    SumCached := 0;
    SumComp := 0;
    ApplyStage2BatchLadderOutcome(St, Job, Diffs, 3, 'candidates lote 1/2', 'in.py in2.py', 'p1', True, Res,
      FileSess, All, Extras, Unanswered, OkCalls, FailCalls, ConsentDenied, Log, LogShown, UsageCalls, SumPrompt,
      SumCached, SumComp, nil, '');
    for k := 0 to High(All) do
    begin
      AssertTrue('a claim outside the batch is never applied: ' + All[k].Loc, ClaimFileOf(All[k].Loc) <> 'out.py');
      AssertTrue('a claim without Loc is never applied', All[k].Loc <> '');
      AssertTrue('the out-of-batch text is applied to no file', Pos('fora', All[k].Text) = 0);
    end;
    AssertTrue('log says fora do lote with the 2 dropped claims + the NO_CLAIMS line: ' + Log.Text,
      Pos('3 linha(s) descartada(s) (fora do lote)', Log.Text) > 0);
    AssertEquals('in2.py excess is capped once, never re-applied by the dropped claim', 1, Length(Extras.Capped));
    AssertEquals('both files of the batch are answered', 0, Length(Unanswered));
  finally
    Log.Free;
  end;
end;

initialization
  RegisterTest(TTestPhasedStage2Job);
end.