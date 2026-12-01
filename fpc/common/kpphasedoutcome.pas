unit kpphasedoutcome;

{$mode objfpc}{$H+}

{ The signals and the outcome (ADR-0021).
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, kpphasedclaims, kpphaseddiff, kpphasedrunstate, kpphasedusage;

type
  { 5.25: one signal of the run, with the state it ended in (signals[] of the report) }
  TSignal = record
    Id, Source, Stage, Tool, Rule, FilePath, Line, Severity, State, Reason: string;
  end;
  TSignals = array of TSignal;

  { 5.25: one per_claim question of a claim: whether it applied, and whether it was answered }
  TClaimQuestion = record
    Applied: Boolean;
    Answered: Boolean;
    Reason: string;  { unanswered[].reason when it applied and was not answered }
  end;
  TClaimQuestions = array of TClaimQuestion;

  { one per_claim row that called the harness, or the second opinion that refused without calling }
  TOpinion = record
    Stage, Profile, Kind, Note: string;  { Kind: confirmed | refuted | unverifiable | unparseable | call_failed }
    Model: TCallModel;
  end;
  TOpinions = array of TOpinion;

  { 5.25: the KP's own result (outcome of the report): conclusive or not, and why }
  TOutcome = record
    Conclusive: Boolean;
    Reason: string;   { '' = null }
    Reasons: TStrArr;
  end;

function OpinionKindOf(const VerdictKind: string; CallFailed: Boolean): string;
{ ---- 5.25 (keen-platypus#499): signals, outcome and the autodiagnosis of a chronic inconclusive ---- }
{ the state of a claim's signal from its combined verdict and its per_claim questions (contract 2) }
procedure ClaimSignalState(const VerdictKind: string; const Qs: TClaimQuestions; out State, Reason: string);
{ outcome.conclusive/reason/reasons, in the precedence of contract 3 }
function ComputeOutcome(const Status: string; const Unanswered: TUnansweredList; Unverified, CappedCount: Integer;
  const Skipped: TSkippedFiles; IsolatedCount: Integer): TOutcome;
{ the signals of the classified scanner findings of a review manifest (findings[]) }
function ScannerSignalsFromManifest(const ManifestJSON: string): TSignals;

implementation

uses
  fpjson, jsonparser, DateUtils, kpreviewtier0, kpsecuretemp, kpsqlitero, kpphasedlog, kpphasedrefusal,
  kpphasedargs;

function OpinionKindOf(const VerdictKind: string; CallFailed: Boolean): string;
begin
  if CallFailed then
    Exit('call_failed');
  if VerdictKind = 'CONFIRMED' then
    Result := 'confirmed'
  else if VerdictKind = 'REFUTED' then
    Result := 'refuted'
  else if VerdictKind = 'UNVERIFIABLE' then
    Result := 'unverifiable'
  else
    Result := 'unparseable';
end;

{ Progress is streamed to stderr as the run advances (a run of many harness calls takes
  minutes: the operator must see what is running). The text still owed at the end is what
  the core did not flush. }
{ ---- 5.25 skeletons ---- }

procedure ClaimSignalState(const VerdictKind: string; const Qs: TClaimQuestions; out State, Reason: string);
var
  i: Integer;
  AnyAnswered: Boolean;
begin
  Reason := '';
  if VerdictKind = 'CONFIRMED' then
  begin
    State := 'validated';
    Exit;
  end;
  if VerdictKind = 'REFUTED' then
  begin
    State := 'refuted';
    Exit;
  end;
  AnyAnswered := False;
  for i := 0 to High(Qs) do
    if Qs[i].Applied then
    begin
      if not Qs[i].Answered then
      begin
        State := 'not_evaluated';
        Reason := Qs[i].Reason;
        if Reason = '' then
          Reason := 'harness_error';
        Exit;
      end;
      AnyAnswered := True;
    end;
  if AnyAnswered then
    State := 'unverifiable'
  else
    State := 'raw';
end;

function ComputeOutcome(const Status: string; const Unanswered: TUnansweredList; Unverified, CappedCount: Integer;
  const Skipped: TSkippedFiles; IsolatedCount: Integer): TOutcome;

  function AnyReason(const R: string): Boolean;
  var
    i: Integer;
  begin
    for i := 0 to High(Unanswered) do
      if Unanswered[i].Reason = R then
        Exit(True);
    Result := False;
  end;

  procedure Add(const R: string);
  begin
    SetLength(Result.Reasons, Length(Result.Reasons) + 1);
    Result.Reasons[High(Result.Reasons)] := R;
  end;

var
  i: Integer;
  FilesCut: Boolean;
begin
  Result.Reasons := nil;
  if Status = 'error' then
    Add('run_error');
  if (Status = 'external_not_authorized') or AnyReason('external_not_authorized') then
    Add('external_not_authorized');
  if AnyReason('breaker_open') then
    Add('tier_blocked');
  { 5.44: the per-call cap is a part of the budget, and the operator's way out is the same }
  if AnyReason('budget_exhausted') or AnyReason('call_capped') then
    Add('budget_exhausted');
  if AnyReason('harness_error') then
    Add('harness_error');
  if AnyReason('format_error') then
    Add('format_error');
  if Status = 'nothing_reviewed' then
    Add('nothing_reviewed');
  if Status = 'tier0_only' then
    Add('llm_not_run');
  if Unverified > 0 then
    Add('unverified_claims');
  if CappedCount > 0 then
    Add('claims_capped');
  FilesCut := False;
  for i := 0 to High(Skipped) do
    if (Skipped[i].Code = 'max_files') or (Skipped[i].Code = 'max_file_bytes') then
      FilesCut := True;
  if FilesCut then
    Add('files_skipped');
  if IsolatedCount > 0 then
    Add('files_isolated');
  { a status other than ok is never conclusive: failed or partial with no question listed (a path
    this table does not name) is the harness's }
  if (Length(Result.Reasons) = 0) and (Status <> 'ok') then
    Add('harness_error');
  Result.Conclusive := Length(Result.Reasons) = 0;
  if Result.Conclusive then
    Result.Reason := ''
  else
    Result.Reason := Result.Reasons[0];
end;

function ScannerSignalsFromManifest(const ManifestJSON: string): TSignals;
var
  D: TJSONData;
  A: TJSONArray;
  O: TJSONObject;
  i, k, P: Integer;
  Loc, Sens, Digits: string;
begin
  Result := nil;
  try
    D := GetJSON(ManifestJSON);
  except
    Exit;
  end;
  try
    if not (D is TJSONObject) or not (TJSONObject(D).Find('findings') is TJSONArray) then
      Exit;
    A := TJSONObject(D).Find('findings') as TJSONArray;
    for i := 0 to A.Count - 1 do
    begin
      if not (A.Items[i] is TJSONObject) then
        Continue;
      O := A.Objects[i];
      k := Length(Result);
      SetLength(Result, k + 1);
      Result[k].Id := 'scanner-' + IntToStr(k + 1);
      Result[k].Source := 'scanner';
      Result[k].Stage := 'stage1';
      Result[k].Tool := SanitizeOneLine(O.Get('source_type', ''), ModelValueMax);
      Result[k].Rule := SanitizeOneLine(O.Get('pattern', ''), ModelValueMax);
      Loc := SanitizeOneLine(O.Get('location', ''), 1024);
      { the line is the digits after the last ':', when there are only digits there }
      P := LastDelimiter(':', Loc);
      Digits := '';
      if P > 0 then
        Digits := Copy(Loc, P + 1, MaxInt);
      if (P > 0) and (Digits <> '') and (Length(Digits) <= 9) and IsPositiveInt(Digits) then
      begin
        Result[k].FilePath := Copy(Loc, 1, P - 1);
        Result[k].Line := Digits;
      end
      else
      begin
        Result[k].FilePath := Loc;
        Result[k].Line := '';
      end;
      Sens := UpperCase(Trim(O.Get('sensitivity', '')));
      if (Sens = 'HIGH') or (Sens = 'MEDIUM') or (Sens = 'LOW') then
        Result[k].Severity := Sens
      else
        Result[k].Severity := 'UNKNOWN';
      Result[k].State := 'raw';
      Result[k].Reason := '';
    end;
  finally
    D.Free;
  end;
end;

end.
