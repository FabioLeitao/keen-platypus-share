unit testkpreview;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestKpReview = class(TTestCase)
  published
    procedure TestHelp;
    procedure TestMissingTarget;
    procedure TestPrRequiresRepo;
    procedure TestPathPromptContainsScanner;
    procedure TestReviewAnswerSane;
  end;

implementation

uses
  kpreview;

procedure TTestKpReview.TestHelp;
var
  Opt: TReviewOptions;
begin
  Opt := ParseReviewArgs(['--help']);
  AssertTrue(Opt.Help);
  AssertTrue(Pos('kp-review', ReviewUsage) > 0);
end;

procedure TTestKpReview.TestMissingTarget;
var
  OutT, ErrT: string;
  Code: Integer;
begin
  AssertFalse(RunReview([], ParamStr(0), OutT, ErrT, Code));
  AssertEquals(ExitReviewUsage, Code);
  AssertTrue(Pos('informe um path', ErrT) > 0);
end;

procedure TTestKpReview.TestPrRequiresRepo;
var
  OutT, ErrT: string;
  Code: Integer;
begin
  AssertFalse(RunReview(['--pr', '12'], ParamStr(0), OutT, ErrT, Code));
  AssertEquals(ExitReviewUsage, Code);
  AssertTrue(Pos('--pr exige --repo', ErrT) > 0);
end;

procedure TTestKpReview.TestPathPromptContainsScanner;
var
  P: string;
begin
  P := BuildPathPrompt('foo.py', 'ruff: ok');
  AssertTrue(Pos('/code-review foo.py', P) > 0);
  AssertTrue(Pos('ruff: ok', P) > 0);
end;

procedure TTestKpReview.TestReviewAnswerSane;
var
  Reason: string;
  Repeated, RandomTok: string;
  i: Integer;
begin
  AssertFalse(ReviewAnswerSane('', 'a.py', Reason));
  AssertEquals('empty', Reason);
  AssertFalse(ReviewAnswerSane('   ', 'a.py', Reason));
  AssertEquals('empty', Reason);
  Repeated := '';
  for i := 1 to 12 do
    Repeated := Repeated + 'THOUGHT ';
  AssertFalse(ReviewAnswerSane(Repeated, 'a.py', Reason));
  AssertEquals('markers', Reason);
  AssertFalse(ReviewAnswerSane('``` ``` ``` ```', 'a.py', Reason));
  AssertEquals('markers', Reason);
  Repeated := '';
  for i := 1 to 10 do
    Repeated := Repeated + 'token' + IntToStr(i mod 2) + ' ';
  AssertFalse(ReviewAnswerSane(Repeated, 'a.py', Reason));
  AssertEquals('low_unique_ratio', Reason);
  RandomTok := 'alpha bravo charlie delta echo foxtrot golf hotel';
  AssertFalse(ReviewAnswerSane(RandomTok, 'core/licensing/__init__.py', Reason));
  AssertEquals('no_target_ref', Reason);
  AssertTrue(ReviewAnswerSane('sem achados', 'core/licensing/__init__.py', Reason));
  AssertTrue(ReviewAnswerSane('Sem achados.', 'core/licensing/__init__.py', Reason));
  AssertTrue(ReviewAnswerSane('__init__.py keeps the package marker', 'core/licensing/__init__.py', Reason));
end;

initialization
  RegisterTest(TTestKpReview);
end.
