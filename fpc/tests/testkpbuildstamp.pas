unit testkpbuildstamp;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestKpBuildStamp = class(TTestCase)
  published
    procedure TestDefaultLine;
    procedure TestBareVersionWantsStamp;
    procedure TestOperandIsNotTheStamp;
  end;

implementation

uses
  kpbuildstamp;

procedure TTestKpBuildStamp.TestDefaultLine;
begin
  AssertEquals('kp-build unknown dirty=unknown', KpBuildStampLine);
end;

procedure TTestKpBuildStamp.TestBareVersionWantsStamp;
begin
  AssertTrue(KpWantsBuildStamp(['--version']));
  AssertTrue(KpWantsBuildStamp(['--product', 'OpenSSH', '--version']));
end;

procedure TTestKpBuildStamp.TestOperandIsNotTheStamp;
begin
  AssertFalse(KpWantsBuildStamp(['--product', 'OpenSSH', '--version', '9.6p1']));
  AssertFalse(KpWantsBuildStamp(['--version', '9.6p1']));
end;

initialization
  RegisterTest(TTestKpBuildStamp);

end.
