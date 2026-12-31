unit kpphasedspend;

{$mode objfpc}{$H+}

{ keen-platypus#553: which call spent the round budget. A run cut by the budget said only budget_exhausted,
  so one profile that hangs and a PR with too many quick questions looked the same. The largest call goes to
  the report (budget.top_call), to the history and to the stdout: the profile, the stage, its position, the
  seconds and how it ended. Never the file or the claim of the question. }

interface

uses
  fpjson, kpphasedrunstate;

type
  TTopCall = record
    Found: Boolean;
    Profile, Stage: string;
    Call, Calls: Integer;  { the position of the call and the calls of the run, the probe included }
    Secs: Integer;
    Outcome: string;       { ok, or the failure class }
  end;

{ the stage of a ladder label: its first word (the file or the claim comes after it), probe for the probe,
  unknown when that word is not a plain id }
function StageOfLabel(const StageLabel: string; Probe: Boolean): string;
{ the call with the most seconds; on a tie, the first }
function TopCallOf(const Calls: TTierCalls): TTopCall;
{ the top call of the run in course, only when the budget or the per-call cap cut something }
function PhasedTopCall: TTopCall;
function TopCallJson(const T: TTopCall): TJSONObject;
{ the stdout line, with its line end; '' when there is none }
function TopCallLine(const T: TTopCall): string;

implementation

uses
  SysUtils, kpjsonutf8, kpphasedclaims;

const
  FieldMax = 128;  { the limit of the profile in the report schema }

function StageOfLabel(const StageLabel: string; Probe: Boolean): string;
var
  P, i: Integer;
begin
  if Probe then
    Exit('probe');
  P := Pos(' ', StageLabel);
  if P = 0 then
    P := Length(StageLabel) + 1;
  Result := Copy(StageLabel, 1, P - 1);
  if (Result = '') or (Length(Result) > 64) then
    Exit('unknown');
  for i := 1 to Length(Result) do
    if not (Result[i] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '-']) then
      Exit('unknown');
end;

function TopCallOf(const Calls: TTierCalls): TTopCall;
var
  i, Top: Integer;
begin
  Result := Default(TTopCall);
  if Length(Calls) = 0 then
    Exit;
  Top := 0;
  for i := 1 to High(Calls) do
    if Calls[i].Secs > Calls[Top].Secs then
      Top := i;
  Result.Found := True;
  Result.Profile := Calls[Top].Profile;
  Result.Stage := Calls[Top].Stage;
  Result.Call := Top + 1;
  Result.Calls := Length(Calls);
  Result.Secs := Calls[Top].Secs;
  Result.Outcome := Calls[Top].Outcome;
end;

function PhasedTopCall: TTopCall;
begin
  if (GBudgetMs > 0) and (GBudgetExhausted or (GCappedCalls > 0)) then
    Result := TopCallOf(GTierCalls)
  else
    Result := Default(TTopCall);
end;

function TopCallJson(const T: TTopCall): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('profile', KpJsonStr(SanitizeOneLine(T.Profile, FieldMax)));
  Result.Add('stage', KpJsonStr(T.Stage));
  Result.Add('call', T.Call);
  Result.Add('calls', T.Calls);
  Result.Add('secs', T.Secs);
  Result.Add('outcome', KpJsonStr(T.Outcome));
end;

function TopCallLine(const T: TTopCall): string;
begin
  Result := '';
  if T.Found then
    Result := '- maior gasto do prazo: perfil ' + SanitizeOneLine(T.Profile, FieldMax) + ', ' + T.Stage +
      ', chamada ' + IntToStr(T.Call) + ' de ' + IntToStr(T.Calls) + ', ' + IntToStr(T.Secs) + 's (' +
      T.Outcome + ')' + LineEnding;
end;

end.
