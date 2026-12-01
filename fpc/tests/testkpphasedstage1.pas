unit testkpphasedstage1;

{$mode objfpc}{$H+}

{ Tarefa 5.36, fatia A (keen-platypus#515): o estágio 1 é resultado próprio. Itens D5.36-16 (prazo
  padrão do --pr), D5.36-19 (bloco do stdout, parte pura), D5.36-21 (tabela do outcome) e a troca do
  relatório provisório pelo final (contrato 0.4). Os caminhos que passam pelo processo ficam em
  tests/bats/kp_review_phased_stage1_first.bats. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedStage1 = class(TTestCase)
  protected
    procedure TearDown; override;
  published
    procedure TestD53616DefaultDeadline;
    procedure TestD53616ExplicitWins;
    procedure TestD53619BlockFormat;
    procedure TestD53619BlockNoFindings;
    procedure TestD53619StreamOnce;
    procedure TestD53621OutcomeTable;
    procedure TestD53621ProvisionalOutcome;
    procedure TestD53621OutcomeJson;
    procedure TestProvisionalReplacedByRename;
    { correção da 1ª rodada real (#515, comentário 7170805599) }
    procedure TestFixBLlmBudgetStartsAfterStage1;
    procedure TestFixBLlmBudgetCappedByDeadline;
    procedure TestFixBNoDeadline;
    procedure TestFixCFailedWithStage1CompleteIsPartial;
    procedure TestFixCOtherStatusesUnchanged;
    procedure TestD53618LlmNotRunWhenCut;
  end;

implementation

uses
  BaseUnix, fpjson, jsonparser, kpcommon, kpphasedoutcome, kpphasedrunstate, kpphasedstage1, kptesttmp;

var
  GCaught: string;
  GFakeNow: QWord = 0;

function FakeClock: QWord;
begin
  Result := GFakeNow;
end;

procedure CatchWriter(const S: string);
begin
  GCaught := GCaught + S;
end;

function Sig(const Tool, Rule, F, L, Sev: string): TSignal;
begin
  Result.Id := 'scanner-x';
  Result.Source := 'scanner';
  Result.Stage := 'stage1';
  Result.Tool := Tool;
  Result.Rule := Rule;
  Result.FilePath := F;
  Result.Line := L;
  Result.Severity := Sev;
  Result.State := 'raw';
  Result.Reason := '';
end;

function Outcome(const Reasons: array of string): TOutcome;
var
  i: Integer;
begin
  SetLength(Result.Reasons, Length(Reasons));
  for i := 0 to High(Reasons) do
    Result.Reasons[i] := Reasons[i];
  Result.Conclusive := Length(Reasons) = 0;
  if Result.Conclusive then
    Result.Reason := ''
  else
    Result.Reason := Reasons[0];
end;

procedure TTestPhasedStage1.TearDown;
begin
  Stage1Reset;
  Stage1SetProvisional(False);
  SetPhasedStdoutStreaming(False);
  SetStage1Writer(nil);
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '');
  KpSetEnv('KP_REVIEW_PHASED_BUDGET_PCT', '');
  SetPhasedClock(nil);
  StartPhasedBudget;
end;

procedure TTestPhasedStage1.TestD53616DefaultDeadline;
begin
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '');
  KpSetEnv('KP_REVIEW_PHASED_BUDGET_PCT', '');
  StartPhasedBudget;
  AssertEquals('sem prazo antes', -1, PhasedRemainingMs);
  ApplyPhasedDefaultDeadline(PrDefaultDeadlineS);
  AssertEquals('prazo padrão do --pr', 300, GBudgetDeadlineS);
  AssertTrue('orçamento de 80% (240 s)', (PhasedRemainingMs > 239000) and (PhasedRemainingMs <= 240000));
end;

procedure TTestPhasedStage1.TestD53616ExplicitWins;
begin
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '0');
  StartPhasedBudget;
  ApplyPhasedDefaultDeadline(PrDefaultDeadlineS);
  AssertEquals('0 desliga o orçamento', -1, PhasedRemainingMs);
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '120');
  StartPhasedBudget;
  ApplyPhasedDefaultDeadline(PrDefaultDeadlineS);
  AssertEquals('valor explícito vence', 120, GBudgetDeadlineS);
end;

procedure TTestPhasedStage1.TestD53619BlockFormat;
var
  S: TSignals;
  T: string;
