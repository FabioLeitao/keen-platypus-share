unit testkpphasedapply;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedApply = class(TTestCase)
  published
    procedure TestSortClaimsBySeverity;
    procedure TestStage2MergeDeduplicates;
    procedure TestAddUnansweredDefaultReason;
  end;

implementation

uses
  kpphasedapply, kpphasedclaims, kpphasedreport, kpphasedrunstate;

procedure TTestPhasedApply.TestSortClaimsBySeverity;
var
  All: TClaims;
begin
  SetLength(All, 3);
  All[0].Severity := 'LOW';
  All[1].Severity := 'CRITICAL';
  All[2].Severity := 'MEDIUM';
  ApplySortClaimsBySeverity(All);
  AssertEquals('CRITICAL', All[0].Severity);
  AssertEquals('MEDIUM', All[1].Severity);
  AssertEquals('LOW', All[2].Severity);
end;

procedure TTestPhasedApply.TestStage2MergeDeduplicates;
var
  All, Claims: TClaims;
  Extras: TPhasedReportExtras;
  Excess: TClaims;
  C: TClaim;
begin
  All := nil;
  C.Loc := 'a.py:1';
  C.Severity := 'HIGH';
  C.Text := 'x';
  SetLength(Claims, 2);
  Claims[0] := C;
  Claims[1] := C;
  Excess := nil;
  ApplyStage2Claims(All, Extras, Claims, Excess, 0, 'candidates', 'a.py', 'p1');
  AssertEquals(1, Length(All));
end;

procedure TTestPhasedApply.TestAddUnansweredDefaultReason;
var
  U: TUnansweredList;
begin
  SetLength(U, 0);
  ApplyAddUnanswered(U, 'candidates', 'foo.py', '');
  AssertEquals('harness_error', U[0].Reason);
end;

initialization

  RegisterTest(TTestPhasedApply);

end.