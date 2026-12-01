unit testkptier0state;

{$mode objfpc}{$H+}

{ Tarefa 5.28 (keen-platypus#504), contrato 5: o estado do tier-0 (kptier0state). Itens D5.28-11 e a parte
  pura do D5.28-12 (efeito, cobertura do recibo, linha do stdout) de docs/desenho/5.28.md. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestTier0State528 = class(TTestCase)
  published
    procedure TestD52811StateTable;
    procedure TestD52811NoDecisionIsFailed;
    procedure TestD52811EscalatedReasons;
    procedure TestD52812EffectAndReceipt;
    procedure TestD52812StdoutLine;
  end;

implementation

uses
  kpremoraclient, kpreviewtier0, kptier0state;

function R528(const Source: string; Escalate: Boolean; Cause: TRemoraUnavailableCause): TReviewTier0Result;
begin
  Result.EscalateLLM := Escalate;
  Result.Tier0Source := Source;
  Result.Summary := 'qualquer texto que nunca decide';
  Result.RawRemoraJSON := '';
  Result.StrictBlocked := False;
  Result.Cause := Cause;
  Result.TrustMissing := False;
  Result.BadResponse := False;
end;

procedure Check528(const R: TReviewTier0Result; const WantState, WantCause: string);
var
  S, C: string;
begin
  Tier0State(R, S, C);
  TAssert.AssertEquals('state', WantState, S);
  TAssert.AssertEquals('cause de ' + WantState, WantCause, C);
end;

{ D5.28-11: one line per line of the table of the contract 5 }
procedure TTestTier0State528.TestD52811StateTable;
var
  R: TReviewTier0Result;
begin
  Check528(R528('remora', False, racNone), 'resolved', '');
  Check528(R528('remora', True, racNone), 'escalated', '');
  Check528(R528('skipped', True, racNone), 'skipped', '');
  Check528(R528('unavailable', True, racRemoraDirUnsetNoSage), 'absent', 'remora_not_installed');
  Check528(R528('unavailable', True, racClojureMissing), 'absent', 'clojure_missing');
  Check528(R528('unavailable', True, racLicenseMissing), 'unlicensed', 'license_missing');
  Check528(R528('unavailable', True, racLicenseInvalid), 'unlicensed', 'license_invalid');
  R := R528('unavailable', True, racNone);
  R.TrustMissing := True;
  Check528(R, 'unlicensed', 'trust_anchor_missing');
  Check528(R528('unavailable', True, racTimeout), 'failed', 'timeout');
  Check528(R528('unavailable', True, racProcessExit), 'failed', 'process_exit');
  R := R528('unavailable', True, racNone);
  R.BadResponse := True;
  Check528(R, 'failed', 'invalid_response');
  { the StrictBlocked of KP_REVIEW_CLJ_REQUIRED=1 never changes the state }
  R := R528('unavailable', False, racLicenseMissing);
  R.StrictBlocked := True;
  Check528(R, 'unlicensed', 'license_missing');
end;

{ D5.28-11: racNoDecision comes with Tier0Source = 'remora'; the state reads the cause, not the source }
procedure TTestTier0State528.TestD52811NoDecisionIsFailed;
begin
  Check528(R528('remora', True, racNoDecision), 'failed', 'no_decision');
end;

{ D5.28-11: a Remora that answered monitor but RemoraNonMonitorReason or IncompleteCoverageReason sent the run
  to the LLM is escalated, whatever the Summary says }
procedure TTestTier0State528.TestD52811EscalatedReasons;
var
  R: TReviewTier0Result;
begin
  R := R528('remora', True, racNone);
  R.Summary := 'semgrep ausente (verdict :escalate — escalar LLM)';
  Check528(R, 'escalated', '');
  R.Summary := 'cobertura incompleta: gitleaks';
  Check528(R, 'escalated', '');
end;

procedure TTestTier0State528.TestD52812EffectAndReceipt;
begin
  AssertEquals('closed_without_llm', Tier0Effect('resolved'));
  AssertEquals('none', Tier0Effect('escalated'));
  AssertEquals('none', Tier0Effect('unlicensed'));
  AssertEquals('not_installed', Tier0ReceiptCoverage('absent'));
  AssertEquals('not_authorized', Tier0ReceiptCoverage('unlicensed'));
  AssertEquals('failed', Tier0ReceiptCoverage('failed'));
  AssertEquals('not_applicable', Tier0ReceiptCoverage('skipped'));
  AssertEquals('completed', Tier0ReceiptCoverage('resolved'));
  AssertEquals('completed', Tier0ReceiptCoverage('escalated'));
  AssertEquals(6, Length(Tier0States));
  AssertEquals(9, Length(Tier0Causes));
end;

procedure TTestTier0State528.TestD52812StdoutLine;
begin
  AssertEquals('- tier-0: unlicensed (license_missing)' + LineEnding, Tier0StdoutLine('unlicensed', 'license_missing'));
  AssertEquals('- tier-0: skipped' + LineEnding, Tier0StdoutLine('skipped', ''));
  AssertEquals('', Tier0StdoutLine('', ''));
end;

initialization
  RegisterTest(TTestTier0State528);
end.