begin
  SetLength(S, 3);
  S[0] := Sig('ruff', 'S608', 'b.py', '12', 'MEDIUM');
  S[1] := Sig('semgrep', 'sqlalchemy-execute-raw-query', 'a.py', '120', 'HIGH');
  S[2] := Sig('ruff', 'E501', 'b.py', '3', '');
  T := Stage1FindingsText('complete', 2, 2, S);
  AssertTrue('cabeçalho', Pos(Stage1Heading + LineEnding, T) = 1);
  AssertTrue('linha stage1', Pos('- **stage1:** complete files=2/2 findings=3' + LineEnding, T) > 0);
  AssertTrue('semgrep', Pos('- HIGH a.py:120 sqlalchemy-execute-raw-query (semgrep)' + LineEnding, T) > 0);
  AssertTrue('ruff', Pos('- MEDIUM b.py:12 S608 (ruff)' + LineEnding, T) > 0);
  AssertTrue('sem severidade', Pos('- - b.py:3 E501 (ruff)' + LineEnding, T) > 0);
  { file and line order: a.py:120, b.py:3, b.py:12 }
  AssertTrue('ordem por arquivo', Pos('a.py:120', T) < Pos('b.py:3 ', T));
  AssertTrue('ordem por linha (numérica)', Pos('b.py:3 ', T) < Pos('b.py:12', T));
end;

procedure TTestPhasedStage1.TestD53619BlockNoFindings;
var
  T: string;
begin
  T := Stage1FindingsText('complete', 4, 4, nil);
  AssertTrue(Pos('- **stage1:** complete files=4/4 findings=0', T) > 0);
end;

procedure TTestPhasedStage1.TestD53619StreamOnce;
var
  S: TSignals;
  Out1: string;
begin
  SetLength(S, 1);
  S[0] := Sig('ruff', 'S608', 'README.md', '3', 'MEDIUM');
  GCaught := '';
  SetStage1Writer(@CatchWriter);
  SetPhasedStdoutStreaming(True);
  Stage1Record('complete', 1, 1, S);
  AssertTrue('o bloco saiu na hora', Pos('README.md:3 S608 (ruff)', GCaught) > 0);
  AssertEquals('state', 'complete', Stage1State);
  AssertEquals('bytes já escritos', Length(GCaught), PhasedStdoutFlushed);
  Out1 := 'relatório do LLM';
  Stage1PrefixOut(Out1);
  AssertEquals('TextOut começa pelo bloco', GCaught + 'relatório do LLM', Out1);
  Stage1PrefixOut(Out1);
  AssertEquals('uma vez só', GCaught + 'relatório do LLM', Out1);
  AssertEquals('o que falta imprimir', 'relatório do LLM', Copy(Out1, PhasedStdoutFlushed + 1, MaxInt));
end;

procedure TTestPhasedStage1.TestD53621OutcomeTable;
begin
  AssertEquals('provisório', 'in_progress', Stage1LlmState(True, 'partial', Outcome(['llm_not_run'])));
  AssertEquals('tier-0 resolveu', 'not_run', Stage1LlmState(False, 'tier0_only', Outcome(['llm_not_run'])));
  AssertEquals('completo', 'complete', Stage1LlmState(False, 'ok', Outcome([])));
  AssertEquals('arquivos pulados não são do LLM', 'complete',
    Stage1LlmState(False, 'ok', Outcome(['files_skipped'])));
  AssertEquals('não verificadas', 'partial', Stage1LlmState(False, 'ok', Outcome(['unverified_claims'])));
  AssertEquals('orçamento', 'partial', Stage1LlmState(False, 'partial', Outcome(['budget_exhausted'])));
  AssertEquals('falhou', 'partial', Stage1LlmState(False, 'failed', Outcome(['tier_blocked', 'files_skipped'])));
  AssertEquals('erro', 'partial', Stage1LlmState(False, 'error', Outcome(['run_error'])));
  AssertEquals('motivo do LLM', 'tier_blocked', Stage1LlmReason(Outcome(['tier_blocked', 'files_skipped'])));
  AssertEquals('o 1º motivo que é do LLM', 'unverified_claims',
    Stage1LlmReason(Outcome(['files_isolated', 'unverified_claims'])));
  AssertEquals('nenhum do LLM', '', Stage1LlmReason(Outcome(['files_skipped'])));
  AssertEquals('não rodou', 'llm_not_run', Stage1LlmReason(Outcome(['llm_not_run'])));
  AssertEquals('estágio 1 inteiro', 'complete', Stage1StateOf(3, 3));
  AssertEquals('estágio 1 sem arquivos', 'complete', Stage1StateOf(0, 0));
  AssertEquals('arquivo não lido', 'partial', Stage1StateOf(2, 3));
