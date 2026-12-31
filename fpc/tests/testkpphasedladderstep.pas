unit testkpphasedladderstep;

{$mode objfpc}{$H+}

{ 5.45 D5.45-9 (primeira fatia): a máquina LadderNext para os portões antes da chamada. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedLadderStep = class(TTestCase)
  protected
    procedure TearDown; override;
  published
    procedure TestEmptyTierListFinishes;
    procedure TestBudgetUnderOneSecondExhausted;
    procedure TestCapCutApplyArmsRetryOnSameTier;
    procedure TestBatchNoClaimsPerFileMeetsContract;
  end;

implementation

uses
  kpcommon, kpphasedclaims, kpphasedrunstate, kpphasedladderstep, kpphasedcall, kpphasedladder, kpphasedbatch;

var
  GLadderStepClockMs: QWord = 0;

function LadderStepClock: QWord;
begin
  Result := GLadderStepClockMs;
end;

procedure TTestPhasedLadderStep.TearDown;
begin
  SetPhasedClock(nil);
  ResetPhasedRunState;
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '');
end;

procedure TTestPhasedLadderStep.TestEmptyTierListFinishes;
var
  Ctx: TLadderContext;
  Cur: TLadderCursor;
  Spec: TLadderCallSpec;
  Log: TStringList;
  Step: TLadderStepKind;
begin
  Log := TStringList.Create;
  try
    Ctx := Default(TLadderContext);
    Ctx.StageLabel := 'test';
    Ctx.Names := nil;
    Ctx.Profiles := nil;
    Ctx.AllowExternal := False;
    Ctx.Prompt := 'ping';
    Ctx.TimeoutS := 60;
    Ctx.Acp := nil;
    Ctx.Log := Log;
    LadderInit(Cur);
    Step := LadderNext(Ctx, Cur, Spec);
    AssertEquals('done on empty ladder', Ord(lsDone), Ord(Step));
  finally
    Log.Free;
  end;
end;

procedure TTestPhasedLadderStep.TestBudgetUnderOneSecondExhausted;
var
  Ctx: TLadderContext;
  Cur: TLadderCursor;
  Spec: TLadderCallSpec;
  Log: TStringList;
  Step: TLadderStepKind;
  Names: TStrArr;
begin
  Log := TStringList.Create;
  try
    SetLength(Names, 1);
    Names[0] := 'p1';
    GLadderStepClockMs := 0;
    SetPhasedClock(@LadderStepClock);
    SetPhasedBudgetMs(100);
    GLadderStepClockMs := 95;
    Ctx := Default(TLadderContext);
    Ctx.StageLabel := 'test';
    Ctx.Names := Names;
    Ctx.Profiles := nil;
    Ctx.AllowExternal := True;
    Ctx.Prompt := 'ping';
    Ctx.TimeoutS := 120;
    Ctx.Acp := nil;
    Ctx.Log := Log;
    LadderInit(Cur);
    Step := LadderNext(Ctx, Cur, Spec);
    AssertEquals('budget exhausted', Ord(lsExhausted), Ord(Step));
    AssertTrue(Cur.BudgetStop);
  finally
    Log.Free;
  end;
end;

procedure TTestPhasedLadderStep.TestCapCutApplyArmsRetryOnSameTier;
var
  Ctx: TLadderContext;
  Cur: TLadderCursor;
  Spec: TLadderCallSpec;
  Res: TCallResult;
  Log: TStringList;
  Step: TLadderStepKind;
  Names: TStrArr;
  StopOk, StopRun: Boolean;
  FE: Integer;
  TierAtCall: Integer;
  SavedRedact: string;
