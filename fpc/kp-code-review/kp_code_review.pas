program kp_code_review;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils, kpcodereview, kpbuildstamp;

var
  Args: array of string;
  i: Integer;
  OutT, ErrT: string;
  Code: Integer;
begin
  KpHaltIfBuildStampRequested;
  SetLength(Args, ParamCount);
  for i := 1 to ParamCount do
    Args[i - 1] := ParamStr(i);
  RunCodeReview(Args, OutT, ErrT, Code);
  Write(StdErr, ErrT);
  Write(OutT);
  Halt(Code);
end.
