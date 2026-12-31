unit testkpphasedstage1set;

{$mode objfpc}{$H+}

{ 5.36, contracts 8 to 10 (keen-platypus#515): RunStage1ForFiles with the --set job in the pool
  (D5.36-33 to 35), the text of each file from the set JSON (D5.36-36 and 36b), the LLM budget from
  the end of stage 1 (D5.36-37) and the readable budget (D5.36-39). The kp-code-review is a shell stub
  that keeps the order of the jobs, their peak with an atomic mkdir and the list of the --set job. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedStage1Set = class(TTestCase)
  private
    FDir, FRepo, FStub, FConc, FPeaks, FOrder: string;
    function Peak: Integer;
    function Lines(const Path: string): TStringList;
    function Files(const Names: array of string): Integer;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestD53633SetJobFirstAndPeak;
    procedure TestD53634SetJobFailureRefuses;
    procedure TestD53635SetCutLeavesAllUnanswered;
    procedure TestD53635FileCutAfterSet;
    procedure TestD53636SemgrepLinesPerFile;
    procedure TestD53636FourByteCharPath;
    procedure TestD53636bGitleaksLinesPerFile;
    procedure TestD53637LlmBudgetFromEndOfStage1;
    procedure TestD53639BudgetLineAndReport;
    procedure TestD53627DiffOnlySetJobGetsRoot;
    procedure TestD53627CheckoutSetJobWithoutRoot;
    procedure TestD53630bGitleaksWithoutCommit;
    procedure TestSetFailLongIncludesReason;
  end;

implementation

uses
  BaseUnix, fpjson, kpcommon, kpreviewgrounding, kpphasedclaims, kpphasedargs, kpphasedreport, kpphasedladder,
  kpphasedrunstate, kpphasedstage1, kpphasedmatrix, kptesttmp;

const
  NL = LineEnding;
  StubBody =
    '#!/bin/sh' + NL +
    'for f in "$@"; do :; done' + NL +
    'mkdir "$KP_T_CONC/$$"' + NL +
    'ls "$KP_T_CONC" | wc -l >>"$KP_T_PEAKS"' + NL +
    'if [ "$1" = "--set" ]; then' + NL +
    '  echo "set ${KP_CODE_REVIEW_SET_SCANNERS:-none}" >>"$KP_T_ORDER"' + NL +
    '  printf ''%s\n'' "$@" >"$KP_T_DIR/set.argv"' + NL +
    '  cp "$f" "$KP_T_DIR/list.bin"' + NL +
    '  first=$(tr ''\000'' ''\n'' <"$f" | head -n 1)' + NL +
    '  sleep "$(awk "BEGIN{print ${KP_T_SET_MS:-300}/1000}")"' + NL +
    '  rmdir "$KP_T_CONC/$$"' + NL +
    '  if [ -n "${KP_T_SET_FAIL:-}" ]; then echo "conjunto falhou" >&2; exit 1; fi' + NL +
    '  if [ -n "${KP_T_SET_FAIL_LONG:-}" ]; then' + NL +
    '    for i in $(seq 1 12); do echo "linha $i antes do reason"; done' + NL +
    '    echo "[!] gitleaks: comando git ausente, pulando" >&2' + NL +
    '    exit 1' + NL +
    '  fi' + NL +
    '  [ -n "${KP_CODE_REVIEW_SEMGREP_JSON:-}" ] && printf ''{"results":[{"check_id":"s.r","path":"%s","start":{"line":3},"extra":{"severity":"ERROR","lines":"CASADO"}}],"errors":[]}\n'' "$first" >"$KP_CODE_REVIEW_SEMGREP_JSON"' + NL +
    '  [ -n "${KP_CODE_REVIEW_GITLEAKS_JSON:-}" ] && printf ''[{"RuleID":"g.r","File":"c.txt","StartLine":2,"Commit":"0123456789ab","Secret":"S3CR3T","Match":"M4TCH"},{"RuleID":"g.old","File":"docs/velho.md","StartLine":1,"Commit":"fedcba987654","Secret":"S3CR3T","Match":"M4TCH"}]\n'' >"$KP_CODE_REVIEW_GITLEAKS_JSON"' + NL +
    '  [ -z "${KP_CODE_REVIEW_RUFF_JSON:-}" ] || echo "ruff-no-conjunto" >>"$KP_T_ORDER"' + NL +
    '  echo "=== kp-code-review: --set ==="' + NL +
    '  exit 0' + NL +
    'fi' + NL +
    'b=$(basename "$f")' + NL +
    'case "$b" in slow*) sleep 8;; *) sleep 0.2;; esac' + NL +
    'rmdir "$KP_T_CONC/$$"' + NL +
    'echo "file $b ${KP_CODE_REVIEW_SET_SCANNERS:-none}" >>"$KP_T_ORDER"' + NL +
    '# the per-file mode of today (no deferred) runs gitleaks per file' + NL +
    'if [ "${KP_CODE_REVIEW_SET_SCANNERS:-}" != "deferred" ] && [ -n "${KP_CODE_REVIEW_GITLEAKS_JSON:-}" ]; then' + NL +
    '  printf ''[{"RuleID":"g.r","File":"c.txt","StartLine":2,"Commit":"0123456789ab"}]\n'' >"$KP_CODE_REVIEW_GITLEAKS_JSON"' + NL +
    'fi' + NL +
    'echo "scan: $b"' + NL +
    'echo "=== kp-code-review: fim ($b) ==="' + NL +
    'exit 0' + NL;
  EnvNames: array[0..9] of string = ('KP_CODE_REVIEW_BIN', 'KP_T_CONC', 'KP_T_PEAKS', 'KP_T_ORDER', 'KP_T_DIR',
    'KP_T_SET_MS', 'KP_T_SET_FAIL', 'KP_T_SET_FAIL_LONG', 'KP_REVIEW_PHASED_STAGE1_PARALLEL', 'KP_REVIEW_PHASED_DEADLINE_S');

var
  GFiles: TChangedFiles;
  FakeNow: QWord = 0;

function FakeClock: QWord;
begin
  Result := FakeNow;
end;

procedure PutFile(const Path, Body: string; Exec: Boolean);
var
  F: TFileStream;
begin
  F := TFileStream.Create(Path, fmCreate);
  try
    if Body <> '' then
      F.WriteBuffer(Body[1], Length(Body));
  finally
    F.Free;
  end;
  if Exec then
    FpChmod(Path, &700);
end;

function ReadAll(const Path: string): string;
var
  F: TFileStream;
begin
  Result := '';
  if not FileExists(Path) then
    Exit;
  F := TFileStream.Create(Path, fmOpenRead);
  try
    SetLength(Result, F.Size);
    if F.Size > 0 then
      F.ReadBuffer(Result[1], F.Size);
  finally
    F.Free;
  end;
end;

function CountOf(const Sub, S: string): Integer;
var
  p: Integer;
begin
  Result := 0;
  p := Pos(Sub, S);
  while p > 0 do
  begin
    Inc(Result);
    p := Pos(Sub, S, p + Length(Sub));
  end;
end;

procedure TTestPhasedStage1Set.SetUp;
var
  i: Integer;
begin
  for i := 0 to High(EnvNames) do
    KpSetEnv(EnvNames[i], '');
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'kp-s1set-' + IntToStr(GetProcessID);
  RemoveTestTree(FDir);
  ForceDirectories(FDir);
  FRepo := FDir + '/repo';
  ForceDirectories(FRepo);
  FConc := FDir + '/conc';
  ForceDirectories(FConc);
  FPeaks := FDir + '/peaks';
  FOrder := FDir + '/order';
  FStub := FDir + '/kp-code-review-stub';
  PutFile(FStub, StubBody, True);
  KpSetEnv('KP_CODE_REVIEW_BIN', FStub);
  KpSetEnv('KP_T_CONC', FConc);
  KpSetEnv('KP_T_PEAKS', FPeaks);
  KpSetEnv('KP_T_ORDER', FOrder);
  KpSetEnv('KP_T_DIR', FDir);
  SetPhasedClock(nil);
  StartPhasedBudget;
  GStage1S := -1;
end;

procedure TTestPhasedStage1Set.TearDown;
var
  i: Integer;
begin
  for i := 0 to High(EnvNames) do
    KpSetEnv(EnvNames[i], '');
  SetPhasedClock(nil);
  ResetPhasedRunState;
  StartPhasedBudget;
  GStage1S := -1;
  RemoveTestTree(FDir);
end;

function TTestPhasedStage1Set.Peak: Integer;
var
  SL: TStringList;
  i, N: Integer;
begin
  Result := 0;
  SL := Lines(FPeaks);
  try
    for i := 0 to SL.Count - 1 do
      if TryStrToInt(Trim(SL[i]), N) and (N > Result) then
        Result := N;
  finally
    SL.Free;
  end;
end;

function TTestPhasedStage1Set.Lines(const Path: string): TStringList;
begin
  Result := TStringList.Create;
  if FileExists(Path) then
    Result.LoadFromFile(Path);
end;

{ the files of the subject: a name 'gone*' is removed, a name 'missing*' is not written }
function TTestPhasedStage1Set.Files(const Names: array of string): Integer;
var
  i: Integer;
begin
  SetLength(GFiles, Length(Names));
  Result := 0;
  for i := 0 to High(Names) do
  begin
    GFiles[i].Filename := Names[i];
    GFiles[i].Status := 'modified';
    if Copy(Names[i], 1, 4) = 'gone' then
      GFiles[i].Status := 'removed'
    else if Copy(Names[i], 1, 7) <> 'missing' then
    begin
      PutFile(FRepo + '/' + Names[i], 'x' + NL, False);
      Inc(Result);
    end;
  end;
end;

{ D5.36-33: 6 files and P1 = 3: the set job starts first, the peak is 3, 7 calls (6 + 1 --set), only the
  6 per-file ones deferred, the list without the removed and the unreadable, gitleaks once }
procedure TTestPhasedStage1Set.TestD53633SetJobFirstAndPeak;
var
  J: TStage1Join;
  Order: TStringList;
  List: string;
  i: Integer;
begin
  Files(['a.txt', 'b.txt', 'c.txt', 'd.txt', 'e.txt', 'f.txt', 'gone.txt', 'missing.txt']);
  KpSetEnv('KP_REVIEW_PHASED_STAGE1_PARALLEL', '3');
  AssertTrue('estágio 1: ' + J.ErrMsg, RunStage1ForFiles('', FRepo, '', FRepo, 'PR', GFiles, True, J));
  Order := Lines(FOrder);
  try
    AssertEquals('7 chamadas: ' + Order.Text, 7, Order.Count);
    AssertEquals('o conjunto primeiro, sem deferred: ' + Order.Text, 'set none', Order[0]);
    for i := 1 to 6 do
      AssertTrue('por arquivo com deferred: ' + Order[i], Pos(' deferred', Order[i]) > 0);
  finally
    Order.Free;
  end;
  AssertEquals('pico', 3, Peak);
  List := ReadAll(FDir + '/list.bin');
  AssertEquals('6 caminhos na lista', 6, CountOf(#0, List));
  AssertEquals('sem o removido', 0, Pos('gone.txt', List));
  AssertEquals('sem o ilegível', 0, Pos('missing.txt', List));
  AssertTrue('caminhos absolutos', Pos(FRepo + '/a.txt' + #0, List) = 1);
  AssertEquals('total', 7, J.Total);
  AssertEquals('varridos', 6, J.Scanned);
  AssertEquals('textos', 6, Length(J.Texts));
  AssertEquals('gitleaks uma vez no ScanJson: ' + J.ScanJson, 1, CountOf('"g.r"', J.ScanJson));
  AssertEquals('o achado fora do conjunto no ScanJson', 1, CountOf('docs/velho.md', J.ScanJson));
  AssertTrue('o SemJson é o do conjunto: ' + J.SemJson, Pos('"s.r"', J.SemJson) > 0);
  AssertTrue('o texto de c.txt tem o gitleaks: ' + J.Texts[2], Pos('gitleaks: g.r c.txt:2 (commit 0123456)',
    J.Texts[2]) > 0);
  for i := 0 to High(J.Texts) do
  begin
    AssertEquals('nenhum texto com o histórico', 0, Pos('velho', J.Texts[i]));
    AssertEquals('nenhum texto com o segredo', 0, Pos('S3CR3T', J.Texts[i]));
    AssertEquals('nenhum texto com o trecho', 0, Pos('CASADO', J.Texts[i]));
  end;
  AssertTrue('o texto do conjunto fica no bloco: ' + J.Scanner, Pos('=== kp-code-review: --set ===', J.Scanner) > 0);
  AssertTrue('o removido no bloco', Pos('[kp-review-phased: gone.txt removido no PR, pulando scanner]', J.Scanner) > 0);
end;

{ D5.36-34: the set job exits 1: stage1_failed with the kp-bin line naming --set }
procedure TTestPhasedStage1Set.TestD53634SetJobFailureRefuses;
var
  J: TStage1Join;
begin
  Files(['a.txt', 'b.txt']);
  KpSetEnv('KP_T_SET_FAIL', '1');
  AssertFalse('falha', RunStage1ForFiles('', FRepo, '', FRepo, 'PR', GFiles, False, J));
  AssertTrue('linha kp-bin: ' + J.ErrMsg, Pos('kp-bin: kp-code-review falhou (rc=1) arquivo `--set`', J.ErrMsg) = 1);
end;

{ #533: the set job fails with >8 lines before a [!] reason line; ErrMsg must include that line }
procedure TTestPhasedStage1Set.TestSetFailLongIncludesReason;
var
  J: TStage1Join;
begin
  Files(['a.txt', 'b.txt']);
  KpSetEnv('KP_T_SET_FAIL_LONG', '1');
  AssertFalse('falha longa', RunStage1ForFiles('', FRepo, '', FRepo, 'PR', GFiles, False, J));
  AssertTrue('linha kp-bin: ' + J.ErrMsg, Pos('kp-bin: kp-code-review falhou (rc=1) arquivo `--set`', J.ErrMsg) = 1);
  AssertTrue('reason no ErrMsg: ' + J.ErrMsg, Pos('[!] gitleaks: comando git ausente, pulando', J.ErrMsg) > 0);
end;

{ D5.36-35: the deadline ends with the set job in flight: no file counts as scanned }
procedure TTestPhasedStage1Set.TestD53635SetCutLeavesAllUnanswered;
var
  J: TStage1Join;
  i: Integer;
begin
  Files(['a.txt', 'b.txt', 'c.txt']);
  KpSetEnv('KP_T_SET_MS', '8000');
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '2');
  StartPhasedBudget;
  AssertTrue('corte não é falha: ' + J.ErrMsg, RunStage1ForFiles('', FRepo, '', FRepo, 'PR', GFiles, False, J));
  AssertTrue('cortado', J.Cut);
  AssertEquals('varridos', 0, J.Scanned);
  AssertEquals('sem resposta', 3, Length(J.Unans));
  for i := 0 to High(J.Unans) do
  begin
    AssertEquals('estágio', 'stage1', J.Unans[i].Stage);
    AssertEquals('motivo', 'budget_exhausted', J.Unans[i].Reason);
  end;
  AssertEquals('state', 'partial', Stage1StateOf(J.Scanned, J.Total));
end;

{ D5.36-35: the deadline ends after the set job: only the file without a finished child is unanswered }
procedure TTestPhasedStage1Set.TestD53635FileCutAfterSet;
var
  J: TStage1Join;
begin
  Files(['a.txt', 'slow.txt', 'c.txt']);
  KpSetEnv('KP_T_SET_MS', '0');
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '2');
  StartPhasedBudget;
  AssertTrue('corte não é falha: ' + J.ErrMsg, RunStage1ForFiles('', FRepo, '', FRepo, 'PR', GFiles, False, J));
  AssertTrue('cortado', J.Cut);
  AssertEquals('varridos', 2, J.Scanned);
  AssertEquals('sem resposta', 1, Length(J.Unans));
  AssertEquals('o lento', 'slow.txt', J.Unans[0].Target);
end;

const
  SemTwoInA =
    '{"results":[' +
    '{"check_id":"r.one","path":"/r/A.txt","start":{"line":3},"extra":{"severity":"ERROR","lines":"CASADO-1"}},' +
    '{"check_id":"r.c","path":"/r/C.txt","start":{"line":1},"extra":{"severity":"INFO","lines":"CASADO-C"}},' +
    '{"check_id":"r.two","path":"/r/A.txt","start":{"line":9},"extra":{"severity":"WARNING","lines":"CASADO-2"}}' +
    '],"errors":[]}';

{ D5.36-36: A gets its 2 semgrep lines (never the matched text), B gets 'nenhum achado' }
procedure TTestPhasedStage1Set.TestD53636SemgrepLinesPerFile;
var
  A, B: string;
begin
  A := Stage1SetFileText('filho A' + NL, 'A.txt', '/r/A.txt', SemTwoInA, '');
  B := Stage1SetFileText('filho B' + NL, 'B.txt', '/r/B.txt', SemTwoInA, '');
  AssertEquals('o texto do filho primeiro', 1, Pos('filho A' + NL, A));
  AssertTrue(A, Pos('semgrep: ERROR A.txt:3 r.one' + NL, A) > 0);
  AssertTrue(A, Pos('semgrep: WARNING A.txt:9 r.two' + NL, A) > 0);
  AssertEquals('2 linhas em A', 2, CountOf('semgrep: ', A));
  AssertEquals('sem o trecho', 0, Pos('CASADO', A));
  AssertEquals('sem o de C', 0, Pos('r.c', A));
  AssertTrue(B, Pos('semgrep: nenhum achado' + NL, B) > 0);
  AssertEquals('1 linha em B', 1, CountOf('semgrep: ', B));
end;

procedure TTestPhasedStage1Set.TestD53636FourByteCharPath;
const
  Smile = #$F0#$9F#$98#$80;
var
  A, Sem: string;
begin
  Sem := '{"results":[{"check_id":"r.u","path":"/r/' + Smile + '.txt","start":{"line":2},' +
    '"extra":{"severity":"ERROR","lines":"x"}}]}';
  A := Stage1SetFileText('', Smile + '.txt', '/r/' + Smile + '.txt', Sem, '');
  AssertTrue('bytes iguais: ' + A, Pos('semgrep: ERROR ' + Smile + '.txt:2 r.u' + NL, A) > 0);
end;

{ D5.36-36b: the gitleaks finding of A goes to A; B says none; the history (docs/velho.md) and the
  Secret/Match go to no text }
procedure TTestPhasedStage1Set.TestD53636bGitleaksLinesPerFile;
const
  Gl = '[{"RuleID":"g.a","File":"A.txt","StartLine":4,"Commit":"abcdef0123","Secret":"S3CR3T","Match":"M4TCH"},' +
    '{"RuleID":"g.old","File":"docs/velho.md","StartLine":1,"Commit":"fedcba9876","Secret":"S3CR3T","Match":"M4TCH"}]';
var
  A, B: string;
begin
  A := Stage1SetFileText('', 'A.txt', '/r/A.txt', '', Gl);
  B := Stage1SetFileText('', 'B.txt', '/r/B.txt', '', Gl);
  AssertTrue(A, Pos('gitleaks: g.a A.txt:4 (commit abcdef0)' + NL, A) > 0);
  AssertTrue(B, Pos('gitleaks: nenhum achado neste arquivo' + NL, B) > 0);
  AssertEquals('histórico fora de A', 0, Pos('velho', A));
  AssertEquals('histórico fora de B', 0, Pos('velho', B));
  AssertEquals('sem Secret', 0, Pos('S3CR3T', A + B));
  AssertEquals('sem Match', 0, Pos('M4TCH', A + B));
end;

{ D5.36-37: a stage 1 of 200 s under a deadline of 300 s leaves 100 s to the LLM (the --pr and the
  --base both run stage 1 through RunStage1ForFiles) }
procedure TTestPhasedStage1Set.TestD53637LlmBudgetFromEndOfStage1;
var
  J: TStage1Join;
begin
  SetLength(GFiles, 0);
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '300');
  FakeNow := 1000;
  SetPhasedClock(@FakeClock);
  StartPhasedBudget;
  FakeNow := 201000;
  AssertTrue('estágio 1 vazio: ' + J.ErrMsg, RunStage1ForFiles('', FRepo, '', FRepo, 'PR', GFiles, False, J));
  AssertEquals('restante do LLM', 100000, PhasedRemainingMs);
end;

{ D5.36-39: stage1_s and llm_elapsed_s in the report, elapsed_s unchanged, the stdout line of contract
  10, ComparableBody still ignores it; with no LLM start the line is the one of today }
procedure TTestPhasedStage1Set.TestD53639BudgetLineAndReport;
var
  Mx: TPhasedMatrixRun;
  Claims: TClaims;
  Verdicts: array of TVerdict;
  P, S: TStrArr;
  D: TJSONData;
  B: TJSONObject;
  L, Other: string;
  Ex: TPhasedReportExtras;
begin
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '300');
  FakeNow := 1000;
  SetPhasedClock(@FakeClock);
  StartPhasedBudget;
  FakeNow := 61000;
  FreezePhasedElapsed;
  AssertEquals('sem LLM: a linha de hoje', '- orçamento: 60s de 240s (80% de 300s)' + NL, PhasedRunLines('', nil));
  FakeNow := 201000;
  GStage1S := 200;
  StartPhasedLlmBudget;
  FakeNow := 261000;
  FreezePhasedElapsed;
  AssertEquals('elapsed_s', 260, GRunElapsedS);
  AssertEquals('llm_elapsed_s', 60, GLlmElapsedS);
  L := PhasedRunLines('', nil);
  AssertEquals('a linha nova',
    '- orçamento: 60s de 240s do LLM (80% de 300s); estágio 1: 200s, fora do orçamento' + NL, L);
  GBudgetExhausted := True;
  AssertEquals('esgotado',
    '- orçamento: 60s de 240s do LLM (80% de 300s); estágio 1: 200s, fora do orçamento; esgotado' + NL,
    PhasedRunLines('', nil));
  Other := '- orçamento: 9s de 240s do LLM (80% de 300s); estágio 1: 12s, fora do orçamento' + NL;
  AssertEquals('ComparableBody ignora a linha', ComparableBody('## Phased result' + NL + L + 'x' + NL),
    ComparableBody('## Phased result' + NL + Other + 'x' + NL));
  Mx := Default(TPhasedMatrixRun);
  Mx.Mode := pmmPr;
  Mx.SubjectRef := '1';
  Mx.Repo := 'o/r';
  Mx.PassID := 'p';
  Claims := nil;
  Verdicts := nil;
  P := nil;
  S := nil;
  Ex := Default(TPhasedReportExtras);
  Ex.Stage2Ran := True;
  GCallsOn := True;
  D := GetJSON(BuildPhasedReviewReportJSONEx(Mx, 'ok', 1, 0, 0, 0, 0, Claims, Verdicts, P, S, Ex));
  try
    B := TJSONObject(D).Objects['budget'];
    AssertEquals('stage1_s', 200, B.Get('stage1_s', -1));
    AssertEquals('llm_elapsed_s', 60, B.Get('llm_elapsed_s', -1));
    AssertEquals('elapsed_s', 260, B.Get('elapsed_s', -1));
  finally
    D.Free;
    GCallsOn := False;
  end;
end;

{ D5.36-27 (contract 8, revision of 02/dez): with --diff-only the set job takes --root <S1Root> }
procedure TTestPhasedStage1Set.TestD53627DiffOnlySetJobGetsRoot;
var
  J: TStage1Join;
  A: string;
begin
  Files(['a.txt', 'b.txt']);
  AssertTrue('estágio 1: ' + J.ErrMsg, RunStage1ForFiles('', FRepo, '', FRepo, 'PR', GFiles, True, J));
  A := ReadAll(FDir + '/set.argv');
  AssertTrue('--root no job 0: ' + A, Pos('--set' + NL + '--root' + NL + FRepo + NL + '--' + NL, A) = 1);
  AssertEquals('varridos', 2, J.Scanned);
end;

{ D5.36-27: with a checkout the set job goes without --root }
procedure TTestPhasedStage1Set.TestD53627CheckoutSetJobWithoutRoot;
var
  J: TStage1Join;
  A: string;
begin
  Files(['a.txt']);
  AssertTrue('estágio 1: ' + J.ErrMsg, RunStage1ForFiles('', FRepo, '', FRepo, 'PR', GFiles, False, J));
  A := ReadAll(FDir + '/set.argv');
  AssertTrue('job 0: ' + A, Pos('--set' + NL, A) = 1);
  AssertEquals('sem --root: ' + A, 0, Pos('--root', A));
end;

{ D5.36-30b: an absolute File relativized to the root, and no (commit …) with an empty Commit }
procedure TTestPhasedStage1Set.TestD53630bGitleaksWithoutCommit;
const
  Gl = '[{"RuleID":"g.d","File":"/r/sub/A.txt","StartLine":4,"Commit":"","Secret":"REDACTED","Match":"REDACTED"}]';
var
  A: string;
begin
  A := Stage1SetFileText('', 'sub/A.txt', '/r/sub/A.txt', '', Gl);
  AssertTrue(A, Pos('gitleaks: g.d sub/A.txt:4' + NL, A) > 0);
  AssertEquals(A, 0, Pos('(commit', A));
end;

initialization
  RegisterTest(TTestPhasedStage1Set);
end.
