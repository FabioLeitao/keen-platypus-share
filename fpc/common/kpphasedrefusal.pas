unit kpphasedrefusal;

{$mode objfpc}{$H+}

{ docs/desenho/5.28.md, contract 4 (keen-platypus#504): every exit of kp-review-phased other than 0 that
  happens before the 5.25 outcome is computed is a refusal, with an enumerated reason. The reason goes to
  one stdout line and to the run log; the value of an argument never does, only the option's name. Also
  the options that take a value, the one list ParsePhasedArgs and PhasedLogDirFromArgs both read. }

interface

uses
  SysUtils;

const
  RefUsageError = 'usage_error';
  RefConfigError = 'config_error';
  RefToolMissing = 'tool_missing';
  RefFamilyTable = 'family_table_refused';
  RefGhFailed = 'gh_failed';
  RefCheckoutMissing = 'checkout_missing';
  RefRepoMismatch = 'repo_mismatch';
  RefRefMismatch = 'ref_mismatch';
  RefPrepFailed = 'prep_failed';
  RefStage1Failed = 'stage1_failed';
  RefTier0Required = 'tier0_required';
  RefDiffUnavailable = 'diff_unavailable';
  RefUnclassified = 'unclassified';

  { the arg of a usage_error that is not a known option }
  RefArgUnknown = 'unknown';
  RefArgPositional = 'positional';

{ every reason, in the order of the table of the contract (the parity tests read it) }
function PhasedRefusalReasons: TStringArray;
{ the options of ParsePhasedArgs that take a value, --log-dir included }
function PhasedOptionTakesValue(const A: string): Boolean;
{ a value option or a flag of ParsePhasedArgs }
function PhasedOptionIsKnown(const A: string): Boolean;
{ the canonical name of a refused option: itself when known, else 'unknown' }
function PhasedRefusalArg(const A: string): string;
{ the value of the LAST --log-dir that has one; the value options are skipped with their value and an
  unknown option never stops the walk. Present: some --log-dir is an option there. NoValue: the last
  --log-dir is the last argument. }
function PhasedLogDirFromArgs(const Args: array of string; out Present, NoValue: Boolean): string;
{ the reason of a grounding refusal from the code at the start of GroundingCheck's Detail }
function GroundingRefusalReason(const Detail: string): string;

{ the record of the run in course: zeroed at the start of RunPhased }
procedure ResetPhasedRefusal;
{ the first call of a run wins: the innermost exit path knows the reason best }
procedure SetPhasedRefusal(const Reason: string; const Arg: string = '');
procedure NotePhasedOutcomeComputed;
{ a RunLadder ran (even with every tier skipped): what comes after is not a refusal }
procedure NotePhasedModelCall;
function PhasedOutcomeComputed: Boolean;

{ pure: the refusal of a finished run ('' when it is not one), and its arg }
function PhasedRefusalOf(ExitCode: Integer; OutcomeComputed, ModelCalled: Boolean;
  const SetReason, SetArg: string; out Arg: string): string;
{ PhasedRefusalOf over the record of the run in course }
function FinalPhasedRefusal(ExitCode: Integer; out Arg: string): string;
{ 'kp-review-phased: refused reason=<r>[ arg=<a>]', without the line end }
function PhasedRefusalStdoutLine(const Reason, Arg: string): string;

implementation

const
  ValueOptions: array[0..12] of string = ('--pr', '--base', '--issue', '--scan-path', '--finding', '--repo',
    '--model', '--provider', '--pass-id', '--baseline-report', '--receipt', '--json-out', '--log-dir');
  FlagOptions: array[0..4] of string = ('--help', '-h', '--allow-external-tier', '--diff-only', '--answer-only');

var
  GReason: string = '';
  GArg: string = '';
  GOutcome: Boolean = False;
  GModel: Boolean = False;

function PhasedRefusalReasons: TStringArray;
begin
  Result := TStringArray.Create(RefUsageError, RefConfigError, RefToolMissing, RefFamilyTable, RefGhFailed,
    RefCheckoutMissing, RefRepoMismatch, RefRefMismatch, RefPrepFailed, RefStage1Failed, RefTier0Required,
    RefDiffUnavailable, RefUnclassified);
end;

function PhasedOptionTakesValue(const A: string): Boolean;
var
  i: Integer;
begin
  for i := Low(ValueOptions) to High(ValueOptions) do
    if A = ValueOptions[i] then
      Exit(True);
  Result := False;
end;

function PhasedOptionIsKnown(const A: string): Boolean;
var
  i: Integer;
begin
  if PhasedOptionTakesValue(A) then
    Exit(True);
  for i := Low(FlagOptions) to High(FlagOptions) do
    if A = FlagOptions[i] then
      Exit(True);
  Result := False;
end;

function PhasedRefusalArg(const A: string): string;
begin
  if PhasedOptionIsKnown(A) then
    Result := A
  else
    Result := RefArgUnknown;
end;

function PhasedLogDirFromArgs(const Args: array of string; out Present, NoValue: Boolean): string;
var
  i: Integer;
begin
  Result := '';
  Present := False;
  NoValue := False;
  i := 0;
  while i <= High(Args) do
  begin
    if Args[i] = '--log-dir' then
    begin
      Present := True;
      if i = High(Args) then
      begin
        NoValue := True;
        Result := '';
        Exit;
      end;
      Result := Args[i + 1];
      NoValue := False;
      Inc(i, 2);
      Continue;
    end;
    if PhasedOptionTakesValue(Args[i]) then
      Inc(i, 2)
    else
      Inc(i);
  end;
end;

function GroundingRefusalReason(const Detail: string): string;
begin
  if Copy(Detail, 1, Length(RefRefMismatch)) = RefRefMismatch then
    Result := RefRefMismatch
  else if Copy(Detail, 1, Length(RefRepoMismatch)) = RefRepoMismatch then
    Result := RefRepoMismatch
  else
    Result := RefCheckoutMissing;
end;

procedure ResetPhasedRefusal;
begin
  GReason := '';
  GArg := '';
  GOutcome := False;
  GModel := False;
end;

procedure SetPhasedRefusal(const Reason: string; const Arg: string);
begin
  if GReason <> '' then
    Exit;
  GReason := Reason;
  GArg := Arg;
end;

procedure NotePhasedOutcomeComputed;
begin
  GOutcome := True;
end;

procedure NotePhasedModelCall;
begin
  GModel := True;
end;

function PhasedOutcomeComputed: Boolean;
begin
  Result := GOutcome;
end;

function PhasedRefusalOf(ExitCode: Integer; OutcomeComputed, ModelCalled: Boolean;
  const SetReason, SetArg: string; out Arg: string): string;
begin
  Arg := '';
  Result := '';
  if (ExitCode = 0) or OutcomeComputed or ModelCalled then
    Exit;
  if SetReason = '' then
    Exit(RefUnclassified);
  Result := SetReason;
  Arg := SetArg;
end;

function FinalPhasedRefusal(ExitCode: Integer; out Arg: string): string;
begin
  Result := PhasedRefusalOf(ExitCode, GOutcome, GModel, GReason, GArg, Arg);
end;

function PhasedRefusalStdoutLine(const Reason, Arg: string): string;
begin
  Result := 'kp-review-phased: refused reason=' + Reason;
  if Arg <> '' then
    Result := Result + ' arg=' + Arg;
end;

end.
