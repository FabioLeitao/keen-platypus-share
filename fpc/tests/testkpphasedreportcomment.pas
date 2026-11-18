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
    procedure TestD544CommentFromValidReportIsUtf8;
  end;

implementation

uses
  kpphasedreportcomment, kpcodereviewpr, kptesttmp, kptestutf8;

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

{ D5.4-4 (keen-platypus#464): a valid report with accents and a 4-byte character gives UTF-8 comments
  with the exact texts, whether the report escapes them (\u, what the KP writes) or carries raw UTF-8. }
procedure TTestPhasedReportComment.TestD544CommentFromValidReportIsUtf8;
const
  Claim = 'n'#$C3#$A3'o '#$C3#$A9' '#$F0#$9F#$98#$80;
  Evidence = 'acentua'#$C3#$A7#$C3#$A3'o';
  Head = '{"schema_version":"1.0","pass_id":"p","repo":"databoar/example","pr":"1","base_ref":null,' +
    '"head_sha":"deadbeefdeadbeefdeadbeefdeadbeefdeadbeef","status":"ok","counters":{"files_reviewed":1,' +
    '"claims":1,"confirmed":1,"refuted":0,"unverified":0,"skipped_by_cap":0},"tiers_used":["validate"],' +
    '"isolated_files":[],"claims":[{"id":"claim-1","severity":"HIGH","file":"a.go","line":"3","in_diff":true,' +
    '"verdict":"confirmed","claim":"';
  Mid = '","evidence":"';
  Tail = '","refutation":"","tier":"validate","profile":"p"}]}';
var
  Variant: Integer;
  Path, Body, Err, Summary, Inline: string;
  F: TFileStream;
  Doc: TPhasedReportDoc;
begin
  for Variant := 0 to 1 do
  begin
    if Variant = 0 then
      Body := Head + 'n\u00e3o \u00e9 \ud83d\ude00' + Mid + 'acentua\u00e7\u00e3o' + Tail
    else
      Body := Head + Claim + Mid + Evidence + Tail;
    Path := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-utf8-comment-' + IntToStr(GetProcessID) + '.json';
    try
      F := TFileStream.Create(Path, fmCreate);
      try
        F.WriteBuffer(Body[1], Length(Body));
      finally
        F.Free;
      end;
      AssertTrue(LoadPhasedReportDoc(Path, Doc, Err));
    finally
      RemoveTestTree(Path);
    end;
    Summary := BuildPhasedSummaryComment(Doc);
    Inline := BuildPhasedInlineComment(Doc, 0);
    AssertTrue('resumo em UTF-8 válido', IsValidUtf8(Summary));
    AssertTrue('inline em UTF-8 válido', IsValidUtf8(Inline));
    AssertTrue('resumo com o texto exato da alegação', Pos(Claim, Summary) > 0);
    AssertTrue('inline com o texto exato da alegação', Pos(Claim, Inline) > 0);
    AssertTrue('inline com o texto exato da evidência', Pos(Evidence, Inline) > 0);
  end;
end;

initialization
  RegisterTest(TTestPhasedReportComment);

end.
