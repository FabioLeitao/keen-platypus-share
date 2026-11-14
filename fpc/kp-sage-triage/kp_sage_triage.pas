program kp_sage_triage;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils, Classes, kpsagetriage, kpbuildstamp;

var
  Args: array of string;
  i, N: Integer;
  Raw: string;
  Buf: array[1..4096] of Char;
  OutT, ErrT: string;
  Code: Integer;
  HS: THandleStream;
begin
  KpHaltIfBuildStampRequested;
  SetLength(Args, ParamCount);
  for i := 1 to ParamCount do
    Args[i - 1] := ParamStr(i);
  Raw := '';
  HS := THandleStream.Create(StdInputHandle);
  try
    repeat
      N := HS.Read(Buf, SizeOf(Buf));
      if N > 0 then
        Raw := Raw + Copy(Buf, 1, N);
    until N = 0;
  finally
    HS.Free;
  end;
  RunSageTriage(Args, Raw, ParamStr(0), OutT, ErrT, Code);
  Write(StdErr, ErrT);
  Write(OutT);
  Halt(Code);
end.
