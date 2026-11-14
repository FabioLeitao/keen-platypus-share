program kp_recon_export;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils, kpreconexport, kpbuildstamp;

function ReadAllStdin: string;
var
  C: Char;
begin
  Result := '';
  while not EOF do
  begin
    Read(C);
    Result := Result + C;
  end;
end;

var
  Args: array of string;
  i: Integer;
  OutT, ErrT, StdInText: string;
  Code: Integer;
  Opt: TReconExportOptions;
begin
  KpHaltIfBuildStampRequested;
  SetLength(Args, ParamCount);
  for i := 1 to ParamCount do
    Args[i - 1] := ParamStr(i);
  Opt := ParseReconExportArgs(Args);
  StdInText := '';
  if (not Opt.Help) and (Opt.SrcFile = '') then
    StdInText := ReadAllStdin;
  RunReconExport(Args, ParamStr(0), StdInText, OutT, ErrT, Code);
  Write(StdErr, ErrT);
  Write(OutT);
  Halt(Code);
end.
