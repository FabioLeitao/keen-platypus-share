unit kptier0state;

{$mode objfpc}{$H+}

{ docs/desenho/5.28.md, contract 5 (keen-platypus#504): the tier-0 (Remora, licensed) is optional. Absent or
  without a license is a normal, enumerated case: a state of its own in the report, the scanner signals, the
  stdout and the run log, which never changes the result without saying why. Only resolved changes the
  path of the run (it closes without LLM); every other state takes the path of escalated. }

interface

uses
  SysUtils, kpreviewtier0;

const
  T0Resolved = 'resolved';
  T0Escalated = 'escalated';
  T0Skipped = 'skipped';
  T0Absent = 'absent';
  T0Unlicensed = 'unlicensed';
  T0Failed = 'failed';

{ the state and the cause ('' when the state has none) of a tier-0 result }
procedure Tier0State(const R: TReviewTier0Result; out State, Cause: string);
{ closed_without_llm with resolved, else none }
function Tier0Effect(const State: string): string;
{ the coverage of kp-review-clj-tier0 in the receipt of the base entry }
function Tier0ReceiptCoverage(const State: string): string;
{ '- tier-0: <state>[ (<cause>)]' with the line end }
function Tier0StdoutLine(const State, Cause: string): string;
{ the enums, for the parity tests }
function Tier0States: TStringArray;
function Tier0Causes: TStringArray;

implementation

uses
  kpremoraclient;

procedure Tier0State(const R: TReviewTier0Result; out State, Cause: string);
begin
  Cause := '';
  { the cause decides, never the Summary nor (alone) the Tier0Source: racNoDecision comes with 'remora' }
  if R.Tier0Source = 'skipped' then
    State := T0Skipped
  else if R.TrustMissing then
  begin
    State := T0Unlicensed;
    Cause := 'trust_anchor_missing';
  end
  else if R.BadResponse then
  begin
    State := T0Failed;
    Cause := 'invalid_response';
  end
  else
    case R.Cause of
      racRemoraDirUnsetNoSage:
        begin
          State := T0Absent;
          Cause := 'remora_not_installed';
        end;
      racClojureMissing:
        begin
          State := T0Absent;
          Cause := 'clojure_missing';
        end;
      racLicenseMissing:
        begin
          State := T0Unlicensed;
          Cause := 'license_missing';
        end;
      racLicenseInvalid:
        begin
          State := T0Unlicensed;
          Cause := 'license_invalid';
        end;
      racTimeout:
        begin
          State := T0Failed;
          Cause := 'timeout';
        end;
      racProcessExit:
        begin
          State := T0Failed;
          Cause := 'process_exit';
        end;
      racNoDecision:
        begin
          State := T0Failed;
          Cause := 'no_decision';
        end;
    else
      if not R.EscalateLLM then
        State := T0Resolved
      else
        State := T0Escalated;
    end;
end;

function Tier0Effect(const State: string): string;
begin
  if State = T0Resolved then
    Result := 'closed_without_llm'
  else
    Result := 'none';
end;

function Tier0ReceiptCoverage(const State: string): string;
begin
  if State = T0Absent then
    Result := 'not_installed'
  else if State = T0Unlicensed then
    Result := 'not_authorized'
  else if State = T0Failed then
    Result := 'failed'
  else if (State = T0Resolved) or (State = T0Escalated) then
    Result := 'completed'
  else
    Result := 'not_applicable';
end;

function Tier0StdoutLine(const State, Cause: string): string;
begin
  Result := '';
  if State = '' then
    Exit;
  Result := '- tier-0: ' + State;
  if Cause <> '' then
    Result := Result + ' (' + Cause + ')';
  Result := Result + LineEnding;
end;

function Tier0States: TStringArray;
begin
  Result := TStringArray.Create(T0Resolved, T0Escalated, T0Skipped, T0Absent, T0Unlicensed, T0Failed);
end;

function Tier0Causes: TStringArray;
begin
  Result := TStringArray.Create('remora_not_installed', 'clojure_missing', 'license_missing', 'license_invalid',
    'trust_anchor_missing', 'timeout', 'process_exit', 'no_decision', 'invalid_response');
end;

end.
