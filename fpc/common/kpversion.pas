unit kpversion;

{$mode objfpc}{$H+}

{ Single source of truth for the harness version rule (keen-platypus#472).
  Both kp-doctor (minimum support) and kp-health (recommendation) use it.
  The table is keyed on HarnessBaseName (KP_HARNESS_CMD), so the rule stays
  harness-agnostic: adding another known harness does not touch either tool. }

interface

uses
  Classes, SysUtils;

const
  { Minimum supported release with response-header timeout (Twigpine/zero#1106)
    and ACP token usage (Twigpine/zero#1137); KP is validated on 0.13.0. }
  HarnessMinMajor = 0;
  HarnessMinMinor = 13;
  HarnessMinPatch = 0;
  { Recommended release: >= 0.14.0 (operator decision, 2026-11-27/28). }
  HarnessRecommendedMajor = 0;
  HarnessRecommendedMinor = 14;
  HarnessRecommendedPatch = 0;
  HarnessAcpSubcommand = 'acp';
  UnknownHarnessNote = 'capacidades (usage por chamada, timeout de header) não verificáveis ' +
    'por versão; confirme pelo relatório: tokens=n/d indica falta de usage';

type
  TKnownHarness = record
    Name: string;
    MinMajor, MinMinor, MinPatch: Integer;
    { Legacy build suffix markers accepted below the minimum (patched 0.9.x builds). }
    LegacyMarkers: string;
    { Has the model-free tool-list probe (<sub> --plan --list-tools). }
    ListTools: Boolean;
  end;

const
  KnownHarnesses: array[0..0] of TKnownHarness = (
    (Name: 'zero'; MinMajor: HarnessMinMajor; MinMinor: HarnessMinMinor;
     MinPatch: HarnessMinPatch; LegacyMarkers: 'hdrtimeout,acpusage'; ListTools: True)
  );

function FindKnownHarness(const Cmd: string; out H: TKnownHarness): Boolean;
function ParseHarnessSemver(const VersionLine: string; out Major, Minor, Patch: Integer): Boolean;
{ Version rule of the known-harness table. Status is ok, fail or info (unknown harness). }
procedure JudgeHarnessVersion(const HarnessName, VersionLine: string; out Status, Detail: string);
{ Recommended release rule. Status is ok, warn (known harness below recommendation) or info
  (unknown harness). It never fails: 0.13.0 remains supported by the doctor. }
procedure JudgeHarnessRecommendation(const HarnessName, VersionLine: string;
  out Status, Detail: string);

implementation

uses
  kpharnessinvoke;

function FindKnownHarness(const Cmd: string; out H: TKnownHarness): Boolean;
var
  i: Integer;
  N: string;
begin
  N := HarnessBaseName(Cmd);
  for i := 0 to High(KnownHarnesses) do
    if KnownHarnesses[i].Name = N then
    begin
      H := KnownHarnesses[i];
      Exit(True);
    end;
  Result := False;
end;

function ParseHarnessSemver(const VersionLine: string; out Major, Minor, Patch: Integer): Boolean;
var
  Tok: string;
  P, i, Part: Integer;
  Nums: array[0..2] of Integer;
begin
  Major := 0;
  Minor := 0;
  Patch := 0;
  Result := False;
  Tok := Trim(VersionLine);
  P := Pos(' ', Tok);
  if P = 0 then
    Exit;
  Tok := TrimLeft(Copy(Tok, P + 1, MaxInt));
  if (Tok <> '') and (Tok[1] in ['v', 'V']) then
    Delete(Tok, 1, 1);
  i := 1;
  for Part := 0 to 2 do
  begin
    if (i > Length(Tok)) or not (Tok[i] in ['0'..'9']) then
      Exit;
    Nums[Part] := 0;
    while (i <= Length(Tok)) and (Tok[i] in ['0'..'9']) do
    begin
      if Nums[Part] > 99999 then
        Exit;
      Nums[Part] := Nums[Part] * 10 + Ord(Tok[i]) - Ord('0');
      Inc(i);
    end;
    if Part < 2 then
    begin
      if (i > Length(Tok)) or (Tok[i] <> '.') then
        Exit;
      Inc(i);
    end;
  end;
  { X.Y.Z ends the token or is followed by build/pre-release metadata. }
  if (i <= Length(Tok)) and not (Tok[i] in ['+', '-', ' ']) then
    Exit;
  Major := Nums[0];
  Minor := Nums[1];
  Patch := Nums[2];
  Result := True;
end;

{ "name X.Y.Z-pre..." : the X.Y.Z token is followed by "-" (a "+" is build metadata) }
function VersionIsPreRelease(const VersionLine: string): Boolean;
var
  Tok: string;
  P, i: Integer;
begin
  Result := False;
  Tok := Trim(VersionLine);
  P := Pos(' ', Tok);
  if P = 0 then
    Exit;
  Tok := TrimLeft(Copy(Tok, P + 1, MaxInt));
  if (Tok <> '') and (Tok[1] in ['v', 'V']) then
    Delete(Tok, 1, 1);
  i := 1;
  while (i <= Length(Tok)) and (Tok[i] in ['0'..'9', '.']) do
    Inc(i);
  Result := (i <= Length(Tok)) and (Tok[i] = '-');
end;

function HasAllMarkers(const Line, CsvMarkers: string): Boolean;
var
  SL: TStringList;
  i: Integer;
begin
  Result := CsvMarkers <> '';
  SL := TStringList.Create;
  try
    SL.CommaText := CsvMarkers;
    for i := 0 to SL.Count - 1 do
      if Pos(SL[i], Line) = 0 then
        Exit(False);
  finally
    SL.Free;
  end;
end;

function AtLeast(Major, Minor, Patch, MinMajor, MinMinor, MinPatch: Integer): Boolean;
begin
  Result := (Major > MinMajor) or ((Major = MinMajor) and ((Minor > MinMinor) or
    ((Minor = MinMinor) and (Patch >= MinPatch))));
end;

procedure JudgeHarnessVersion(const HarnessName, VersionLine: string; out Status, Detail: string);
var
  H: TKnownHarness;
  Ma, Mi, Pa: Integer;
  Line, MinS, Legacy: string;
  Parsed: Boolean;
begin
  Line := Trim(VersionLine);
  if not FindKnownHarness(HarnessName, H) then
  begin
    Status := 'info';
    Detail := Line + ': ' + UnknownHarnessNote;
    Exit;
  end;
  Parsed := ParseHarnessSemver(Line, Ma, Mi, Pa);
  { semver precedence: X.Y.Z-pre is below X.Y.Z, so a pre-release of the minimum does not meet it
    (keen-platypus#471); build metadata (+...) does not count }
  if Parsed and (AtLeast(Ma, Mi, Pa, H.MinMajor, H.MinMinor, H.MinPatch) and
    ((Ma > H.MinMajor) or (Mi > H.MinMinor) or (Pa > H.MinPatch) or
     not VersionIsPreRelease(Line))) then
  begin
    Status := 'ok';
    Detail := Line;
    Exit;
  end;
  if HasAllMarkers(Line, H.LegacyMarkers) then
  begin
    Status := 'ok';
    Detail := Line;
    Exit;
  end;
  MinS := Format('%d.%d.%d', [H.MinMajor, H.MinMinor, H.MinPatch]);
  Legacy := StringReplace(H.LegacyMarkers, ',', '/', [rfReplaceAll]);
  Status := 'fail';
  if Parsed then
    Detail := Format('%s %d.%d.%d < %s: abaixo da versão em que o KP foi validado', [H.Name, Ma, Mi, Pa, MinS])
  else
    Detail := Format('%s com versão não parseável (esperado X.Y.Z >= %s): abaixo da versão em que o KP foi validado',
      [H.Name, MinS]);
  Detail := Detail + ' (sufixo legado ' + Legacy + ' ausente; linha: ' + Line + ')';
end;

procedure JudgeHarnessRecommendation(const HarnessName, VersionLine: string;
  out Status, Detail: string);
var
  H: TKnownHarness;
  Ma, Mi, Pa: Integer;
  Line, RecS: string;
  Parsed: Boolean;
begin
  Line := Trim(VersionLine);
  if not FindKnownHarness(HarnessName, H) then
  begin
    Status := 'info';
    Detail := Line + ': ' + UnknownHarnessNote;
    Exit;
  end;
  RecS := Format('%d.%d.%d', [HarnessRecommendedMajor, HarnessRecommendedMinor,
    HarnessRecommendedPatch]);
  Parsed := ParseHarnessSemver(Line, Ma, Mi, Pa);
  if Parsed and AtLeast(Ma, Mi, Pa, HarnessRecommendedMajor, HarnessRecommendedMinor,
    HarnessRecommendedPatch) and not VersionIsPreRelease(Line) then
  begin
    Status := 'ok';
    Detail := Line;
    Exit;
  end;
  Status := 'warn';
  Detail := Format('%s abaixo da versão recomendada %s (mínimo suportado %d.%d.%d): ' +
    'atualize para %s ou superior', [Line, RecS, H.MinMajor, H.MinMinor, H.MinPatch, RecS]);
end;

end.
