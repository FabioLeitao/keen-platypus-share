unit kpbuildstamp;

{$mode objfpc}{$H+}

{ Build stamp printed by a bare --version. scripts/build-native-bins.sh
  writes kpbuildstamp.inc and compiles with -dKP_BUILD_STAMP. Unit tests
  and ad-hoc compiles without that define report unknown. }

interface

{$IFDEF KP_BUILD_STAMP}
{$I kpbuildstamp.inc}
{$ELSE}
const
  KpBuildCommit = 'unknown';
  KpBuildDirty = 'unknown';
{$ENDIF}

function KpBuildStampLine: string;
function KpWantsBuildStamp(const Args: array of string): Boolean;
procedure KpHaltIfBuildStampRequested;

implementation

uses
  SysUtils;

function KpBuildStampLine: string;
var
  Commit, Dirty: string;
begin
  Commit := KpBuildCommit;
  if Commit = '' then
    Commit := 'unknown';
  if Commit = 'unknown' then
    Dirty := 'unknown'
  else if KpBuildDirty = 'true' then
    Dirty := 'true'
  else
    Dirty := 'false';
  Result := 'kp-build ' + Commit + ' dirty=' + Dirty;
end;

function KpWantsBuildStamp(const Args: array of string): Boolean;
var
  i: Integer;
  Next: string;
begin
  Result := False;
  for i := Low(Args) to High(Args) do
    if Args[i] = '--version' then
    begin
      if i < High(Args) then
      begin
        Next := Args[i + 1];
        if (Next <> '') and (Copy(Next, 1, 1) <> '-') then
          Continue;
      end;
      Exit(True);
    end;
end;

procedure KpHaltIfBuildStampRequested;
var
  Args: array of string;
  i: Integer;
begin
  SetLength(Args, ParamCount);
  for i := 1 to ParamCount do
    Args[i - 1] := ParamStr(i);
  if KpWantsBuildStamp(Args) then
  begin
    WriteLn(KpBuildStampLine);
    Halt(0);
  end;
end;

end.
