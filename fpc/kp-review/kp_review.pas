program kp_review;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils, kpreviewphased, kpbuildstamp;

{ A bare path used to be the single-prompt review. That path is retired
  (keen-platypus#390). kp-review now runs the phased ladder only. }

function TakesValue(const Flag: string): Boolean;
begin
  Result := (Flag = '--pr') or (Flag = '--base') or (Flag = '--repo') or (Flag = '--provider') or
    (Flag = '--model') or (Flag = '--pass-id') or (Flag = '--baseline-report') or
    (Flag = '--receipt') or (Flag = '--json-out');
end;

var
  Args: array of string;
  i: Integer;
  OutT, ErrT: string;
  Code: Integer;
  ExpectValue: Boolean;
begin
  KpHaltIfBuildStampRequested;
  SetLength(Args, ParamCount);
  ExpectValue := False;
  for i := 1 to ParamCount do
  begin
    Args[i - 1] := ParamStr(i);
    if ExpectValue then
      ExpectValue := False
    else if TakesValue(ParamStr(i)) then
      ExpectValue := True
    else if (ParamStr(i) <> '') and (ParamStr(i)[1] <> '-') then
    begin
      Write(StdErr, 'kp-review: revisão de prompt único foi aposentada; use kp-review-phased --pr ou --base' +
        LineEnding);
      Halt(ExitPhasedUsage);
    end;
  end;
  RunPhased(Args, ParamStr(0), OutT, ErrT, Code);
  Write(StdErr, ErrT);
  Write(OutT);
  Halt(Code);
end.
