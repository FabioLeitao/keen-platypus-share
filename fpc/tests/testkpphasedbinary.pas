unit testkpphasedbinary;

{$mode objfpc}{$H+}

{ Tarefa 5.38 (keen-platypus#518): um arquivo só é binário quando o git o declara assim no
  cabeçalho do diff do arquivo (`Binary files X and Y differ` ou `GIT binary patch`, antes do
  primeiro hunk). O conteúdo do diff não conta: um comentário com a frase continua texto. E o
  arquivo pulado como binário NÃO entra como cobertura incompleta no outcome (files_skipped fica
  só para os limites, como max_files e max_file_bytes). }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedBinary538 = class(TTestCase)
  published
    procedure TestD5381PhraseInContentStaysText;
    procedure TestD5381LoneCrInContentStaysText;
    procedure TestD5382GitBinaryHeaderIsBinary;
    procedure TestD5382PlanSkipsOnlyRealBinary;
    procedure TestD5383BinarySkipStaysConclusive;
  end;

implementation

uses
  kpphaseddiff, kpphasedoutcome;

const
  TextHead = 'diff --git a/src/k.pas b/src/k.pas'#10'index 1111111..2222222 100644'#10 +
    '--- a/src/k.pas'#10'+++ b/src/k.pas'#10'@@ -1,2 +1,3 @@'#10;

function SkipCode(const Name, Text: string): string;
var
  Code: string;
begin
  DiffFileSkip(Name, Text, 0, Code);
  Result := Code;
end;

function Skips(const Codes: array of string): TSkippedFiles;
var
  i: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Codes));
  for i := 0 to High(Codes) do
  begin
    Result[i].Idx := i;
    Result[i].Path := 'f' + IntToStr(i);
    Result[i].Reason := 'r';
    Result[i].Code := Codes[i];
  end;
end;

function Joined(const O: TOutcome): string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(O.Reasons) do
  begin
    if i > 0 then
      Result := Result + ',';
    Result := Result + O.Reasons[i];
  end;
end;

