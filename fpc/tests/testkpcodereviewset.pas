unit testkpcodereviewset;

{$mode objfpc}{$H+}

{ 5.36, contract 7 (keen-platypus#515): kp-code-review --set and the deferred per-file mode
  (D5.36-28 to 32). semgrep, gitleaks, ruff and bandit are shell stubs that count their calls with an
  atomic mkdir and keep their argv; git is a wrapper that counts the bare clones and runs /usr/bin/git.
  The fixture repository is a git init in a private dir. No real scanner, no network. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestCodeReviewSet = class(TTestCase)
  private
    FDir, FBin, FLog, FRepo, FList: string;
    FCode: Integer;
    FGen: Integer;
    FSaved: TStringList;
    procedure SaveEnv(const Names: array of string);
    procedure Trust(On: Boolean);
    function Calls(const Kind: string): Integer;
    function Argv(const Kind: string; N: Integer): string;
    function RepoFile(const Name: string): string;
    procedure WriteList(const Paths: array of string);
    function RunSet(out TextOut, TextErr: string): Integer;
    procedure ClearLog;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestD53628OnePerGroupInOrder;
    procedure TestD53628OnlyDefaultIsOneCall;
    procedure TestD53629TrustedGitleaksOnce;
    procedure TestD53629UntrustedDetectPerFile;
    procedure TestD53630Refusals;
    procedure TestD53630NewlineNameIsOneFile;
    procedure TestD53631SemgrepFailure;
    procedure TestD53631GitleaksFailure;
    procedure TestD53632DeferredSkipsSetScanners;
    procedure TestD53632OtherValueIsToday;
    procedure TestD53630bRootWithoutGit;
    procedure TestD53630bRootRefusals;
  end;

implementation

uses
  BaseUnix, fpjson, kpcommon, kpcodereview, kpcodereviewset, kpsecuretemp, kpphasedstage1;

const
  NL = LineEnding;
  SemgrepStub =
    '#!/bin/sh' + NL +
    'n=1; while ! mkdir "$KP_T_LOG/sem.$n" 2>/dev/null; do n=$((n+1)); done' + NL +
    'for a in "$@"; do printf ''%s\n'' "$a"; done >"$KP_T_LOG/sem.$n/argv"' + NL +
    'out=""; list=""' + NL +
    'for a in "$@"; do case "$a" in --json-output=*) out=${a#--json-output=};; /*) list="$a' + NL +
    '$list";; esac; done' + NL +
    '# the results come out in the reverse order of the files, so the KP must sort them by the list' + NL +
    'if [ -n "$out" ]; then' + NL +
    '  { printf ''{"results":[''; printf ''%s'' "$list" | { sep=""; while IFS= read -r f; do' + NL +
    '    [ -n "$f" ] || continue' + NL +
    '    printf ''%s{"check_id":"r.%s","path":"%s","start":{"line":1},"extra":{"severity":"WARNING","lines":"CASADO"}}'' "$sep" "$(basename "$f")" "$f"; sep=","' + NL +
    '  done; }; printf ''],"errors":[]}\n''; } >"$out"' + NL +
    'fi' + NL +
    'exit "${KP_T_SEM_EXIT:-0}"' + NL;
  GitleaksStub =
    '#!/bin/sh' + NL +
    'if [ "$1" = "--help" ]; then printf ''Usage:\n  gitleaks [command]\n\nAvailable Commands:\n  dir\n  git\n  help\n''; exit 0; fi' + NL +
    'n=1; while ! mkdir "$KP_T_LOG/gl.$n" 2>/dev/null; do n=$((n+1)); done' + NL +
    'for a in "$@"; do printf ''%s\n'' "$a"; done >"$KP_T_LOG/gl.$n/argv"' + NL +
    'rp=""; prev=""; for a in "$@"; do [ "$prev" = "--report-path" ] && rp="$a"; prev="$a"; done' + NL +
    'file=a.txt; commit=0123456789ab; if [ "$1" = "dir" ]; then file="$2/c.txt"; commit=""; fi' + NL +
    'if [ -n "$rp" ]; then printf ''[{"RuleID":"g.%s","File":"%s","StartLine":2,"Commit":"%s","Secret":"REDACTED","Match":"REDACTED"}]\n'' "$1" "$file" "$commit" >"$rp"; fi' + NL +
    'exit "${KP_T_GL_EXIT:-0}"' + NL;
  GitWrapper =
    '#!/bin/sh' + NL +
    'if [ "$1" = "clone" ]; then n=1; while ! mkdir "$KP_T_LOG/clone.$n" 2>/dev/null; do n=$((n+1)); done; fi' + NL +
    'case " $* " in *" rev-parse "*) n=1; while ! mkdir "$KP_T_LOG/rev.$n" 2>/dev/null; do n=$((n+1)); done;; esac' + NL +
    'exec /usr/bin/git "$@"' + NL;
  ToolStub =
    '#!/bin/sh' + NL +
    'k=$(basename "$0"); n=1; while ! mkdir "$KP_T_LOG/$k.$n" 2>/dev/null; do n=$((n+1)); done' + NL +
    'exit 0' + NL;
  EnvNames: array[0..12] of string = ('PATH', 'KP_T_LOG', 'KP_T_SEM_EXIT', 'KP_T_GL_EXIT',
    'KP_CODE_REVIEW_GITLEAKS_BIN', 'KP_CODE_REVIEW_SEMGREP_JSON', 'KP_CODE_REVIEW_GITLEAKS_JSON',
    'KP_CODE_REVIEW_SECRET_TRUST', 'KP_CODE_REVIEW_SECRET_READY', 'KP_CODE_REVIEW_GITLEAKS_CONFIG',
    'KP_CODE_REVIEW_GITLEAKS_IGNORE', 'KP_CODE_REVIEW_SEMGREP_EXCLUDES', 'KP_CODE_REVIEW_SET_SCANNERS');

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

function GitOk(const Dir: string; const Args: array of string): Boolean;
var
  A: array of string;
  i, Code: Integer;
  OutS: string;
begin
  SetLength(A, Length(Args) + 6);
  A[0] := '-C';
  A[1] := Dir;
  A[2] := '-c';
  A[3] := 'user.email=t@test.local';
  A[4] := '-c';
  A[5] := 'user.name=t';
  for i := 0 to High(Args) do
    A[6 + i] := Args[i];
  Result := RunCapture('/usr/bin/git', A, 20000, OutS, Code) and (Code = 0);
end;

procedure TTestCodeReviewSet.SaveEnv(const Names: array of string);
var
  i: Integer;
begin
  for i := 0 to High(Names) do
    FSaved.Values[Names[i]] := KpGetenv(Names[i]) + '|';
end;

procedure TTestCodeReviewSet.SetUp;
var
  Err: string;
begin
  FSaved := TStringList.Create;
  SaveEnv(EnvNames);
  AssertTrue(MakePrivateTempDir('kp-crset-', FDir, Err));
  FBin := FDir + '/bin';
  FLog := FDir + '/log';
  FRepo := FDir + '/repo';
  FList := FDir + '/list';
  ForceDirectories(FBin);
  ForceDirectories(FLog);
  ForceDirectories(FRepo);
  PutFile(FBin + '/semgrep', SemgrepStub, True);
  PutFile(FBin + '/gitleaks', GitleaksStub, True);
  PutFile(FBin + '/git', GitWrapper, True);
  PutFile(FBin + '/ruff', ToolStub, True);
  PutFile(FBin + '/bandit', ToolStub, True);
  PutFile(FDir + '/gl.toml', 'title = "t"' + NL, False);
  PutFile(FDir + '/gl.ignore', '', False);
  AssertTrue(GitOk(FRepo, ['init', '-q']));
  PutFile(FRepo + '/a.rs', 'fn main() {}' + NL, False);
  PutFile(FRepo + '/b.py', 'x = 1' + NL, False);
  PutFile(FRepo + '/c.txt', 'c' + NL, False);
  PutFile(FRepo + '/d.md', 'd' + NL, False);
  PutFile(FRepo + '/e.go', 'package e' + NL, False);
  PutFile(FRepo + '/f.sh', 'echo f' + NL, False);
  AssertTrue(GitOk(FRepo, ['add', '.']));
  AssertTrue(GitOk(FRepo, ['commit', '-q', '-m', 'base']));
  KpSetEnv('PATH', FBin + ':/usr/bin:/bin');
  KpSetEnv('KP_T_LOG', FLog);
  KpSetEnv('KP_T_SEM_EXIT', '');
  KpSetEnv('KP_T_GL_EXIT', '');
  KpSetEnv('KP_CODE_REVIEW_GITLEAKS_BIN', FBin + '/gitleaks');
  KpSetEnv('KP_CODE_REVIEW_SEMGREP_JSON', FDir + '/sem.json');
  KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', FDir + '/gl.json');
  KpSetEnv('KP_CODE_REVIEW_SET_SCANNERS', '');
  Trust(True);
end;

procedure TTestCodeReviewSet.TearDown;
var
  i: Integer;
  V: string;
begin
  for i := 0 to FSaved.Count - 1 do
  begin
    V := FSaved.ValueFromIndex[i];
    KpSetEnv(FSaved.Names[i], Copy(V, 1, Length(V) - 1));
  end;
  FSaved.Free;
  RemovePrivateTempDir(FDir);
end;

procedure TTestCodeReviewSet.Trust(On: Boolean);
begin
  if On then
  begin
    KpSetEnv('KP_CODE_REVIEW_SECRET_TRUST', '1');
    KpSetEnv('KP_CODE_REVIEW_SECRET_READY', '1');
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_CONFIG', FDir + '/gl.toml');
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_IGNORE', FDir + '/gl.ignore');
    KpSetEnv('KP_CODE_REVIEW_SEMGREP_EXCLUDES', 'vendor/' + NL);
  end
  else
  begin
    KpSetEnv('KP_CODE_REVIEW_SECRET_TRUST', '');
    KpSetEnv('KP_CODE_REVIEW_SECRET_READY', '');
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_CONFIG', '');
    KpSetEnv('KP_CODE_REVIEW_GITLEAKS_IGNORE', '');
    KpSetEnv('KP_CODE_REVIEW_SEMGREP_EXCLUDES', '');
  end;
end;

function TTestCodeReviewSet.Calls(const Kind: string): Integer;
begin
  Result := 0;
  while DirectoryExists(FLog + '/' + Kind + '.' + IntToStr(Result + 1)) do
    Inc(Result);
end;

function TTestCodeReviewSet.Argv(const Kind: string; N: Integer): string;
begin
  Result := ReadAll(FLog + '/' + Kind + '.' + IntToStr(N) + '/argv');
end;

{ a fresh log dir per phase: RemoveTestTree only removes kp-* entries right under the temp dir }
procedure TTestCodeReviewSet.ClearLog;
begin
  Inc(FGen);
  FLog := FDir + '/log' + IntToStr(FGen);
  ForceDirectories(FLog);
  KpSetEnv('KP_T_LOG', FLog);
end;

function TTestCodeReviewSet.RepoFile(const Name: string): string;
begin
  Result := FRepo + '/' + Name;
end;

procedure TTestCodeReviewSet.WriteList(const Paths: array of string);
var
  S: string;
  i: Integer;
begin
  S := '';
  for i := 0 to High(Paths) do
    S := S + Paths[i] + #0;
  PutFile(FList, S, False);
end;

function TTestCodeReviewSet.RunSet(out TextOut, TextErr: string): Integer;
begin
  RunCodeReviewSet(['--set', '--', FList], TextOut, TextErr, Result);
end;

function SemArgsOf(const Pack: string; const Files: array of string; const JsonOut: string): string;
var
  i: Integer;
begin
  Result := '--metrics=off' + NL + '--config=p/' + Pack + NL + '--config=p/secrets' + NL + '--quiet' + NL +
    '--x-ignore-semgrepignore-files' + NL + '--exclude=vendor/' + NL;
  for i := 0 to High(Files) do
    Result := Result + Files[i] + NL;
  if JsonOut <> '' then
    Result := Result + '--json-output=' + JsonOut + NL;
end;

{ D5.36-28: 6 files (1 .rs, 1 .py, 4 others), 3 calls in the order rust, python, default, each with the
  trusted arguments of today and its files in list order; results by the index in the list }
procedure TTestCodeReviewSet.TestD53628OnePerGroupInOrder;
var
  OutT, ErrT, A: string;
  D: TJSONData;
  R: TJSONArray;
  i: Integer;
  Want: array[0..5] of string;
begin
  Want[0] := RepoFile('c.txt');
  Want[1] := RepoFile('b.py');
  Want[2] := RepoFile('d.md');
  Want[3] := RepoFile('a.rs');
  Want[4] := RepoFile('e.go');
  Want[5] := RepoFile('f.sh');
  WriteList(Want);
  AssertEquals('saída: ' + ErrT + OutT, 0, RunSet(OutT, ErrT));
  AssertEquals('chamadas do semgrep', 3, Calls('sem'));
  A := Argv('sem', 1);
  AssertEquals('1ª chamada: rust', 1, Pos('--metrics=off' + NL + '--config=p/rust' + NL, A));
  AssertTrue('argv do rust: ' + A, Pos(SemArgsOf('rust', [Want[3]], ''), A) = 1);
  A := Argv('sem', 2);
  AssertTrue('argv do python: ' + A, Pos(SemArgsOf('python', [Want[1]], ''), A) = 1);
  A := Argv('sem', 3);
  AssertTrue('argv do default: ' + A, Pos(SemArgsOf('default', [Want[0], Want[2], Want[4], Want[5]], ''), A) = 1);
  AssertTrue('texto: ' + OutT, Pos('=== kp-code-review: --set (6 arquivos) ===', OutT) = 1);
  AssertTrue('seção rust: ' + OutT, Pos('--- semgrep p/rust + p/secrets', OutT) > 0);
  AssertTrue('fim: ' + OutT, Pos('=== kp-code-review: fim (--set) ===', OutT) > 0);
  D := GetJSON(ReadAll(FDir + '/sem.json'));
  try
    R := TJSONObject(D).Arrays['results'];
    AssertEquals('resultados', 6, R.Count);
    for i := 0 to 5 do
      AssertEquals('resultado ' + IntToStr(i), Want[i], TJSONObject(R.Items[i]).Get('path', ''));
  finally
    D.Free;
  end;
end;

procedure TTestCodeReviewSet.TestD53628OnlyDefaultIsOneCall;
var
  OutT, ErrT: string;
begin
  WriteList([RepoFile('c.txt'), RepoFile('d.md')]);
  AssertEquals('saída: ' + ErrT + OutT, 0, RunSet(OutT, ErrT));
  AssertEquals('chamadas do semgrep', 1, Calls('sem'));
  AssertTrue(Argv('sem', 1), Pos(SemArgsOf('default', [RepoFile('c.txt'), RepoFile('d.md')], ''),
    Argv('sem', 1)) = 1);
end;

{ D5.36-29: trusted, 1 git clone --bare and 1 gitleaks git ., with the argv of today }
procedure TTestCodeReviewSet.TestD53629TrustedGitleaksOnce;
var
  OutT, ErrT, A: string;
begin
  WriteList([RepoFile('c.txt'), RepoFile('b.py'), RepoFile('d.md')]);
  AssertEquals('saída: ' + ErrT + OutT, 0, RunSet(OutT, ErrT));
  AssertEquals('clones bare', 1, Calls('clone'));
  AssertEquals('gitleaks git', 1, Calls('gl'));
  A := Argv('gl', 1);
  AssertEquals('argv do gitleaks', 'git' + NL + '.' + NL + '-c' + NL + FDir + '/gl.toml' + NL + '-i' + NL +
    FDir + '/gl.ignore' + NL + '--no-banner' + NL + '--redact' + NL + '--exit-code' + NL + '1' + NL +
    '--report-format' + NL + 'json' + NL + '--report-path' + NL + FDir + '/gl.json' + NL, A);
  AssertTrue('seção do gitleaks: ' + OutT, Pos('--- gitleaks ---', OutT) > 0);
  AssertTrue('JSON do gitleaks', Pos('"g.git"', ReadAll(FDir + '/gl.json')) > 0);
end;

{ D5.36-29: untrusted, 1 detect --no-git per file, in list order, and one JSON document }
procedure TTestCodeReviewSet.TestD53629UntrustedDetectPerFile;
var
  OutT, ErrT: string;
  D: TJSONData;
begin
  Trust(False);
  WriteList([RepoFile('d.md'), RepoFile('c.txt')]);
  AssertEquals('saída: ' + ErrT + OutT, 0, RunSet(OutT, ErrT));
  AssertEquals('clones bare', 0, Calls('clone'));
  AssertEquals('detect por arquivo', 2, Calls('gl'));
  AssertTrue(Argv('gl', 1), Pos('detect' + NL + '--no-git' + NL + '--redact' + NL + '-s' + NL + RepoFile('d.md') + NL,
    Argv('gl', 1)) = 1);
  AssertTrue(Argv('gl', 2), Pos('-s' + NL + RepoFile('c.txt') + NL, Argv('gl', 2)) > 0);
  D := GetJSON(ReadAll(FDir + '/gl.json'));
  try
    AssertTrue('um vetor só', D is TJSONArray);
    AssertEquals('um achado por arquivo', 2, TJSONArray(D).Count);
  finally
    D.Free;
  end;
end;

{ D5.36-30: a relative path, a missing one, a directory, another toplevel or an empty list is a usage
  refusal (exit 2) with no call to the stubs }
procedure TTestCodeReviewSet.TestD53630Refusals;
var
  OutT, ErrT, Other: string;
  Code: Integer;

  procedure Refused(const What: string);
  begin
    ClearLog;
    AssertEquals(What + ': saída', 2, RunSet(OutT, ErrT));
    AssertTrue(What + ': mensagem ' + ErrT, Pos('kp-code-review: --set: ', ErrT) = 1);
    AssertEquals(What + ': semgrep', 0, Calls('sem'));
    AssertEquals(What + ': gitleaks', 0, Calls('gl'));
    AssertEquals(What + ': clone', 0, Calls('clone'));
  end;

begin
  Other := FDir + '/other';
  ForceDirectories(Other);
  AssertTrue(GitOk(Other, ['init', '-q']));
  PutFile(Other + '/z.txt', 'z' + NL, False);
  WriteList([RepoFile('c.txt'), 'repo/d.md']);
  Refused('relativo');
  WriteList([RepoFile('c.txt'), RepoFile('nao-existe.txt')]);
  Refused('inexistente');
  ForceDirectories(RepoFile('sub'));
  WriteList([RepoFile('sub')]);
  Refused('diretório');
  WriteList([RepoFile('c.txt'), Other + '/z.txt']);
  Refused('outro toplevel');
  WriteList([]);
  Refused('lista vazia');
  ClearLog;
  RunCodeReviewSet(['--set'], OutT, ErrT, Code);
  AssertEquals('sem lista: saída', 2, Code);
  AssertEquals('sem lista: semgrep', 0, Calls('sem'));
end;

procedure TTestCodeReviewSet.TestD53630NewlineNameIsOneFile;
var
  OutT, ErrT, Odd: string;
begin
  Odd := RepoFile('x' + #10 + 'y.txt');
  PutFile(Odd, 'n' + NL, False);
  WriteList([Odd]);
  AssertEquals('saída: ' + ErrT + OutT, 0, RunSet(OutT, ErrT));
  AssertTrue('um arquivo: ' + OutT, Pos('=== kp-code-review: --set (1 arquivos) ===', OutT) = 1);
  AssertEquals('semgrep', 1, Calls('sem'));
  AssertTrue('o nome inteiro no argv', Pos(Odd + NL, Argv('sem', 1)) > 0);
end;

{ D5.36-31: semgrep exit 2 in trusted mode is ExitCRFail with the line of today }
procedure TTestCodeReviewSet.TestD53631SemgrepFailure;
var
  OutT, ErrT: string;
begin
  KpSetEnv('KP_T_SEM_EXIT', '2');
  WriteList([RepoFile('c.txt')]);
  AssertEquals('saída: ' + OutT, ExitCRFail, RunSet(OutT, ErrT));
  AssertTrue(OutT, Pos('[!] semgrep: falhou', OutT) > 0);
end;

procedure TTestCodeReviewSet.TestD53631GitleaksFailure;
var
  OutT, ErrT: string;
begin
  KpSetEnv('KP_T_GL_EXIT', '2');
  WriteList([RepoFile('c.txt')]);
  AssertEquals('saída: ' + OutT, ExitCRFail, RunSet(OutT, ErrT));
  AssertTrue(OutT, Pos('gitleaks: exit 2', OutT) > 0);
end;

{ D5.36-32: deferred, kp-code-review <file.py> calls neither semgrep nor gitleaks, says so in [i] lines,
  and ruff and bandit run as today }
procedure TTestCodeReviewSet.TestD53632DeferredSkipsSetScanners;
var
  OutT, ErrT: string;
  Code: Integer;
begin
  KpSetEnv('KP_CODE_REVIEW_SET_SCANNERS', 'deferred');
  RunCodeReview(['--', RepoFile('b.py')], OutT, ErrT, Code);
  AssertEquals('saída: ' + OutT, 0, Code);
  AssertEquals('semgrep', 0, Calls('sem'));
  AssertEquals('gitleaks', 0, Calls('gl'));
  AssertTrue('ruff roda', Calls('ruff') >= 1);
  AssertTrue('bandit roda', Calls('bandit') >= 1);
  AssertTrue(OutT, Pos('[i] semgrep: roda uma vez sobre o conjunto (kp-code-review --set)', OutT) > 0);
  AssertTrue(OutT, Pos('[i] gitleaks: roda uma vez sobre o conjunto (kp-code-review --set)', OutT) > 0);
end;

{ D5.36-32: absent or any other value is today, byte for byte (text and argv) }
procedure TTestCodeReviewSet.TestD53632OtherValueIsToday;
var
  OutA, OutB, ErrT, SemA, GlA: string;
  Code: Integer;
begin
  RunCodeReview(['--', RepoFile('b.py')], OutA, ErrT, Code);
  AssertEquals('semgrep sem a variável', 1, Calls('sem'));
  AssertEquals('gitleaks sem a variável', 1, Calls('gl'));
  SemA := Argv('sem', 1);
  GlA := Argv('gl', 1);
  AssertEquals('sem [i] do conjunto', 0, Pos('kp-code-review --set', OutA));
  ClearLog;
  KpSetEnv('KP_CODE_REVIEW_SET_SCANNERS', 'outro');
  RunCodeReview(['--', RepoFile('b.py')], OutB, ErrT, Code);
  AssertEquals('semgrep com outro valor', 1, Calls('sem'));
  AssertEquals('texto igual', OutA, OutB);
  AssertEquals('argv do semgrep igual', SemA, Argv('sem', 1));
  AssertEquals('argv do gitleaks igual', GlA, Argv('gl', 1));
end;

{ D5.36-30b: --root <dir>, a private dir outside git: no rev-parse nor clone, one gitleaks dir <dir> with the
  base config, exit 0, and the finding lands on the right file, without (commit …) }
procedure TTestCodeReviewSet.TestD53630bRootWithoutGit;
var
  OutT, ErrT, Head, Gl, T: string;
begin
  Head := FDir + '/head';
  ForceDirectories(Head + '/sub');
  FpChmod(Head, &700);
  PutFile(Head + '/c.txt', 'c' + NL, False);
  PutFile(Head + '/b.py', 'x = 1' + NL, False);
  PutFile(Head + '/sub/d.md', 'd' + NL, False);
  WriteList([Head + '/c.txt', Head + '/b.py', Head + '/sub/d.md']);
  ClearLog;
  RunCodeReviewSet(['--set', FList, '--root', Head], OutT, ErrT, FCode);
  AssertEquals('saída: ' + ErrT + OutT, 0, FCode);
  AssertEquals('sem rev-parse', 0, Calls('rev'));
  AssertEquals('sem clone', 0, Calls('clone'));
  AssertEquals('um gitleaks', 1, Calls('gl'));
  AssertEquals('argv do gitleaks dir', 'dir' + NL + Head + NL + '-c' + NL + FDir + '/gl.toml' + NL + '-i' + NL +
    FDir + '/gl.ignore' + NL + '--no-banner' + NL + '--redact' + NL + '--exit-code' + NL + '1' + NL +
    '--report-format' + NL + 'json' + NL + '--report-path' + NL + FDir + '/gl.json' + NL, Argv('gl', 1));
  AssertTrue('seção do gitleaks sem histórico: ' + OutT,
    Pos('--- gitleaks (diretório, sem histórico: --diff-only) ---', OutT) > 0);
  AssertEquals('semgrep: 2 grupos', 2, Calls('sem'));
  Gl := ReadAll(FDir + '/gl.json');
  T := Stage1SetFileText('', 'c.txt', Head + '/c.txt', '', Gl);
  AssertTrue('o achado no arquivo certo: ' + T, Pos('gitleaks: g.dir c.txt:2' + NL, T) > 0);
  AssertEquals('sem (commit …): ' + T, 0, Pos('(commit', T));
  T := Stage1SetFileText('', 'b.py', Head + '/b.py', '', Gl);
  AssertTrue('outro arquivo sem o achado: ' + T, Pos('gitleaks: nenhum achado neste arquivo', T) > 0);
end;

{ D5.36-30b: --root relative, missing, writable by others, a path outside it, a symlink that leaves it, or
  --root without --set is a usage refusal (exit 2) with no scanner; without --root and outside git, the
  refusal of today }
procedure TTestCodeReviewSet.TestD53630bRootRefusals;
var
  OutT, ErrT, Head: string;

  procedure Refused(const What: string; const Args: array of string);
  begin
    ClearLog;
    RunCodeReview(Args, OutT, ErrT, FCode);
    AssertEquals(What + ': saída ' + ErrT, 2, FCode);
    AssertTrue(What + ': mensagem ' + ErrT, Pos('kp-code-review: --set: ', ErrT) = 1);
    AssertEquals(What + ': semgrep', 0, Calls('sem'));
    AssertEquals(What + ': gitleaks', 0, Calls('gl'));
    AssertEquals(What + ': clone', 0, Calls('clone'));
  end;

begin
  Head := FDir + '/head';
  ForceDirectories(Head);
  FpChmod(Head, &700);
  PutFile(Head + '/c.txt', 'c' + NL, False);
  WriteList([Head + '/c.txt']);
  Refused('--root relativo', ['--set', FList, '--root', 'head']);
  Refused('--root inexistente', ['--set', FList, '--root', FDir + '/nao-existe']);
  Refused('--root que é arquivo', ['--set', FList, '--root', Head + '/c.txt']);
  FpChmod(Head, &777);
  Refused('--root com escrita para outros', ['--set', FList, '--root', Head]);
  FpChmod(Head, &770);
  Refused('--root com escrita para o grupo', ['--set', FList, '--root', Head]);
  FpChmod(Head, &700);
  WriteList([Head + '/c.txt', RepoFile('c.txt')]);
  Refused('caminho fora do --root', ['--set', FList, '--root', Head]);
  AssertEquals('link que sai', 0, FpSymlink(PChar(FRepo), PChar(Head + '/fora')));
  WriteList([Head + '/fora/c.txt']);
  Refused('link simbólico que sai do --root', ['--set', FList, '--root', Head]);
  WriteList([Head + '/c.txt']);
  Refused('--root sem --set', ['--root', Head, Head + '/c.txt']);
  ClearLog;
  RunCodeReviewSet(['--set', FList], OutT, ErrT, FCode);
  AssertEquals('sem --root fora do git: saída', 2, FCode);
  AssertTrue('sem --root fora do git: ' + ErrT, Pos('kp-code-review: --set: fora de um repositório git', ErrT) = 1);
end;

initialization
  RegisterTest(TTestCodeReviewSet);
end.
