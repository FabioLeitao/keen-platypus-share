unit kpstage45;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  ExitStage45Fail = 1;
  ExitStage45Usage = 2;

type
  TStage45Options = record
    Findings: string;
    Target: string;
    Fingerprint: string;
    LayerCOnly: Boolean;
    Model: string;
    DryRun: Boolean;
    Help: Boolean;
    UsageError: Boolean;
    Unknown: string;
  end;

function ParseStage45Args(const Args: array of string): TStage45Options;
function RunStage45(const RepoRoot: string; const Opt: TStage45Options;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;

implementation

uses
  kpcommon, kplayera;

function ParseStage45Args(const Args: array of string): TStage45Options;
var
  i: Integer;
begin
  Result.Findings := '';
  Result.Target := '';
  Result.Fingerprint := '';
  Result.LayerCOnly := False;
  Result.Model := '';
  Result.DryRun := False;
  Result.Help := False;
  Result.UsageError := False;
  Result.Unknown := '';
  i := 0;
  while i <= High(Args) do
  begin
    if Args[i] = '--findings' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.Unknown := '--findings';
        Exit;
      end;
      Inc(i);
      Result.Findings := Args[i];
    end
    else if Args[i] = '--target' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.Unknown := '--target';
        Exit;
      end;
      Inc(i);
      Result.Target := Args[i];
    end
    else if Args[i] = '--fingerprint' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.Unknown := '--fingerprint';
        Exit;
      end;
      Inc(i);
      Result.Fingerprint := Args[i];
    end
    else if Args[i] = '--model' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.Unknown := '--model';
        Exit;
      end;
      Inc(i);
      Result.Model := Args[i];
    end
    else if Args[i] = '--layer-c-only' then
      Result.LayerCOnly := True
    else if Args[i] = '--dry-run' then
      Result.DryRun := True
    else if (Args[i] = '-h') or (Args[i] = '--help') then
      Result.Help := True
    else
    begin
      Result.UsageError := True;
      Result.Unknown := Args[i];
      Exit;
    end;
    Inc(i);
  end;
end;

function RunStage45(const RepoRoot: string; const Opt: TStage45Options;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  CBin: string;
  Args: array of string;
  N, CCode, ACode: Integer;
  COut, AOut, AErr: string;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  if Opt.Help then
  begin
    TextOut := 'uso: kp-stage45 --findings FILE [--target HOST] [--fingerprint FILE] [--layer-c-only] [--model NAME] [--dry-run]' + LineEnding;
    Exit;
  end;
  if Opt.UsageError then
  begin
    TextErr := 'kp-stage45: opção desconhecida: ' + Opt.Unknown + LineEnding +
      'uso: kp-stage45 --findings FILE [--target HOST] [--fingerprint FILE] [--layer-c-only] [--model NAME] [--dry-run]' + LineEnding;
    ExitCode := ExitStage45Usage;
    Exit(False);
  end;
  if (Opt.Findings = '') or (not FileExists(Opt.Findings)) then
  begin
    TextErr := 'kp-stage45: --findings exige um JSON de stage 4' + LineEnding;
    ExitCode := ExitStage45Usage;
    Exit(False);
  end;

  CBin := IncludeTrailingPathDelimiter(RepoRoot) + 'bin' + DirectorySeparator + 'kp-layer-c';
  if not FileExists(CBin) then
  begin
    TextErr := 'kp-stage45: kp-layer-c não encontrado em ' + CBin + LineEnding;
    ExitCode := ExitStage45Fail;
    Exit(False);
  end;

  N := 1;
  if Opt.Target <> '' then
    Inc(N, 2);
  if Opt.Fingerprint <> '' then
    Inc(N, 2);
  SetLength(Args, N);
  N := 0;
  if Opt.Target <> '' then
  begin
    Args[N] := '--target';
    Inc(N);
    Args[N] := Opt.Target;
    Inc(N);
  end;
  if Opt.Fingerprint <> '' then
  begin
    Args[N] := '--fingerprint';
    Inc(N);
    Args[N] := Opt.Fingerprint;
    Inc(N);
  end;
  Args[N] := Opt.Findings;

  if not RunCapture(CBin, Args, 0, COut, CCode) then
  begin
    TextOut := COut;
    TextErr := TextErr + COut;
    ExitCode := CCode;
    if ExitCode = 0 then
      ExitCode := ExitStage45Fail;
    Exit(False);
  end;
  TextOut := COut;
  if Opt.LayerCOnly then
    Exit;

  if not RunLayerAFromJson(COut, Opt.Target, Opt.Model, Opt.DryRun, AOut, AErr, ACode) then
  begin
    TextOut := TextOut + AOut;
    TextErr := TextErr + AErr;
    ExitCode := ACode;
    Exit(False);
  end;
  TextOut := TextOut + AOut;
  TextErr := TextErr + AErr;
end;

end.
