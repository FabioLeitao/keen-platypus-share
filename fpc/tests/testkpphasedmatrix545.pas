unit testkpphasedmatrix545;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedMatrix545 = class(TTestCase)
  published
    procedure TestD54518BatchOnlyOnPerFile;
    procedure TestD54518ToolsMustBeNoneOrRead;
    procedure TestD54517ExecArgvToolsNone;
    procedure TestD54517ParallelSessionOverridesFork;
    procedure TestD54511ComparableBodyIgnoresParallelOnly;
  end;

implementation

uses
  kpphasedclaims, kpphasedmatrix, kpphasedcall, kpphasedrunstate, kpphasedreport;

function JoinArgs(const A: TStrArr): string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(A) do
  begin
    if i > 0 then
      Result := Result + ' ';
    Result := Result + A[i];
  end;
end;

procedure TTestPhasedMatrix545.TestD54518BatchOnlyOnPerFile;
var
  S: TStageList;
  Err: string;
begin
  AssertFalse(ParseStageMatrix('{"stages":[{"id":"v","scope":"per_claim","answer":"verdict","prompt":"p",' +
    '"batch":{"max_bytes":24000,"max_files":8}}]}', S, Err));
  AssertTrue(Pos('batch', Err) > 0);
end;

procedure TTestPhasedMatrix545.TestD54518ToolsMustBeNoneOrRead;
var
  S: TStageList;
  Err: string;
begin
  AssertFalse(ParseStageMatrix('{"stages":[{"id":"c","scope":"per_file","answer":"claims","prompt":"p",' +
    '"tools":"write"}]}', S, Err));
  AssertTrue(ParseStageMatrix('{"stages":[{"id":"c","scope":"per_file","answer":"claims","skill":"code-review",' +
    '"prompt":"p","tools":"none"}]}', S, Err));
  AssertEquals('none', S[0].Tools);
end;

procedure TTestPhasedMatrix545.TestD54517ExecArgvToolsNone;
var
  A: TStrArr;
  Plan: TSessionPlan;
  Joined: string;
begin
  FillChar(Plan, SizeOf(Plan), 0);
  GPhasedStageTools := 'none';
  A := PhasedExecArgs('/tmp/p.txt', '/cwd', '', '', Plan, 2, '');
  Joined := JoinArgs(A);
  AssertTrue(Pos('--enabled-tools skill', Joined) > 0);
  AssertFalse(Pos('read_file', Joined) > 0);
  GPhasedStageTools := '';
  A := PhasedExecArgs('/tmp/p.txt', '/cwd', '', '', Plan, 12, 'read');
  Joined := JoinArgs(A);
  AssertTrue(Pos('read_file,grep,glob,skill', Joined) > 0);
end;

procedure TTestPhasedMatrix545.TestD54517ParallelSessionOverridesFork;
var
  A: TStrArr;
  Plan: TSessionPlan;
  Forced: Boolean;
  SavedP: Integer;
begin
  SavedP := GPhasedParallel;
  GPhasedParallel := 1;
  Plan := PlanSessionForCall('fork', '', 'parent-sess', 'child-sess', Forced);
  AssertFalse(Forced);
  A := PhasedExecArgs('/tmp/p.txt', '/cwd', '', '', Plan, 1, '');
  AssertTrue(Pos('--fork', JoinArgs(A)) > 0);
  GPhasedParallel := 4;
  Plan := PlanSessionForCall('fork', '', 'parent-sess', 'child-sess', Forced);
  AssertTrue(Forced);
  A := PhasedExecArgs('/tmp/p.txt', '/cwd', '', '', Plan, 1, '');
  AssertFalse(Pos('--fork', JoinArgs(A)) > 0);
  AssertTrue(Pos('--init-session-id', JoinArgs(A)) > 0);
  GPhasedParallel := SavedP;
end;

procedure TTestPhasedMatrix545.TestD54511ComparableBodyIgnoresParallelOnly;
const
  Marker = '## Phased result' + LineEnding + '- **status:** ok';
var
  A, B: string;
begin
  A := Marker + LineEnding + '  - paralelo: P=4 (exec; KP_HARNESS_TRANSPORT=acp ignorado)' + LineEnding + '- **transport:** exec' +
    LineEnding;
  B := Marker + LineEnding + '- **transport:** exec' + LineEnding;
  AssertEquals(ComparableBody(A), ComparableBody(B));
  A := Marker + LineEnding + '- **transport:** exec' + LineEnding;
  B := Marker + LineEnding + '- **transport:** acp' + LineEnding;
  AssertFalse(ComparableBody(A) = ComparableBody(B));
end;

initialization

  RegisterTest(TTestPhasedMatrix545);

end.