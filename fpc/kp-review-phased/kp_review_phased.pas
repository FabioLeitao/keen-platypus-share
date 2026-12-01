program kp_review_phased;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils, kpreviewphased, kpphasedstage1, kpbuildstamp;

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
  { 5.36 contract 0: the stage 1 block goes to stdout as soon as stage 1 ends }
  SetPhasedStdoutStreaming(True);
  RunPhased(Args, ParamStr(0), OutT, ErrT, Code);
  Write(StdErr, ErrT);
  Flush(StdErr);
  Write(Copy(OutT, PhasedStdoutFlushed + 1, MaxInt));
  Flush(Output);
  Halt(Code);
end.
