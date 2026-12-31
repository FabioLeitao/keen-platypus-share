unit testkpphasedredaction;

{$mode objfpc}{$H+}

{ keen-platypus#533 (field case data-boar#2436): a CONFIRMED syntax claim on a line that reached the
  model redacted is a redaction artifact and becomes REFUTED, with the note that says so and the
  counter of the report. A non-syntax claim on the same line (a hardcoded password) stays CONFIRMED,
  and so does a syntax claim whose sent line carries no marker (a local tier saw the real code). }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedRedaction = class(TTestCase)
  published
    procedure TestSyntaxClaimWording;
    procedure TestSentLinesRedacted;
    procedure TestOverturnsSyntaxClaimOnRedactedLine;
    procedure TestKeepsHardcodedSecretClaim;
    procedure TestKeepsSyntaxClaimWithoutMarker;
    procedure TestApplyTurnsConfirmedIntoRefuted;
    procedure TestApplyLeavesOtherKinds;
    procedure TestReportCountsRedactionArtifacts;
  end;

implementation

uses
  fpjson, jsonparser, kpjsonutf8, kpphasedclaims, kpphasedmatrix, kpphasedreport, kpphasedredaction;

const
  { the excerpt as ClaimEvidenceNote writes it, after kp-redact, for tests/...:143 of data-boar#2436 }
  SentRedacted =
    'Code of tests/test_pg.py around line 143 ("<n>| " is the line number):' + LineEnding +
    '~~~code' + LineEnding +
    '142|         "user": "reader",' + LineEnding +
    '143|         "password": "[REDACTED:secret]",' + LineEnding +
    '144|     }' + LineEnding +
    '~~~' + LineEnding;
  SentPlain =
    '142|         "user": "reader",' + LineEnding +
    '143|         "password": "secret",' + LineEnding +
    '144|     }' + LineEnding;

function ClaimAt(const Loc, Text: string): TClaim;
begin
  Result.Loc := Loc;
  Result.Severity := 'HIGH';
  Result.Text := Text;
  Result.FileIdx := 0;
  Result.OutOfDiff := False;
  Result.Stage := 'candidates';
  Result.Profile := 'ext';
end;

procedure TTestPhasedRedaction.TestSyntaxClaimWording;
begin
  AssertTrue(IsSyntaxClaim('Unterminated string literal at line 143'));
  AssertTrue(IsSyntaxClaim('SyntaxError: EOL while scanning string literal'));
  AssertTrue(IsSyntaxClaim('erro de sintaxe: string não terminada'));
  AssertFalse('B1: data the code parses is not file syntax', IsSyntaxClaim('the dict fails to parse'));
  { contrato 17 (5.45): 'parse error' não é cabeça da gramática; fica só a menção }
  AssertFalse(IsSyntaxClaim('Parse error: unexpected token'));
  AssertTrue(ClaimMentionsSyntax('Parse error: unexpected token'));
  AssertTrue(IsSyntaxClaim('unclosed quote breaks the module'));
  AssertTrue(IsSyntaxClaim('o arquivo não compila'));
  AssertFalse('a hardcoded secret is not a syntax claim', IsSyntaxClaim('Hardcoded password in test config'));
  AssertFalse('urlparse is not "parse error"', IsSyntaxClaim('urlparse() keeps the credentials of the URL'));
  AssertFalse(IsSyntaxClaim('SQL injection via f-string'));
  { data the code parses is not the file's syntax (a real finding must not be refuted by ast.parse) }
  AssertFalse('json', IsSyntaxClaim('json.loads fails to parse the payload'));
  AssertFalse('regex', IsSyntaxClaim('a regex não compila com esse padrão'));
  AssertFalse('sql', IsSyntaxClaim('SQL syntax error in the query string'));
  AssertFalse('yaml', IsSyntaxClaim('the YAML parse error is swallowed'));
  AssertFalse('a missing dependency is not syntax', IsSyntaxClaim('ImportError: no module named psycopg'));
  AssertTrue('the module itself', IsSyntaxClaim('o módulo não é importável: string não terminada'));
  AssertTrue('the field case', IsSyntaxClaim(
    'CRITICAL: unterminated string literal on line 143 makes the test module unparseable'));
  AssertTrue('data-boar#2436 wording', IsSyntaxClaim(
    'Unterminated string literal: the password value is never closed'));
  { contrato 17: o prefixo não é SEV }
  AssertFalse('a negation in another clause', IsSyntaxClaim('not a runtime bug: SyntaxError at line 4'));
  AssertTrue(ClaimMentionsSyntax('not a runtime bug: SyntaxError at line 4'));
  { B1 (revisão do 43019ebb): a word of a real finding is not a syntax claim }
  AssertFalse('B1: a runtime parse error', IsSyntaxClaim('Auth bypass: a token parse error in verify() is swallowed'));
  AssertFalse('B1: an unclosed resource', IsSyntaxClaim('DB connection left unclosed on the error path (DoS)'));
  AssertFalse('B1: pt-BR', IsSyntaxClaim('handle de arquivo não fechado no caminho de erro'));
  AssertFalse('B1: a parse error of the input', IsSyntaxClaim('the header value causes a parse error downstream'));
  AssertFalse('negation en', IsSyntaxClaim('Hardcoded password; this is not a syntax error'));
  AssertFalse('negation pt', IsSyntaxClaim('Senha real, não é erro de sintaxe'));
  AssertFalse('negation no', IsSyntaxClaim('no unterminated string here: the credential is hardcoded'));
  AssertFalse('negation isn''t', IsSyntaxClaim('it isn''t a syntax error, the token is real'));
  AssertFalse('B1: injection wording is not file syntax', IsSyntaxClaim(
    'Command injection: an unclosed quote in the user value breaks out of the shell string'));
  AssertFalse('B1: SQL injection wording', IsSyntaxClaim(
    'SQL injection: an unterminated string literal in the name parameter alters the query'));
  AssertFalse('B1: SyntaxError branch in exploit text', IsSyntaxClaim(
    'eval() on request data; the except SyntaxError branch hides the injection'));
  AssertFalse('B1: unclosed resource', IsSyntaxClaim('Unclosed file handle in the module leaks memory'));
  AssertFalse('B1: unparseable DoS', IsSyntaxClaim('unparseable payload crashes the worker (DoS)'));
  { B3 (revisão cega PR #537): casos A — devem ser syntax claim (TRUE) }
  { contrato 17: o local não é caminho }
  AssertFalse('B3-A1: pt-BR preposição "dos" não é vetor', IsSyntaxClaim('string não terminada na linha 143 dos testes de integração'));
  AssertTrue(ClaimMentionsSyntax('string não terminada na linha 143 dos testes de integração'));
  AssertTrue('B3-A2: unparseable em contexto de módulo', IsSyntaxClaim('SyntaxError: invalid syntax at line 12; the test module is unparseable'));
  AssertTrue('B3-A3: password no nome do arquivo', IsSyntaxClaim('SyntaxError at line 143 of test_password_reset.py'));
  AssertTrue('B3-A4: secret no nome do arquivo', IsSyntaxClaim('IndentationError at line 30 in secret_store.py'));
  { contrato 17: a cauda não é do compilador }
  AssertFalse('B3-A5: "shell helper" não é vetor', IsSyntaxClaim('SyntaxError: unterminated string literal in the shell helper at line 9'));
  AssertTrue(ClaimMentionsSyntax('SyntaxError: unterminated string literal in the shell helper at line 9'));
  { B3 (revisão cega PR #537): casos B — NÃO devem ser syntax claim (FALSE, achado real CONFIRMED) }
  AssertFalse('B3-B1: RCE + attacker escape', IsSyntaxClaim('unclosed quote lets the attacker escape the string (RCE)'));
  AssertFalse('B3-B2: leak-through', IsSyntaxClaim('the token leaks through an unterminated string in the log format'));
  AssertFalse('B3-B3: path escape ../ + RCE', IsSyntaxClaim('Path escape: an unterminated string literal in the filename lets ../ reach /etc (RCE)'));
end;

procedure TTestPhasedRedaction.TestSentLinesRedacted;
begin
  AssertTrue(SentLinesRedacted(SentRedacted, 143, 143));
  AssertTrue('a range that covers the line', SentLinesRedacted(SentRedacted, 140, 144));
  AssertFalse('the neighbour line is clean', SentLinesRedacted(SentRedacted, 142, 142));
  AssertFalse('the line is not in the sent text', SentLinesRedacted(SentRedacted, 150, 150));
  AssertFalse('no marker: the real code went', SentLinesRedacted(SentPlain, 143, 143));
  AssertFalse('a number elsewhere in a line is not the excerpt prefix',
    SentLinesRedacted('see 143| [REDACTED:secret]' + LineEnding, 143, 143));
end;

procedure TTestPhasedRedaction.TestOverturnsSyntaxClaimOnRedactedLine;
begin
  AssertTrue(RedactionArtifactOverturns(ClaimAt('tests/test_pg.py:143', 'Unterminated string literal'),
    SentRedacted));
  AssertFalse('B1: a real finding on the redacted line stands (the secret is why the line is redacted)',
    RedactionArtifactOverturns(ClaimAt('tests/test_pg.py:143', 'Hardcoded database password'), SentRedacted));
end;

procedure TTestPhasedRedaction.TestKeepsHardcodedSecretClaim;
begin
  AssertFalse(RedactionArtifactOverturns(ClaimAt('tests/test_pg.py:143', 'Hardcoded password in test config'),
    SentRedacted));
end;

procedure TTestPhasedRedaction.TestKeepsSyntaxClaimWithoutMarker;
begin
  AssertFalse('a local tier saw the real line', RedactionArtifactOverturns(
    ClaimAt('tests/test_pg.py:143', 'Unterminated string literal'), SentPlain));
  AssertFalse('the claimed line is not the redacted one', RedactionArtifactOverturns(
    ClaimAt('tests/test_pg.py:144', 'Unterminated string literal'), SentRedacted));
  AssertFalse('no excerpt was sent', RedactionArtifactOverturns(
    ClaimAt('tests/test_pg.py:143', 'Unterminated string literal'), ''));
end;

procedure TTestPhasedRedaction.TestApplyTurnsConfirmedIntoRefuted;
var
  V: TVerdict;
begin
  V.Kind := 'CONFIRMED';
  V.Loc := 'tests/test_pg.py:143';
  V.Note := 'unterminated string';
  ApplyRedactionArtifactCheck(ClaimAt('tests/test_pg.py:143', 'Unterminated string literal'), SentRedacted, V);
  AssertEquals('REFUTED', V.Kind);
  { S2: the KP's mark lives in its own fields; the model's note stays as the model wrote it }
  AssertEquals(RedactionArtifactTag, V.KpCheck);
  AssertEquals(RedactionArtifactReason, V.KpReason);
  AssertEquals('unterminated string', V.Note);
end;

procedure TTestPhasedRedaction.TestApplyLeavesOtherKinds;
var
  V: TVerdict;
begin
  V.Kind := 'UNVERIFIABLE';
  V.Loc := '';
  V.Note := 'unterminated string';
  ApplyRedactionArtifactCheck(ClaimAt('tests/test_pg.py:143', 'Unterminated string literal'), SentRedacted, V);
  AssertEquals('UNVERIFIABLE', V.Kind);
  AssertEquals('unterminated string', V.Note);
  V.Kind := 'CONFIRMED';
  V.Note := 'the password literal is in the source';
  ApplyRedactionArtifactCheck(ClaimAt('tests/test_pg.py:143', 'Hardcoded password'), SentRedacted, V);
  AssertEquals('CONFIRMED', V.Kind);
end;

procedure TTestPhasedRedaction.TestReportCountsRedactionArtifacts;
var
  C: TClaims;
  V: array of TVerdict;
  P, S: TStrArr;
  Mx: TPhasedMatrixRun;
  D: TJSONData;
  Ctr: TJSONObject;
  Claims: TJSONArray;
begin
  SetLength(C, 2);
  C[0] := ClaimAt('tests/test_pg.py:143', 'Unterminated string literal');
  C[1] := ClaimAt('tests/test_pg.py:150', 'Hardcoded password');
  SetLength(V, 2);
  V[0].Kind := 'REFUTED';
  V[0].Loc := C[0].Loc;
  V[0].Note := 'the string at 143 is never closed';
  V[0].KpCheck := RedactionArtifactTag;
  V[0].KpReason := RedactionArtifactReason;
  V[1].Kind := 'CONFIRMED';
  V[1].Loc := C[1].Loc;
  V[1].Note := 'literal';
  SetLength(P, 2);
  SetLength(S, 2);
  P[0] := 'ext';
  P[1] := 'ext';
  S[0] := 'validate';
  S[1] := 'validate';
  AssertEquals(1, CountRedactionArtifacts(V));
  Mx.Mode := pmmPr;
  Mx.SubjectRef := '7';
  Mx.Repo := 'DataBoar/example';
  Mx.PassID := 'pass-redaction';
  Mx.HeadSHA := 'abcdef0123456789abcdef0123456789abcdef01';
  Mx.Transport := 'exec';
  Mx.Isolated := nil;
  D := KpJsonParseUtf8(BuildPhasedReviewReportJSON(Mx, 'ok', 1, 0, 1, 1, 0, 0, C, V, P, S));
  try
    Ctr := TJSONObject(D).Objects['counters'];
    AssertEquals('counters.redaction_artifacts', 1, Ctr.Get('redaction_artifacts', -1));
    Claims := TJSONObject(D).Arrays['claims'];
    AssertEquals('refuted', Claims.Objects[0].Get('verdict', ''));
    AssertEquals('the KP reason is the refutation', RedactionArtifactReason,
      KpJsonValueUtf8(Claims.Objects[0].Find('refutation')));
    AssertEquals('the model text is kept as the evidence', 'the string at 143 is never closed',
      KpJsonValueUtf8(Claims.Objects[0].Find('evidence')));
    AssertEquals('kp_check.kind', RedactionArtifactTag,
      KpJsonValueUtf8(Claims.Objects[0].Objects['kp_check'].Find('kind')));
    AssertEquals('kp_check.reason', RedactionArtifactReason,
      KpJsonValueUtf8(Claims.Objects[0].Objects['kp_check'].Find('reason')));
    AssertTrue('a claim the KP did not touch has no kp_check', Claims.Objects[1].Find('kp_check') = nil);
  finally
    D.Free;
  end;
end;

initialization
  RegisterTest(TTestPhasedRedaction);
end.
