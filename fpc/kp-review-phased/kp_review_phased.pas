program kp_review_phased;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils, kpreviewphased, kpbuildstamp;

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
  RunPhased(Args, ParamStr(0), OutT, ErrT, Code);
  Write(StdErr, ErrT);
  Flush(StdErr);
  Write(OutT);
  Flush(Output);
  Halt(Code);
end.
