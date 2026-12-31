unit testkpphasedsyntaxclaim545;

{$mode objfpc}{$H+}

{ Tarefa 5.45 (keen-platypus#533), contrato 17 (revisão de 03/dez do desenho): a alegação de sintaxe é uma
  gramática fechada sobre o texto inteiro, não uma lista de palavras. D5.45-26 (a tabela nos dois sentidos, com
  o invariante IsSyntaxClaim => ClaimMentionsSyntax) e D5.45-27 (os três desfechos do ApplySyntaxClaimChecks). }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedSyntaxClaim545 = class(TTestCase)
  private
    FRoot: string;
    procedure WriteHeadFile(const Rel, Body: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestD54526StrictTrue;
    procedure TestD54526StrictFalse;
    procedure TestD54526Normalization;
    procedure TestD54526MentionOnly;
    procedure TestD54527StrictOutcomes;
    procedure TestD54527RealFindingsAreAnnotatedNeverRefuted;
    procedure TestD54527NonPythonRedacted;
    procedure TestD54527Counters;
  end;

implementation

uses
  kpphasedclaims, kpphaseddiff, kpphasedredaction, kpphasedsyntaxcheck, kpsecuretemp;

const
  StrictTrue: array[0..27] of string = (
    'Unterminated string literal at line 143',
    'SyntaxError: EOL while scanning string literal',
    'erro de sintaxe: string não terminada',
    'unclosed quote breaks the module',
    'o arquivo não compila',
    'The module is unparseable.',
    'o módulo não é importável: string não terminada',
    'CRITICAL: unterminated string literal on line 143 makes the test module unparseable',
    'Unterminated string literal: the password value is never closed',
    'Unterminated string literal: the token value was never closed',
    'SyntaxError: invalid syntax at line 12; the test module is unparseable',
    'SyntaxError: invalid syntax. Perhaps you forgot a comma?',
    'SyntaxError: ''('' was never closed at line 3 of a.py',
    'SyntaxError: unterminated string literal (detected at line 4)',
    'SyntaxError: unclosed quote at line 3 of a.py',
    'SyntaxError at line 143 of test_password_reset.py',
    'IndentationError at line 30 in secret_store.py',
    'IndentationError at line 30 in dependency_injection.py',
    'SyntaxError at line 12 of tree_traversal.py',
    'SyntaxError at line 7 of test_leak_detector.py',
    'SyntaxError: unterminated string literal at line 4 of escape_utils.py',
    'SyntaxError: (unicode error) ''unicodeescape'' codec can''t decode bytes in position 2-3',
    'string não terminada na linha 9 do attacker_sim.py',
    'erro de sintaxe na linha 4 de b.py',
    'src/a.py:3: SyntaxError: invalid syntax',
    'a.py:3: IndentationError: unexpected indent',
    'HIGH: TabError: inconsistent use of tabs and spaces in indentation',
    'Unclosed quote at line 3 of a.py');
  StrictFalse: array[0..43] of string = (
    'SQL built by concatenation leaves an unclosed quote when name has an apostrophe, letting any user read all rows',
    'An unclosed quote in the user-supplied name breaks the query and returns every customer record',
    'the generated script has invalid syntax when the path has a space, so rm deletes the parent directory',
    'Unterminated string in the generated shell command lets a crafted filename run arbitrary commands',
    'SyntaxError: an unclosed quote in the user-supplied name returns every customer record',
    'SyntaxError: the generated script breaks when the path has a space so rm deletes the parent directory',
    'SyntaxError: unclosed quote lets an attacker run code',
    'SyntaxError at line 3 of a.py: attacker can inject SQL',
    'SyntaxError: invalid syntax. Perhaps you forgot a comma? An attacker can exploit this',
    'SyntaxError raised by ast.literal_eval on user input crashes the worker',
    'Unterminated string literal: the user value breaks out of the shell string and runs commands',
    'Unclosed quote at line 3 of a.py; attacker controls the query',
    'syntax error in a.py lets an attacker run code',
    'syntax error in the query lets attacker read rows',
    'Command injection via shell=True with user input',
    'Command injection: an unclosed quote in the user value breaks out of the shell string',
    'SQL injection: an unterminated string literal in the name parameter alters the query',
    'eval() on request data; the except SyntaxError branch hides the injection',
    'unclosed quote lets the attacker escape the string (RCE)',
    'the token leaks through an unterminated string in the log format',
    'Path escape: an unterminated string literal in the filename lets ../ reach /etc (RCE)',
    'Auth bypass: a token parse error in verify() is swallowed',
    'the header value causes a parse error downstream',
    'DB connection left unclosed on the error path (DoS)',
    'Unclosed file handle in the module leaks memory',
    'unparseable payload crashes the worker (DoS)',
    'handle de arquivo não fechado no caminho de erro',
    'the dict fails to parse',
    'json.loads fails to parse the payload',
    'a regex não compila com esse padrão',
    'SQL syntax error in the query string',
    'the YAML parse error is swallowed',
    'ImportError: no module named psycopg',
    'Hardcoded password in test config',
    'urlparse() keeps the credentials of the URL',
    'SQL injection via f-string',
    'Hardcoded password; this is not a syntax error',
    'the module fails to import',
    'o módulo não é importável',
    'breaks the script',
    'deixa o arquivo inválido',
    'Senha real, não é erro de sintaxe',
    'no unterminated string here: the credential is hardcoded',
    'it isn''t a syntax error, the token is real');
  { the two SQL findings of the review of #537 }
  SqlConcat = 'SQL built by concatenation leaves an unclosed quote when name has an apostrophe, ' +
    'letting any user read all rows';
  SqlQuote = 'An unclosed quote in the user-supplied name breaks the query and returns every customer record';
  { a.py compiles and builds SQL by concatenation at line 3; b.py has an open quote at line 3 }
  APy = 'def q(name):' + LineEnding + '    base = "SELECT * FROM users WHERE name = ''"' + LineEnding +
    '    return base + name + "''"' + LineEnding;
  BPy = 'def q(name):' + LineEnding + '    x = 1' + LineEnding + '    return "abc' + LineEnding;
  SentSh = '2| echo start' + LineEnding + '3| curl -H "token: [REDACTED:secret' + LineEnding;

function ClaimOn(const Loc, Text: string): TClaim;
begin
  Result := Default(TClaim);
  Result.Loc := Loc;
  Result.Severity := 'HIGH';
  Result.Text := Text;
  Result.FileIdx := 0;
  Result.Stage := 'candidates';
  Result.Profile := 'ext';
end;

function DiffsOf(const Name: string): TFileDiffs;
begin
  Result := nil;
  SetLength(Result, 1);
  Result[0].Name := Name;
  Result[0].Text := '';
end;

function Confirmed(const Loc: string): TVerdict;
begin
  Result := Default(TVerdict);
  Result.Kind := 'CONFIRMED';
  Result.Loc := Loc;
  Result.Note := 'model note';
end;

procedure TTestPhasedSyntaxClaim545.SetUp;
var
  Err: string;
begin
  AssertTrue('temp dir', MakePrivateTempDir('kp-test-545s-', FRoot, Err));
  GSyntaxHeadRoot := FRoot;
  WriteHeadFile('a.py', APy);
  WriteHeadFile('b.py', BPy);
  WriteHeadFile('s.sh', 'echo start' + LineEnding + 'curl -H "token: abc"' + LineEnding);
end;

procedure TTestPhasedSyntaxClaim545.TearDown;
begin
  GSyntaxHeadRoot := '';
  RemovePrivateTempDir(FRoot);
end;

procedure TTestPhasedSyntaxClaim545.WriteHeadFile(const Rel, Body: string);
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.Text := Body;
    L.SaveToFile(IncludeTrailingPathDelimiter(FRoot) + Rel);
  finally
    L.Free;
  end;
end;

{ D5.45-26: every True phrase is in the strict form, and the invariant holds on it }
procedure TTestPhasedSyntaxClaim545.TestD54526StrictTrue;
var
  i: Integer;
  Bad: string;
begin
  Bad := '';
  for i := 0 to High(StrictTrue) do
  begin
    if not IsSyntaxClaim(StrictTrue[i]) then
      Bad := Bad + LineEnding + '  strict: ' + StrictTrue[i];
    if not ClaimMentionsSyntax(StrictTrue[i]) then
      Bad := Bad + LineEnding + '  invariant: ' + StrictTrue[i];
  end;
  AssertEquals('phrases that should be strict', '', Bad);
end;

{ D5.45-26: a real finding, another subject, a negation or a phrase out of the grammar is never strict }
procedure TTestPhasedSyntaxClaim545.TestD54526StrictFalse;
var
  i: Integer;
  Bad: string;
begin
  Bad := '';
  for i := 0 to High(StrictFalse) do
    if IsSyntaxClaim(StrictFalse[i]) then
      Bad := Bad + LineEnding + '  ' + StrictFalse[i];
  AssertEquals('phrases that should not be strict', '', Bad);
end;

{ contract 17, N(t): lower case, no backtick nor double quote, one space, trimmed, the final dots out; the
  alternatives that are prefixes of others (syntax error / syntaxerror, unterminated string / ... literal) }
procedure TTestPhasedSyntaxClaim545.TestD54526Normalization;
begin
  AssertTrue('N(t)', IsSyntaxClaim('  `SyntaxError`   at line 3 of   "a.py"...  '));
  AssertTrue('syntax error', IsSyntaxClaim('syntax error at line 3 of a.py'));
  AssertTrue('syntaxerror', IsSyntaxClaim('SyntaxError at line 3 of a.py'));
  AssertTrue('unterminated string', IsSyntaxClaim('Unterminated string at line 3 of a.py'));
  AssertTrue('unterminated string literal', IsSyntaxClaim('Unterminated string literal at line 3 of a.py'));
  AssertTrue('a range', IsSyntaxClaim('SyntaxError at line 3-5 of a.py'));
  AssertTrue('the path takes :n', IsSyntaxClaim('SyntaxError in src/a.py:3'));
  AssertFalse('a severity out of SEV', IsSyntaxClaim('URGENT: SyntaxError at line 3 of a.py'));
  AssertFalse('a path with no extension', IsSyntaxClaim('SyntaxError at line 3 of helper'));
end;

{ the four assertions of testkpphasedredaction that invert: out of the grammar, but still a mention }
procedure TTestPhasedSyntaxClaim545.TestD54526MentionOnly;
const
  Loose: array[0..3] of string = ('Parse error: unexpected token', 'not a runtime bug: SyntaxError at line 4',
    'string não terminada na linha 143 dos testes de integração',
    'SyntaxError: unterminated string literal in the shell helper at line 9');
var
  i: Integer;
begin
  for i := 0 to High(Loose) do
  begin
    AssertFalse('strict: ' + Loose[i], IsSyntaxClaim(Loose[i]));
    AssertTrue('mention: ' + Loose[i], ClaimMentionsSyntax(Loose[i]));
  end;
  AssertTrue('a mention of SQL syntax', ClaimMentionsSyntax(SqlConcat));
  AssertFalse('no mention', ClaimMentionsSyntax('Command injection via shell=True with user input'));
  AssertFalse('no mention', ClaimMentionsSyntax('Hardcoded password in test config'));
end;

{ D5.45-27, the strict form: refuted where the file compiles, kept where it does not }
procedure TTestPhasedSyntaxClaim545.TestD54527StrictOutcomes;
var
  V: TVerdict;
begin
  V := Confirmed('a.py:3');
  ApplySyntaxClaimChecks(ClaimOn('a.py:3', 'SyntaxError at line 3 of a.py'), DiffsOf('a.py'), '', V);
  AssertEquals('REFUTED', V.Kind);
  AssertEquals(SyntaxFalsePositiveTag, V.KpCheck);
  V := Confirmed('b.py:3');
  ApplySyntaxClaimChecks(ClaimOn('b.py:3', 'SyntaxError at line 3 of a.py'), DiffsOf('b.py'), '', V);
  AssertEquals('a real syntax error stands', 'CONFIRMED', V.Kind);
  AssertEquals('', V.KpCheck);
end;

{ D5.45-27, the real findings and the mere mention: CONFIRMED with the note, never REFUTED; neither: nothing }
procedure TTestPhasedSyntaxClaim545.TestD54527RealFindingsAreAnnotatedNeverRefuted;

  procedure Annotated(const Text: string);
  var
    V: TVerdict;
  begin
    V := Confirmed('a.py:3');
    ApplySyntaxClaimChecks(ClaimOn('a.py:3', Text), DiffsOf('a.py'), '', V);
    AssertEquals('stands: ' + Text, 'CONFIRMED', V.Kind);
    AssertEquals('noted: ' + Text, SyntaxCitedCompilesKind, V.KpCheck);
    AssertTrue('the reason: ' + V.KpReason, Pos('o arquivo real do head (a.py) compila no Python; a alegação cita ' +
      'sintaxe junto com outro efeito, e o KP não a descarta', V.KpReason) > 0);
    AssertEquals('the model note is kept', 'model note', V.Note);
  end;

var
  V: TVerdict;
begin
  Annotated(SqlConcat);
  Annotated(SqlQuote);
  Annotated('Parse error: unexpected token');
  V := Confirmed('a.py:3');
  ApplySyntaxClaimChecks(ClaimOn('a.py:3', 'Command injection via shell=True with user input'), DiffsOf('a.py'),
    '', V);
  AssertEquals('CONFIRMED', V.Kind);
  AssertEquals('neither: no kp_check', '', V.KpCheck);
  V := Confirmed('b.py:3');
  ApplySyntaxClaimChecks(ClaimOn('b.py:3', SqlConcat), DiffsOf('b.py'), '', V);
  AssertEquals('a mention on a file that does not compile: nothing', '', V.KpCheck);
end;

{ D5.45-27, not Python with the cited line redacted in the prompt }
procedure TTestPhasedSyntaxClaim545.TestD54527NonPythonRedacted;
var
  V: TVerdict;
begin
  V := Confirmed('s.sh:3');
  ApplySyntaxClaimChecks(ClaimOn('s.sh:3', 'Unterminated string literal at line 3 of s.sh'), DiffsOf('s.sh'),
    SentSh, V);
  AssertEquals('REFUTED', V.Kind);
  AssertEquals(RedactionArtifactTag, V.KpCheck);
  V := Confirmed('s.sh:3');
  ApplySyntaxClaimChecks(ClaimOn('s.sh:3',
    'Unterminated string in the generated shell command lets a crafted filename run arbitrary commands'),
    DiffsOf('s.sh'), SentSh, V);
  AssertEquals('a mention is never a redaction artifact', 'CONFIRMED', V.Kind);
  AssertEquals('nor unchecked', '', V.KpCheck);
end;

{ D5.45-27, counters: the annotated CONFIRMED count in none of the three counters of the KP, and are no discard }
procedure TTestPhasedSyntaxClaim545.TestD54527Counters;
var
  Vs: array of TVerdict;
begin
  SetLength(Vs, 3);
  Vs[0] := Confirmed('a.py:3');
  ApplySyntaxClaimChecks(ClaimOn('a.py:3', 'SyntaxError at line 3 of a.py'), DiffsOf('a.py'), '', Vs[0]);
  Vs[1] := Confirmed('a.py:3');
  ApplySyntaxClaimChecks(ClaimOn('a.py:3', SqlConcat), DiffsOf('a.py'), '', Vs[1]);
  Vs[2] := Confirmed('a.py:3');
  ApplySyntaxClaimChecks(ClaimOn('a.py:3', 'Parse error: unexpected token'), DiffsOf('a.py'), '', Vs[2]);
  AssertEquals('syntax_false_positives', 1, CountSyntaxFalsePositives(Vs));
  AssertEquals('syntax_unchecked', 0, CountSyntaxUnchecked(Vs));
  AssertEquals('redaction_artifacts', 0, CountRedactionArtifacts(Vs));
  AssertTrue('the strict one is a discard', KpCheckDiscards(Vs[0].KpCheck));
  AssertFalse('the annotated one is not', KpCheckDiscards(SyntaxCitedCompilesKind));
end;

initialization
  RegisterTest(TTestPhasedSyntaxClaim545);
end.