begin
  Log := TStringList.Create;
  try
    SavedRedact := GRedactBin;
    GRedactBin := '/bin/cat';
    SetLength(Names, 1);
    Names[0] := 'ext1';
    Ctx := Default(TLadderContext);
    Ctx.StageLabel := 'test';
    Ctx.Names := Names;
    Ctx.Profiles := nil;
    Ctx.AllowExternal := True;
    Ctx.Prompt := 'ping';
    Ctx.TimeoutS := 900;
    Ctx.Acp := nil;
    Ctx.Log := Log;
    GLadderStepClockMs := 0;
    SetPhasedClock(@LadderStepClock);
    SetPhasedBudgetMs(240000);
    LadderInit(Cur);
    Cur.TierIx := 0;
    FillChar(Spec, SizeOf(Spec), 0);
    Spec.TierIx := 0;
    Spec.Shown := 'ext1';
    Spec.ProfileName := 'ext1';
    Spec.CallTimeout := 60;
    Spec.CapS := 60;
    Spec.CapBound := True;
    TierAtCall := Cur.TierIx;
    Res.Ok := False;
    Res.ErrMsg := 'timeout';
    Res.Code := 1;
    Res.Secs := 60;
    FE := 0;
    LadderApply(Ctx, Cur, Spec, Res, lakAny, FE, '', StopOk, StopRun);
    AssertTrue(Cur.RetryNow);
    AssertTrue(Cur.AlreadyRetried);
    Step := LadderNext(Ctx, Cur, Spec);
    AssertEquals('retry is a call', Ord(lsCall), Ord(Step));
    AssertEquals('same tier on retry', TierAtCall, Cur.TierIx);
    AssertTrue(Spec.IsRetry);
    GRedactBin := SavedRedact;
  finally
    Log.Free;
  end;
end;

{ contract 12 (desenho 5.45 l.181-187, D5.45-4/5): a batch answered only with NO_CLAIMS|<file> lines meets the
  answer contract of both ladder gates; the per-file coverage decides the rest. A bare NO_CLAIMS still passes
  the gate (one-file batch), but in a batch of more than one file it answers no file. }
procedure TTestPhasedLadderStep.TestBatchNoClaimsPerFileMeetsContract;
const
  OnlyFiles = 'NO_CLAIMS|src/a.sh' + LineEnding + 'NO_CLAIMS|src/b.sh';
  Mixed = 'CLAIM|src/a.sh:1|HIGH|off by one' + LineEnding + 'NO_CLAIMS|src/b.sh';
var
  Why: string;
  Dropped: Integer;
begin
  { only per-file lines }
  AssertTrue('step gate, only NO_CLAIMS|<file>', LadderAnswerMeetsContract(lakClaims, OnlyFiles, Why, Dropped));
  AssertTrue('ladder gate, only NO_CLAIMS|<file>', AnswerMeetsContract(laClaims, OnlyFiles, Why, Dropped));
  AssertTrue('a.sh answered', BatchFileAnswered(OnlyFiles, 'src/a.sh', True));
  AssertTrue('b.sh answered', BatchFileAnswered(OnlyFiles, 'src/b.sh', True));
  AssertFalse('c.sh omitted', BatchFileAnswered(OnlyFiles, 'src/c.sh', True));
  { a claim and a per-file line }
  AssertTrue('step gate, mixed', LadderAnswerMeetsContract(lakClaims, Mixed, Why, Dropped));
  AssertTrue('ladder gate, mixed', AnswerMeetsContract(laClaims, Mixed, Why, Dropped));
  AssertTrue('mixed a.sh answered', BatchFileAnswered(Mixed, 'src/a.sh', True));
  AssertTrue('mixed b.sh answered', BatchFileAnswered(Mixed, 'src/b.sh', True));
  { bare NO_CLAIMS: the gate passes, but in a batch of more than one file no file is answered }
  AssertTrue('step gate, bare NO_CLAIMS', LadderAnswerMeetsContract(lakClaims, 'NO_CLAIMS', Why, Dropped));
  AssertFalse('bare NO_CLAIMS answers no file of a multi-file batch', BatchFileAnswered('NO_CLAIMS', 'src/a.sh', True));
  AssertTrue('bare NO_CLAIMS answers a one-file batch', BatchFileAnswered('NO_CLAIMS', 'src/a.sh', False));
  { an empty path is not a per-file line }
  AssertFalse('step gate, NO_CLAIMS| with no path', LadderAnswerMeetsContract(lakClaims, 'NO_CLAIMS|', Why, Dropped));
  AssertFalse('ladder gate, NO_CLAIMS| with no path', AnswerMeetsContract(laClaims, 'NO_CLAIMS|', Why, Dropped));
end;

initialization

  RegisterTest(TTestPhasedLadderStep);

end.