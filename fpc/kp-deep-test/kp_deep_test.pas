program kp_deep_test;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils, kpdeeptest, kpcommon, kpbuildstamp;

var
  Opt: TDeepTestOptions;
  Args: array of string;
  i: Integer;
  OutT, ErrT: string;
  Code: Integer;
  Home: string;
begin
  KpHaltIfBuildStampRequested;
  SetLength(Args, ParamCount);
  for i := 1 to ParamCount do
    Args[i - 1] := ParamStr(i);
  Opt := ParseDeepTestArgs(Args);
  Home := KpGetenv('HOME');
  if Home = '' then
    Home := KpGetenv('USERPROFILE');
  RunDeepTest(Opt, Home, ParamStr(0), OutT, ErrT, Code);
  Write(StdErr, ErrT);
  Write(OutT);
  Halt(Code);
end.