end;

procedure TTestPhasedStage1.TestD53621ProvisionalOutcome;
var
  O: TOutcome;
begin
  O := Outcome(['harness_error']);
  Stage1AdjustOutcome(O);
  AssertEquals('fora do provisório nada muda', 'harness_error', O.Reason);
  Stage1SetProvisional(True);
  O := Outcome(['harness_error']);
  Stage1AdjustOutcome(O);
  Stage1SetProvisional(False);
  AssertEquals('provisório: o LLM ainda não respondeu', 'llm_not_run', O.Reason);
  AssertEquals(1, Length(O.Reasons));
  AssertFalse(O.Conclusive);
end;

procedure TTestPhasedStage1.TestD53621OutcomeJson;
var
  Item: TJSONObject;
  S: TSignals;
begin
  Item := TJSONObject.Create;
  try
    Stage1AddOutcome(Item, 'ok', Outcome([]));
    AssertTrue('sem estágio 1 registrado, nada', Item.Find('stage1') = nil);
  finally
    Item.Free;
  end;
  SetLength(S, 2);
  S[0] := Sig('ruff', 'S608', 'README.md', '3', 'MEDIUM');
  S[1] := Sig('ruff', 'S101', 'README.md', '4', 'LOW');
  Stage1Record('complete', 3, 3, S);
  Item := TJSONObject.Create;
  try
    Stage1AddOutcome(Item, 'partial', Outcome(['budget_exhausted', 'files_skipped']));
    AssertEquals('stage1.state', 'complete', Item.Objects['stage1'].Get('state', ''));
    AssertEquals('stage1.files_scanned', 3, Item.Objects['stage1'].Get('files_scanned', -1));
    AssertEquals('stage1.files_total', 3, Item.Objects['stage1'].Get('files_total', -1));
    AssertEquals('stage1.findings', 2, Item.Objects['stage1'].Get('findings', -1));
    AssertEquals('llm.state', 'partial', Item.Objects['llm'].Get('state', ''));
    AssertEquals('llm.reason', 'budget_exhausted', Item.Objects['llm'].Get('reason', ''));
  finally
    Item.Free;
  end;
  Stage1NoteOutcome('partial', Outcome(['budget_exhausted', 'files_skipped']));
  AssertEquals('linha do stdout',
    '- **outcome_stages:** stage1=complete findings=2 files=3/3 · llm=partial reason=budget_exhausted' + LineEnding,
    Stage1OutcomeLine);
end;

procedure TTestPhasedStage1.TestProvisionalReplacedByRename;
var
  Dir, P, Err, Body: string;
  SL: TStringList;
  St: Stat;
begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'kp-stage1-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  try
    P := IncludeTrailingPathDelimiter(Dir) + 'report.json';
    AssertTrue('1ª escrita', Stage1WriteReportFile(P, '{"v":1}', Err));
    AssertTrue('a 2ª, fora do provisório, é exclusiva e falha', not Stage1WriteReportFile(P, '{"v":2}', Err));
    DeleteFile(P);
    Stage1Record('complete', 0, 0, nil);
    SetPhasedStdoutStreaming(False);
    Stage1SetProvisional(True);
    AssertTrue('provisório', Stage1WriteReportFile(P, '{"v":"prov"}', Err));
    Stage1SetProvisional(False);
    AssertTrue('final por cima do provisório', Stage1WriteReportFile(P, '{"v":"final"}', Err));
    SL := TStringList.Create;
    try
      SL.LoadFromFile(P);
      Body := Trim(SL.Text);
    finally
      SL.Free;
    end;
    AssertEquals('o final substituiu o provisório', '{"v":"final"}', Body);
    AssertEquals(0, FpStat(P, St));
    AssertEquals('modo 0600', &600, St.st_mode and &777);
  finally
    RemoveTestTree(Dir);
  end;
end;

