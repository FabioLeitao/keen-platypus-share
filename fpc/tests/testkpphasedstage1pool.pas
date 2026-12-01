unit testkpphasedstage1pool;

{$mode objfpc}{$H+}

{ 5.36, correção da 1ª rodada real (#515): o estágio 1 em paralelo com limite (D5.36-17) e o corte pelo
  prazo (D5.36-18), na unit kpphasedstage1pool. O kp-code-review é um stub de shell com latência por
  arquivo (o primeiro é o mais lento, para a chegada diferir da ordem) que planta um JSON do semgrep e um
  do gitleaks com o próprio caminho, e registra a concorrência com mkdir atômico. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedStage1Pool = class(TTestCase)
  private
    FDir, FStub, FConc, FPeaks: string;
    function MakeFile(const Name: string): string;
    function Peak: Integer;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestParallelOfEnv;
    procedure TestD53617SameAsSerial;
    procedure TestD53617PeakIsTheLimit;
    procedure TestD53617FailureNamesLowestIndex;
    procedure TestD53617FailureMessageLikeSerial;
    procedure TestD53618DeadlineCutsInFlight;
  end;

implementation

uses
  BaseUnix, kpcommon, kpreviewtier0, kpphasedrunstate, kpphasedstage1pool, kptesttmp;

const
  StubBody =
    '#!/bin/sh' + LineEnding +
    '# o arquivo é o último argumento (o KP passa "--" antes dele)' + LineEnding +
    'for f in "$@"; do :; done' + LineEnding +
    'b=$(basename "$f")' + LineEnding +
    'mkdir "$KP_T_CONC/$$"' + LineEnding +
    'ls "$KP_T_CONC" | wc -l >>"$KP_T_PEAKS"' + LineEnding +
    'ms=${b#d}; ms=${ms%%_*}' + LineEnding +
    'sleep "$(awk "BEGIN{print $ms/1000}")"' + LineEnding +
    'rmdir "$KP_T_CONC/$$"' + LineEnding +
    'case "$b" in *_fail*) echo "falhou de propósito: $b" >&2; exit 3;; esac' + LineEnding +
    'if [ -n "${KP_CODE_REVIEW_SEMGREP_JSON:-}" ]; then' + LineEnding +
    '  printf ''{"results":[{"path":"%s","check_id":"r.x"}]}\n'' "$f" >"$KP_CODE_REVIEW_SEMGREP_JSON"' + LineEnding +
    'fi' + LineEnding +
    'if [ -n "${KP_CODE_REVIEW_GITLEAKS_JSON:-}" ]; then' + LineEnding +
    '  printf ''[{"File":"%s","RuleID":"g.x","StartLine":1}]\n'' "$f" >"$KP_CODE_REVIEW_GITLEAKS_JSON"' + LineEnding +
    'fi' + LineEnding +
    'echo "scan: $f"' + LineEnding +
    'echo "aviso: $b" >&2' + LineEnding +
    'exit 0' + LineEnding;

procedure TTestPhasedStage1Pool.SetUp;
var
  SL: TStringList;
begin
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'kp-s1pool-' + IntToStr(GetProcessID);
  RemoveTestTree(FDir);
  ForceDirectories(FDir);
  FConc := FDir + '/conc';
  ForceDirectories(FConc);
  FPeaks := FDir + '/peaks';
  FStub := FDir + '/kp-code-review-stub';
  SL := TStringList.Create;
  try
    SL.Text := StubBody;
    SL.SaveToFile(FStub);
  finally
    SL.Free;
  end;
  FpChmod(FStub, &700);
  KpSetEnv('KP_CODE_REVIEW_BIN', FStub);
  KpSetEnv('KP_T_CONC', FConc);
  KpSetEnv('KP_T_PEAKS', FPeaks);
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '');
  SetPhasedClock(nil);
  StartPhasedBudget;
end;

procedure TTestPhasedStage1Pool.TearDown;
begin
  KpSetEnv('KP_CODE_REVIEW_BIN', '');
  KpSetEnv('KP_T_CONC', '');
  KpSetEnv('KP_T_PEAKS', '');
  KpSetEnv('KP_REVIEW_PHASED_STAGE1_PARALLEL', '');
  KpSetEnv('KP_REVIEW_PHASED_DEADLINE_S', '');
  StartPhasedBudget;
  RemoveTestTree(FDir);
end;

function TTestPhasedStage1Pool.MakeFile(const Name: string): string;
var
  SL: TStringList;
begin
  Result := FDir + '/' + Name;
  SL := TStringList.Create;
  try
    SL.Text := 'x';
    SL.SaveToFile(Result);
  finally
    SL.Free;
  end;
end;

function TTestPhasedStage1Pool.Peak: Integer;
var
  SL: TStringList;
  i, N: Integer;
begin
  Result := 0;
  if not FileExists(FPeaks) then
    Exit;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(FPeaks);
    for i := 0 to SL.Count - 1 do
      if TryStrToInt(Trim(SL[i]), N) and (N > Result) then
        Result := N;
  finally
    SL.Free;
  end;
  DeleteFile(FPeaks);
end;

procedure TTestPhasedStage1Pool.TestParallelOfEnv;
var
  Def, CPUs, Code: Integer;
  NprocOut: string;
begin
  { the CPUs the OS reports (nproc), never TThread.ProcessorCount: on FPC 3.2.2/Linux it is 1, and the
    1st real run of the correction came out serial because of it }
  AssertTrue('nproc', RunCapture('nproc', [], 10000, NprocOut, Code) and (Code = 0));
  AssertTrue('nproc numérico', TryStrToInt(Trim(NprocOut), CPUs));
  Def := Stage1ParallelDefault;
  if CPUs < Def then
    Def := CPUs;
  if Def < 1 then
    Def := 1;
  AssertEquals('vazio: min(8, CPUs)', Def, Stage1ParallelOf(''));
  AssertEquals('3', 3, Stage1ParallelOf('3'));
  AssertEquals('1 reproduz a série', 1, Stage1ParallelOf('1'));
  AssertEquals('o teto', Stage1ParallelMax, Stage1ParallelOf(IntToStr(Stage1ParallelMax)));
  AssertEquals('0 é inválido', Def, Stage1ParallelOf('0'));
  AssertEquals('acima do teto é inválido', Def, Stage1ParallelOf(IntToStr(Stage1ParallelMax + 1)));
  AssertEquals('texto é inválido', Def, Stage1ParallelOf('oito'));
end;

{ D5.36-17: 6 arquivos com achados diferentes e P1 = 3 dão as mesmas saídas, o mesmo JSON do semgrep e o
  mesmo do scanner, por arquivo e juntados em ordem, que a execução em série; nenhum achado no arquivo
  errado }
procedure TTestPhasedStage1Pool.TestD53617SameAsSerial;
var
  Paths: array of string;
  Ser, Par: TStage1JobResults;
  CrAbs, Err, SemS, SemP, ScnS, ScnP: string;
  Failed, i: Integer;
  Cut: Boolean;
begin
  SetLength(Paths, 6);
  for i := 0 to 5 do
    Paths[i] := MakeFile('d' + IntToStr(600 - i * 100) + '_f' + IntToStr(i + 1) + '.py');
  AssertTrue('série', RunStage1Pool(ParamStr(0), Paths, 1, CrAbs, Ser, Failed, Cut, Err));
  AssertEquals('stub resolvido', FStub, CrAbs);
  AssertTrue('paralelo', RunStage1Pool(ParamStr(0), Paths, 3, CrAbs, Par, Failed, Cut, Err));
  AssertEquals(-1, Failed);
  AssertFalse('sem corte', Cut);
  AssertEquals(6, Length(Par));
  SemS := '';
  SemP := '';
  ScnS := '';
  ScnP := '';
  for i := 0 to 5 do
  begin
    AssertTrue('ok ' + IntToStr(i), Par[i].State = sjOk);
    AssertEquals('saída ' + IntToStr(i), Ser[i].Output, Par[i].Output);
    AssertEquals('semgrep ' + IntToStr(i), Ser[i].SemgrepJson, Par[i].SemgrepJson);
    AssertEquals('scanner ' + IntToStr(i), Ser[i].ScannerJson, Par[i].ScannerJson);
    AssertTrue('a saída é do arquivo ' + IntToStr(i), Pos('scan: ' + Paths[i], Par[i].Output) > 0);
    AssertTrue('stderr junto', Pos('aviso: ' + ExtractFileName(Paths[i]), Par[i].Output) > 0);
    AssertTrue('semgrep do arquivo ' + IntToStr(i), Pos(Paths[i], Par[i].SemgrepJson) > 0);
    AssertTrue('gitleaks do arquivo ' + IntToStr(i), Pos(Paths[i], Par[i].ScannerJson) > 0);
    if i > 0 then
      AssertEquals('nenhum achado de outro arquivo', 0, Pos(Paths[i - 1], Par[i].SemgrepJson));
    MergeSemgrepJson(SemS, Ser[i].SemgrepJson);
    MergeSemgrepJson(SemP, Par[i].SemgrepJson);
    MergeScannerJson(ScnS, Ser[i].ScannerJson);
    MergeScannerJson(ScnP, Par[i].ScannerJson);
  end;
  AssertEquals('semgrep juntado, byte a byte', SemS, SemP);
  AssertEquals('scanner juntado, byte a byte', ScnS, ScnP);
  AssertTrue('o primeiro arquivo vem primeiro', Pos(Paths[0], SemP) < Pos(Paths[5], SemP));
  AssertEquals('o KP não exporta o diretório de um filho', '', KpGetenv('KP_CODE_REVIEW_SEMGREP_JSON'));
end;

procedure TTestPhasedStage1Pool.TestD53617PeakIsTheLimit;
var
  Paths: array of string;
  R: TStage1JobResults;
  CrAbs, Err: string;
  Failed, i: Integer;
  Cut: Boolean;
  T0: QWord;
begin
  SetLength(Paths, 9);
  for i := 0 to 8 do
    Paths[i] := MakeFile('d400_p' + IntToStr(i + 1) + '.sh');
  Peak;
  T0 := GetTickCount64;
  AssertTrue(RunStage1Pool(ParamStr(0), Paths, 3, CrAbs, R, Failed, Cut, Err));
  AssertEquals('pico de 3, nunca 4', 3, Peak);
  { 3 ondas de 0,4 s; em série seriam 3,6 s }
  AssertTrue('em paralelo (' + IntToStr(GetTickCount64 - T0) + ' ms)', GetTickCount64 - T0 < 3000);
  SetLength(Paths, 2);
  AssertTrue(RunStage1Pool(ParamStr(0), Paths, 3, CrAbs, R, Failed, Cut, Err));
  AssertEquals('2 jobs: pico de 2', 2, Peak);
end;

{ D5.36-17: o arquivo de menor índice que falhou nomeia a recusa, mesmo chegando depois }
procedure TTestPhasedStage1Pool.TestD53617FailureNamesLowestIndex;
  { os 4 lugares ficam ocupados até o d falhar (50 ms contra 1,2 s dos outros): nenhum lugar livre deixa
    o e começar antes da falha, em qualquer carga razoável da máquina }
var
  Paths: array of string;
  R: TStage1JobResults;
  CrAbs, Err: string;
  Failed: Integer;
  Cut: Boolean;
begin
  SetLength(Paths, 6);
  Paths[0] := MakeFile('d1200_a.py');
  Paths[1] := MakeFile('d1500_b_fail.py');
  Paths[2] := MakeFile('d1200_c.py');
  Paths[3] := MakeFile('d50_d_fail.py');
  Paths[4] := MakeFile('d100_e.py');
  Paths[5] := MakeFile('d100_f.py');
  AssertFalse(RunStage1Pool(ParamStr(0), Paths, 4, CrAbs, R, Failed, Cut, Err));
  AssertEquals('o de menor índice', 1, Failed);
  AssertTrue(Pos('d1500_b_fail.py', Err) > 0);
  AssertFalse('falha não é corte', Cut);
  AssertTrue('nenhum arquivo novo depois da falha', R[5].State = sjNotStarted);
end;

{ D5.36-17: a mesma linha de hoje no stderr (o cano lê "kp-bin: kp-code-review falhou") }
procedure TTestPhasedStage1Pool.TestD53617FailureMessageLikeSerial;
var
  Paths: array of string;
  R: TStage1JobResults;
  CrAbs, Err, SerAbs, SerOut, SerErr: string;
  Failed, Code: Integer;
  Cut: Boolean;
begin
  SetLength(Paths, 6);
  Paths[0] := MakeFile('d50_a.py');
  Paths[1] := MakeFile('d50_b.py');
  Paths[2] := MakeFile('d50_c.py');
  Paths[3] := MakeFile('d50_d_fail.py');
  Paths[4] := MakeFile('d50_e.py');
  Paths[5] := MakeFile('d50_f.py');
  AssertFalse(RunStage1Pool(ParamStr(0), Paths, 3, CrAbs, R, Failed, Cut, Err));
  AssertEquals('o arquivo 4', 3, Failed);
  AssertFalse(RunKpBin('kp-code-review', ParamStr(0), 'KP_CODE_REVIEW_BIN', [Paths[3]], 300000, SerAbs,
    SerOut, Code, SerErr));
  AssertEquals('a mesma mensagem da execução em série', SerErr, Err);
  AssertTrue(Pos('kp-bin: kp-code-review falhou (rc=3)', Err) = 1);
end;

{ D5.36-18: o prazo acaba no meio do estágio 1: os filhos em voo morrem, nenhum novo começa, sem falha }
procedure TTestPhasedStage1Pool.TestD53618DeadlineCutsInFlight;
var
  Paths: array of string;
  R: TStage1JobResults;
  CrAbs, Err: string;
  Failed, i: Integer;
  Cut: Boolean;
  T0: QWord;
begin
  SetLength(Paths, 8);
  for i := 0 to 7 do
    Paths[i] := MakeFile('d1500_c' + IntToStr(i + 1) + '.py');
  SetPhasedBudgetMs(4000);
  T0 := GetTickCount64;
  AssertTrue('corte não é falha', RunStage1Pool(ParamStr(0), Paths, 2, CrAbs, R, Failed, Cut, Err));
  AssertTrue('acabou no prazo (' + IntToStr(GetTickCount64 - T0) + ' ms)', GetTickCount64 - T0 < 5000);
  AssertTrue('cortado', Cut);
  AssertEquals(-1, Failed);
  for i := 0 to 3 do
    AssertTrue('as duas primeiras ondas terminaram: ' + IntToStr(i), R[i].State = sjOk);
  AssertTrue('em voo, morto: 5', R[4].State = sjCut);
  AssertTrue('em voo, morto: 6', R[5].State = sjCut);
  AssertTrue('não começou: 7', R[6].State = sjNotStarted);
  AssertTrue('não começou: 8', R[7].State = sjNotStarted);
  AssertEquals('o semgrep de um cortado não entra', '', R[4].SemgrepJson);
end;

initialization
  RegisterTest(TTestPhasedStage1Pool);
end.
