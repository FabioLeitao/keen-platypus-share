program kp_passive_recon;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils, kppassiverecon, kpbuildstamp;

var
  Opt: TPassiveOptions;
  Args: array of string;
  i: Integer;
  OutT, ErrT: string;
  Code: Integer;
begin
  KpHaltIfBuildStampRequested;
  SetLength(Args, ParamCount);
  for i := 1 to ParamCount do
    Args[i - 1] := ParamStr(i);
  Opt := ParsePassiveArgs(Args);
  RunPassiveRecon(Opt, OutT, ErrT, Code);
  Write(StdErr, ErrT);
  Write(OutT);
  Halt(Code);
end.