{ D5.38-1: a frase no conteúdo (linha +, -, de contexto ou no meio da linha) não faz um binário }
procedure TTestPhasedBinary538.TestD5381PhraseInContentStaysText;
begin
  AssertEquals('linha adicionada', '', SkipCode('src/k.pas', TextHead +
    ' x'#10'+// Binary files a/k.pas and b/k.pas differ'#10' y'#10));
  AssertEquals('linha adicionada que começa pela frase', '', SkipCode('src/k.pas', TextHead +
    '+Binary files a/k.pas and b/k.pas differ'#10));
  AssertEquals('linha removida', '', SkipCode('src/k.pas', TextHead +
    '-Binary files a/k.pas and b/k.pas differ'#10'+x'#10));
  AssertEquals('linha de contexto', '', SkipCode('src/k.pas', TextHead +
    ' Binary files a/k.pas and b/k.pas differ'#10'+x'#10));
  AssertEquals('meio da linha', '', SkipCode('src/k.pas', TextHead +
    '+  S := ''Binary files '';'#10));
  AssertEquals('GIT binary patch no conteúdo', '', SkipCode('src/k.pas', TextHead +
    '+GIT binary patch'#10));
end;

{ D5.38-1: um CR solto no conteúdo põe a frase na coluna 1 depois do hunk; continua texto }
procedure TTestPhasedBinary538.TestD5381LoneCrInContentStaysText;
begin
  AssertEquals('CR antes da frase', '', SkipCode('src/k.pas', TextHead +
    '+x'#13'Binary files a/k.pas and b/k.pas differ'#10));
  AssertEquals('CR antes do GIT binary patch', '', SkipCode('src/k.pas', TextHead +
    '+x'#13'GIT binary patch'#10));
end;

{ D5.38-2: o cabeçalho do git declara o binário: modificado, novo, removido, renomeado e --binary }
procedure TTestPhasedBinary538.TestD5382GitBinaryHeaderIsBinary;
begin
  AssertEquals('modificado', 'binary', SkipCode('img.png',
    'diff --git a/img.png b/img.png'#10'index abc1234..def5678 100644'#10 +
    'Binary files a/img.png and b/img.png differ'#10));
  AssertEquals('novo', 'binary', SkipCode('n.bin',
    'diff --git a/n.bin b/n.bin'#10'new file mode 100644'#10'index 0000000..abc1234'#10 +
    'Binary files /dev/null and b/n.bin differ'#10));
  AssertEquals('removido', 'binary', SkipCode('d.bin',
    'diff --git a/d.bin b/d.bin'#10'deleted file mode 100644'#10'index abc1234..0000000'#10 +
    'Binary files a/d.bin and /dev/null differ'#10));
  AssertEquals('renomeado', 'binary', SkipCode('n.bin',
    'diff --git a/o.bin b/n.bin'#10'similarity index 90%'#10'rename from o.bin'#10'rename to n.bin'#10 +
    'index abc1234..def5678 100644'#10'Binary files a/o.bin and b/n.bin differ'#10));
  AssertEquals('nome com espaço, entre aspas', 'binary', SkipCode('x y.bin',
    'diff --git "a/x y.bin" "b/x y.bin"'#10'index abc1234..def5678 100644'#10 +
    'Binary files "a/x y.bin" and "b/x y.bin" differ'#10));
  AssertEquals('GIT binary patch', 'binary', SkipCode('p.bin',
    'diff --git a/p.bin b/p.bin'#10'index abc1234..def5678 100644'#10'GIT binary patch'#10 +
    'literal 5'#10'Mc${NkU|`^Y0002G0RR91'#10#10'literal 0'#10'HcmV?d00001'#10));
  AssertEquals('fim de linha CRLF', 'binary', SkipCode('img.png',
    'diff --git a/img.png b/img.png'#13#10'index abc1234..def5678 100644'#13#10 +
    'Binary files a/img.png and b/img.png differ'#13#10));
  AssertEquals('o lockfile continua lockfile', 'lockfile', SkipCode('go.sum',
    'diff --git a/go.sum b/go.sum'#10'Binary files a/go.sum and b/go.sum differ'#10));
end;

{ D5.38-2: o plano do estágio 2 pula o binário de verdade e mantém o texto com a frase }
procedure TTestPhasedBinary538.TestD5382PlanSkipsOnlyRealBinary;
var
  D: TFileDiffs;
  S: TSkippedFiles;
begin
  D := SplitDiffByFile(TextHead + '+// Binary files a/k.pas and b/k.pas differ'#10 +
    'diff --git a/img.png b/img.png'#10'index abc1234..def5678 100644'#10 +
    'Binary files a/img.png and b/img.png differ'#10);
  AssertEquals(2, Length(D));
  S := PlanStage2Files(D, 10, 0);
  AssertEquals('só o binário é pulado', 1, Length(S));
  AssertEquals('img.png', S[0].Path);
  AssertEquals('binary', S[0].Code);
end;

{ D5.38-3: o binário pulado não conta como cobertura incompleta, como o lockfile; só os limites contam }
procedure TTestPhasedBinary538.TestD5383BinarySkipStaysConclusive;
var
  O: TOutcome;
begin
  O := ComputeOutcome('ok', nil, 0, 0, Skips(['binary']), 0);
  AssertTrue('binário: conclusivo', O.Conclusive);
  AssertEquals('binário: reason null', '', O.Reason);
  AssertEquals('binário: reasons vazios', '', Joined(O));
  O := ComputeOutcome('ok', nil, 0, 0, Skips(['lockfile', 'binary']), 0);
  AssertTrue('lockfile e binário: conclusivo', O.Conclusive);
  AssertEquals('lockfile e binário: reasons vazios', '', Joined(O));
  O := ComputeOutcome('ok', nil, 0, 0, Skips(['binary', 'max_files']), 0);
  AssertFalse('binário e max_files: não conclusivo', O.Conclusive);
  AssertEquals('binário e max_files: files_skipped', 'files_skipped', Joined(O));
  O := ComputeOutcome('ok', nil, 0, 0, Skips(['lockfile']), 0);
  AssertTrue('só lockfile: conclusivo', O.Conclusive);
  AssertEquals('só lockfile: reason null', '', O.Reason);
end;

initialization
  RegisterTest(TTestPhasedBinary538);
end.