{ (b) o orçamento do LLM (80% do prazo) começa no fim do estágio 1; o relógio do log não muda }
procedure TTestPhasedStage1.TestFixBLlmBudgetStartsAfterStage1;
begin
  GFakeNow := 1000000;
  SetPhasedClock(@FakeClock);
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '300');
  KpSetEnv('KP_REVIEW_PHASED_BUDGET_PCT', '80');
  StartPhasedBudget;
  GFakeNow := GFakeNow + 40000;  { estágio 1 de 40 s }
  AssertEquals('o prazo da rodada já correu 40 s', 260000, PhasedDeadlineRemainingMs);
  StartPhasedLlmBudget;
  AssertEquals('o LLM ganha os 240 s inteiros', 240000, PhasedRemainingMs);
  AssertEquals('o relógio do log segue do início da rodada', 40000, PhasedElapsedMs);
  GFakeNow := GFakeNow + 100000;
  AssertEquals('100 s de LLM consumidos', 140000, PhasedRemainingMs);
  AssertEquals('o relógio do log', 140000, PhasedElapsedMs);
  GFakeNow := GFakeNow + 200000;
  AssertEquals('esgotado, nunca abaixo de 0', 0, PhasedRemainingMs);
end;

{ (b) sempre limitado pelo prazo total: um estágio 1 longo encurta o orçamento do LLM }
procedure TTestPhasedStage1.TestFixBLlmBudgetCappedByDeadline;
begin
  GFakeNow := 5000;
  SetPhasedClock(@FakeClock);
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '300');
  KpSetEnv('KP_REVIEW_PHASED_BUDGET_PCT', '80');
  StartPhasedBudget;
  GFakeNow := GFakeNow + 100000;  { estágio 1 de 100 s }
  StartPhasedLlmBudget;
  AssertEquals('o que resta do prazo, não os 240 s', 200000, PhasedRemainingMs);
  GFakeNow := GFakeNow + 250000;  { passou do prazo }
  AssertEquals('prazo vencido', 0, PhasedDeadlineRemainingMs);
  AssertEquals('orçamento vencido', 0, PhasedRemainingMs);
end;

procedure TTestPhasedStage1.TestFixBNoDeadline;
begin
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '');
  StartPhasedBudget;
  StartPhasedLlmBudget;
  AssertEquals('sem prazo, sem orçamento', -1, PhasedRemainingMs);
  AssertEquals('sem prazo', -1, PhasedDeadlineRemainingMs);
end;

{ (c) o estágio 1 completo e o LLM sem nenhuma resposta: resultado parcial, não falha }
procedure TTestPhasedStage1.TestFixCFailedWithStage1CompleteIsPartial;
begin
  Stage1Record('complete', 57, 57, nil);
  AssertEquals('failed vira partial', 'partial', Stage1RunStatus('failed'));
  AssertEquals('partial fica', 'partial', Stage1RunStatus('partial'));
  AssertEquals('ok fica', 'ok', Stage1RunStatus('ok'));
end;

procedure TTestPhasedStage1.TestFixCOtherStatusesUnchanged;
begin
  AssertEquals('sem estágio 1 registrado (base, issue)', 'failed', Stage1RunStatus('failed'));
  Stage1Record('complete', 3, 3, nil);
  AssertEquals('consentimento negado não muda', 'external_not_authorized',
    Stage1RunStatus('external_not_authorized'));
  AssertEquals('nothing_reviewed não muda', 'nothing_reviewed', Stage1RunStatus('nothing_reviewed'));
  Stage1Reset;
  Stage1Record('partial', 2, 3, nil);
  AssertEquals('estágio 1 parcial: failed fica', 'failed', Stage1RunStatus('failed'));
end;

{ D5.36-18: com o estágio 1 cortado pelo prazo, o estágio 2 não roda: llm=not_run }
procedure TTestPhasedStage1.TestD53618LlmNotRunWhenCut;
var
  O: TOutcome;
begin
  O := Outcome(['budget_exhausted']);
  Stage1Record('partial', 2, 6, nil);
  AssertEquals('sem a marca, partial', 'partial', Stage1LlmState(False, 'partial', O));
  Stage1MarkLlmNotRun;
  AssertEquals('com a marca', 'not_run', Stage1LlmState(False, 'partial', O));
  AssertEquals('o provisório continua in_progress', 'in_progress', Stage1LlmState(True, 'partial', O));
  Stage1Reset;
  AssertEquals('uma rodada nova limpa a marca', 'partial', Stage1LlmState(False, 'partial', O));
end;

initialization
  RegisterTest(TTestPhasedStage1);
end.
