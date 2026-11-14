program kp_doctor;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils, kpdoctor, kpcommon, kpbuildstamp;

var
  Opt: TDoctorOptions;
  Args: array of string;
  i: Integer;
  OutT, ErrT: string;
  Code: Integer;
begin
  KpHaltIfBuildStampRequested;
  SetLength(Args, ParamCount);
  for i := 1 to ParamCount do
    Args[i - 1] := ParamStr(i);
  Opt := ParseDoctorArgs(Args);
  if not RunDoctor(ResolveRepoRoot(ParamStr(0)), Opt, OutT, ErrT, Code) then
  begin
    Write(ErrT);
    Write(OutT);
    Halt(Code);
  end;
  Write(ErrT);
  Write(OutT);
  Halt(Code);
end.
