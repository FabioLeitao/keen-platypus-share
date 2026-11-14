unit testkpvalidate;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestKpValidate = class(TTestCase)
  published
    procedure TestHelp;
    procedure TestMissingTarget;
    procedure TestModelFlagBound;
    procedure TestPromptContainsRecon;
  end;

implementation

uses
  kpvalidate;

procedure TTestKpValidate.TestHelp;
var
  Opt: TValidateOptions;
begin
  Opt := ParseValidateArgs(['--help']);
  AssertTrue(Opt.Help);
  AssertTrue(Pos('kp-validate', ValidateUsage) > 0);
end;

procedure TTestKpValidate.TestMissingTarget;
var
  OutT, ErrT: string;
  Code: Integer;
begin
  AssertFalse(RunValidate([], ParamStr(0), OutT, ErrT, Code));
  AssertEquals(ExitValidateFail, Code);
  AssertTrue(Pos('uso: kp-validate', ErrT) > 0);
end;

procedure TTestKpValidate.TestModelFlagBound;
var
  Opt: TValidateOptions;
begin
  Opt := ParseValidateArgs(['lab.example', '--model']);
  AssertTrue(Opt.UsageError);
  Opt := ParseValidateArgs(['lab.example', '--model', 'lfm']);
  AssertEquals('lfm', Opt.Model);
  AssertEquals('lab.example', Opt.Target);
end;

procedure TTestKpValidate.TestPromptContainsRecon;
var
  P: string;
begin
  P := BuildValidatePrompt('lab.example', '22/tcp open ssh');
  AssertTrue(Pos('lab.example', P) > 0);
  AssertTrue(Pos('22/tcp open ssh', P) > 0);
end;

initialization
  RegisterTest(TTestKpValidate);
end.
