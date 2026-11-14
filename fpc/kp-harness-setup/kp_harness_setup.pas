program kp_harness_setup;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils, kpharness, kpcommon, kpbuildstamp;

var
  Opt: THarnessOptions;
  Args: array of string;
  i: Integer;
  OutT, ErrT: string;
  Code: Integer;
begin
  KpHaltIfBuildStampRequested;
  SetLength(Args, ParamCount);
  for i := 1 to ParamCount do
    Args[i - 1] := ParamStr(i);
  Opt := ParseHarnessArgs(Args);
  if not RunHarness(ResolveRepoRoot(ParamStr(0)), Opt, OutT, ErrT, Code) then
  begin
    Write(ErrT);
    Write(OutT);
    Halt(Code);
  end;
  Write(ErrT);
  Write(OutT);
  Halt(Code);
end.
