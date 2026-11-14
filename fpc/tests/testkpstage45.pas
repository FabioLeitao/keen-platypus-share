unit testkpstage45;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestStage45 = class(TTestCase)
  published
    procedure TestUnknownOptionExit2;
    procedure TestMissingFindingsExit2;
  end;

implementation

uses
  kpstage45, kpcommon;

procedure TTestStage45.TestUnknownOptionExit2;
var
  Opt: TStage45Options;
  OutT, ErrT: string;
  Code: Integer;
begin
  Opt := ParseStage45Args(['--nope']);
  AssertTrue(Opt.UsageError);
  AssertFalse(RunStage45('.', Opt, OutT, ErrT, Code));
  AssertEquals(ExitStage45Usage, Code);
end;

procedure TTestStage45.TestMissingFindingsExit2;
var
  Opt: TStage45Options;
  OutT, ErrT: string;
  Code: Integer;
begin
  Opt := ParseStage45Args(['--findings', '/no/such/stage4.json']);
  AssertFalse(RunStage45('.', Opt, OutT, ErrT, Code));
  AssertEquals(ExitStage45Usage, Code);
  AssertTrue(Pos('--findings', ErrT) > 0);
end;

initialization
  RegisterTest(TTestStage45);
end.
