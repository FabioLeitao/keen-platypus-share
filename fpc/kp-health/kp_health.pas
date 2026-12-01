program kp_health;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils, kphealth, kpcommon, kpbuildstamp;

var
  Opt: THealthOptions;
  Args: array of string;
  i: Integer;
  OutT, ErrT: string;
  Code: Integer;
begin
  KpHaltIfBuildStampRequested;
  SetLength(Args, ParamCount);
  for i := 1 to ParamCount do
    Args[i - 1] := ParamStr(i);
  Opt := ParseHealthArgs(Args);
  if not RunHealth(ResolveRepoRoot(ParamStr(0)), Opt, OutT, ErrT, Code) then
  begin
    { --json: stdout is one JSON document, so the diagnostics go to stderr. }
    if Opt.JsonOut then
      Write(StdErr, ErrT)
    else
      Write(ErrT);
    Write(OutT);
    Halt(Code);
  end;
  if Opt.JsonOut then
    Write(StdErr, ErrT)
  else
    Write(ErrT);
  Write(OutT);
  Halt(Code);
end.
