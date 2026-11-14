unit testkpphasedreportcomment;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedReportComment = class(TTestCase)
  published
    procedure TestDryRunInlineGolden;
    procedure TestInDiffFalseRefusal;
  end;

implementation

uses
  kpphasedreportcomment, kpcodereviewpr;

function FixturePath(const Name: string): string;
begin
  Result := '..' + DirectorySeparator + 'tests' + DirectorySeparator + 'testdata' + DirectorySeparator + Name;
end;

procedure TTestPhasedReportComment.TestDryRunInlineGolden;
var
  OutT, ErrT: string;
  Code: Integer;
begin
  AssertTrue(RunCodeReviewPRComment(['--from-report', FixturePath('phased_report_pr_comment.json'),
    '--finding', 'claim-1', '--dry-run'], 'kp-code-review-pr-comment', OutT, ErrT, Code));
  AssertEquals(0, Code);
  AssertTrue(Pos('TARGET: databoar/example#1 scan-target.sh:1', OutT) > 0);
  AssertTrue(Pos('KP revisão faseada', OutT) > 0);
  AssertTrue(Pos('deadbeef', OutT) > 0);
end;

procedure TTestPhasedReportComment.TestInDiffFalseRefusal;
var
  OutT, ErrT: string;
  Code: Integer;
begin
  AssertFalse(RunCodeReviewPRComment(['--from-report', FixturePath('phased_report_pr_comment.json'),
    '--finding', 'claim-2'], 'kp-code-review-pr-comment', OutT, ErrT, Code));
  AssertEquals(ExitPRFail, Code);
  AssertTrue(Pos('fora do diff', ErrT) > 0);
  AssertTrue(Pos('--summary', ErrT) > 0);
end;

initialization
  RegisterTest(TTestPhasedReportComment);

end.
