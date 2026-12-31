unit testkpphasedsyntaxcheck;

{$mode objfpc}{$H+}

{ keen-platypus#533, ordem do operador de 02/dez: a CONFIRMED syntax claim is checked against the real file
  of the head before it stands. The fixture is the field case of data-boar#2436: the prompt carried the
  line broken by the old kp-redact ("password: [REDACTED:secret]", no closing quote) and the real file
  parses. Python is compiled with python3 -I (compile(), never run); without a parser nothing is refuted
  and the report says so. Revisão do 43019ebb: only the claim's own text decides (B1), the KP's mark
  lives in its own fields and the model's note is kept (S2), a symlink anywhere on the path is refused
  (S1), the python3 version is said (S4), and a discarded claim is listed apart in the comment. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedSyntaxCheck = class(TTestCase)
  private
    FRoot: string;
    procedure WriteHeadFile(const Rel, Body: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestParsePythonFileParses;
    procedure TestParsePythonFileFails;
    procedure TestParseRefusesUnsafeOrMissing;
    procedure TestParseRefusesSymlink;
    procedure TestRealFileParsesRefutesBrokenRedactedPrompt;
    procedure TestRealSyntaxErrorStandsEvenIfRedacted;
    procedure TestNonPythonFallsToRedactionCheck;
    procedure TestNonPythonUncheckedIsSaid;
    procedure TestNoHeadRootIsUnchecked;
    procedure TestLocOfAnotherFileIsNotParsed;
    procedure TestNonSyntaxClaimUntouched;
    procedure TestReportCounters;
    procedure TestSummaryCommentListsDiscardedApart;
    procedure TestParseRefusesSymlinkedDirectory;
    procedure TestParseSaysPythonVersion;
    procedure TestRealFindingsWithSyntaxWordsStand;
    procedure TestModelNoteWithTagIsNotAKpDiscard;
    procedure TestSemanticParseClaimUntouchedOnCompilingPy;
  end;

implementation

uses
  BaseUnix, fpjson, jsonparser, kpphasedclaims, kpphaseddiff, kpphasedmatrix, kpphasedreport,
  kpphasedreportcomment, kpphasedredaction, kpphasedsyntaxcheck, kpsecuretemp;

const
  { tests/test_postgres_posture_integration.py around :143 of data-boar#2436, as it is at the head }
  RealPy =
    'import os' + LineEnding +
    '' + LineEnding +
    'def conn_kwargs():' + LineEnding +
    '    return {' + LineEnding +
    '        "user": "reader",' + LineEnding +
    '        "password": "secret",' + LineEnding +
    '    }' + LineEnding;
  BrokenPy =
    'def conn_kwargs():' + LineEnding +
    '    return {' + LineEnding +
    '        "user": "reader",' + LineEnding +
    '        "password": "secret,' + LineEnding +
    '    }' + LineEnding;
  { what the old kp-redact sent for line 6: the closing quote of the key went, the value's too }
  SentBroken =
    'Code of py/cfg.py around line 6 ("<n>| " is the line number):' + LineEnding +
    '~~~code' + LineEnding +
    '5|         "user": "reader",' + LineEnding +
    '6|         "password: [REDACTED:secret]",' + LineEnding +
    '7|     }' + LineEnding +
    '~~~' + LineEnding;
  SentPlain =
    '5|         "user": "reader",' + LineEnding +
    '6|         "password": "secret",' + LineEnding;

function ClaimOn(const Loc, Text: string): TClaim;
begin
  Result.Loc := Loc;
  Result.Severity := 'CRITICAL';
  Result.Text := Text;
  Result.FileIdx := 0;
  Result.OutOfDiff := False;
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

function Confirmed(const Loc, Note: string): TVerdict;
begin
  Result.Kind := 'CONFIRMED';
  Result.Loc := Loc;
  Result.Note := Note;
end;

procedure TTestPhasedSyntaxCheck.SetUp;
var
  Err: string;
begin
  AssertTrue('temp dir', MakePrivateTempDir('kp-test-syntax-', FRoot, Err));
  GSyntaxHeadRoot := FRoot;
end;

procedure TTestPhasedSyntaxCheck.TearDown;
begin
  GSyntaxHeadRoot := '';
  RemovePrivateTempDir(FRoot);
end;

procedure TTestPhasedSyntaxCheck.WriteHeadFile(const Rel, Body: string);
var
  L: TStringList;
  Target: string;
begin
  Target := IncludeTrailingPathDelimiter(FRoot) + Rel;
  ForceDirectories(ExtractFileDir(Target));
  L := TStringList.Create;
  try
    L.Text := Body;
    L.SaveToFile(Target);
  finally
    L.Free;
  end;
end;

procedure TTestPhasedSyntaxCheck.TestParsePythonFileParses;
var
  Reason: string;
begin
  WriteHeadFile('py/cfg.py', RealPy);
  AssertTrue(ParsePythonFile(FRoot, 'py/cfg.py', Reason) = spParses);
end;

procedure TTestPhasedSyntaxCheck.TestParsePythonFileFails;
var
  Reason: string;
begin
  WriteHeadFile('py/bad.py', BrokenPy);
  AssertTrue(ParsePythonFile(FRoot, 'py/bad.py', Reason) = spFails);
end;

procedure TTestPhasedSyntaxCheck.TestParseRefusesUnsafeOrMissing;
var
  Reason: string;
begin
  WriteHeadFile('py/cfg.py', RealPy);
  AssertTrue('..', ParsePythonFile(FRoot + '/py', '../py/cfg.py', Reason) = spUnavailable);
  AssertTrue('absolute', ParsePythonFile(FRoot, FRoot + '/py/cfg.py', Reason) = spUnavailable);
  AssertTrue('missing', ParsePythonFile(FRoot, 'py/none.py', Reason) = spUnavailable);
  AssertTrue('the reason is said', Reason <> '');
  AssertTrue('no root', ParsePythonFile('', 'py/cfg.py', Reason) = spUnavailable);
end;

procedure TTestPhasedSyntaxCheck.TestParseRefusesSymlink;
var
  Reason: string;
begin
  WriteHeadFile('py/cfg.py', RealPy);
  AssertEquals(0, fpSymlink(PChar(FRoot + '/py/cfg.py'), PChar(FRoot + '/py/link.py')));
  AssertTrue(ParsePythonFile(FRoot, 'py/link.py', Reason) = spUnavailable);
end;

procedure TTestPhasedSyntaxCheck.TestRealFileParsesRefutesBrokenRedactedPrompt;
var
  V: TVerdict;
  Vs: array of TVerdict;
begin
  WriteHeadFile('py/cfg.py', RealPy);
  V := Confirmed('py/cfg.py:6', 'line 6 has an unterminated string literal');
  ApplySyntaxClaimChecks(ClaimOn('py/cfg.py:6', 'SyntaxError: unterminated string literal'),
    DiffsOf('py/cfg.py'), SentBroken, V);
  AssertEquals('REFUTED', V.Kind);
  AssertEquals('the real file wins over the redaction check', SyntaxFalsePositiveTag, V.KpCheck);
  AssertEquals('S2: the model note is kept', 'line 6 has an unterminated string literal', V.Note);
  AssertTrue('S4: the reason says the python3 version', Pos('python3 3.', V.KpReason) > 0);
  SetLength(Vs, 1);
  Vs[0] := V;
  AssertEquals(1, CountSyntaxFalsePositives(Vs));
  AssertEquals(0, CountRedactionArtifacts(Vs));
  AssertTrue(KpCheckDiscards(V.KpCheck));
end;

procedure TTestPhasedSyntaxCheck.TestRealSyntaxErrorStandsEvenIfRedacted;
var
  V: TVerdict;
begin
  WriteHeadFile('py/cfg.py', BrokenPy);
  V := Confirmed('py/cfg.py:4', 'unterminated string');
  ApplySyntaxClaimChecks(ClaimOn('py/cfg.py:4', 'Unterminated string literal'), DiffsOf('py/cfg.py'),
    '4|         "password": "[REDACTED:secret]' + LineEnding, V);
  AssertEquals('a real error stays', 'CONFIRMED', V.Kind);
  AssertEquals('unterminated string', V.Note);
  AssertEquals('no KP mark', '', V.KpCheck);
end;

procedure TTestPhasedSyntaxCheck.TestNonPythonFallsToRedactionCheck;
var
  V: TVerdict;
begin
  WriteHeadFile('cfg/app.yaml', 'db:' + LineEnding + '  password: secret' + LineEnding);
  V := Confirmed('cfg/app.yaml:2', 'unterminated value');
  { contrato 17 (5.45): só a forma estrita chega à checagem da redação; 'at the password' não é local }
  ApplySyntaxClaimChecks(ClaimOn('cfg/app.yaml:2', 'Unterminated string at line 2 of cfg/app.yaml'),
    DiffsOf('cfg/app.yaml'), '2|   password: [REDACTED:secret' + LineEnding, V);
  AssertEquals('REFUTED', V.Kind);
  AssertEquals(RedactionArtifactTag, V.KpCheck);
  AssertEquals(RedactionArtifactReason, V.KpReason);
  AssertEquals('unterminated value', V.Note);
end;

procedure TTestPhasedSyntaxCheck.TestNonPythonUncheckedIsSaid;
var
  V: TVerdict;
  Vs: array of TVerdict;
begin
  WriteHeadFile('web/app.js', 'const a = "x";' + LineEnding);
  V := Confirmed('web/app.js:1', 'unterminated string');
  ApplySyntaxClaimChecks(ClaimOn('web/app.js:1', 'SyntaxError: unterminated string'), DiffsOf('web/app.js'),
    '1| const a = "x";' + LineEnding, V);
  AssertEquals('CONFIRMED', V.Kind);
  AssertEquals('the KP says the real file was not checked', SyntaxUncheckedKind, V.KpCheck);
  AssertTrue('and why', Pos('.js', V.KpReason) > 0);
  AssertEquals('the model note is kept', 'unterminated string', V.Note);
  AssertFalse('an unchecked claim is not a discard', KpCheckDiscards(V.KpCheck));
  SetLength(Vs, 1);
  Vs[0] := V;
  AssertEquals(1, CountSyntaxUnchecked(Vs));
end;

procedure TTestPhasedSyntaxCheck.TestNoHeadRootIsUnchecked;
var
  V: TVerdict;
begin
  GSyntaxHeadRoot := '';
  V := Confirmed('py/cfg.py:6', 'unterminated string');
  ApplySyntaxClaimChecks(ClaimOn('py/cfg.py:6', 'Unterminated string literal'), DiffsOf('py/cfg.py'),
    SentPlain, V);
  AssertEquals('CONFIRMED', V.Kind);
  AssertEquals(SyntaxUncheckedKind, V.KpCheck);
end;

procedure TTestPhasedSyntaxCheck.TestLocOfAnotherFileIsNotParsed;
var
  V: TVerdict;
begin
  WriteHeadFile('py/cfg.py', RealPy);
  V := Confirmed('py/other.py:6', 'unterminated string');
  ApplySyntaxClaimChecks(ClaimOn('py/other.py:6', 'Unterminated string literal'), DiffsOf('py/cfg.py'),
    SentBroken, V);
  AssertEquals('the diff file is not the claimed one', 'CONFIRMED', V.Kind);
  AssertEquals(SyntaxUncheckedKind, V.KpCheck);
  AssertFalse('no redaction artifact when Loc names another file', KpCheckDiscards(V.KpCheck));
end;

procedure TTestPhasedSyntaxCheck.TestNonSyntaxClaimUntouched;
var
  V: TVerdict;
begin
  WriteHeadFile('py/cfg.py', RealPy);
  V := Confirmed('py/cfg.py:6', 'the password literal is in the source');
  ApplySyntaxClaimChecks(ClaimOn('py/cfg.py:6', 'Hardcoded password'), DiffsOf('py/cfg.py'), SentBroken, V);
  AssertEquals('CONFIRMED', V.Kind);
  AssertEquals('the password literal is in the source', V.Note);
  V.Kind := 'UNVERIFIABLE';
  V.Note := 'unterminated';
  ApplySyntaxClaimChecks(ClaimOn('py/cfg.py:6', 'Unterminated string'), DiffsOf('py/cfg.py'), SentBroken, V);
  AssertEquals('only a CONFIRMED is checked', 'UNVERIFIABLE', V.Kind);
end;

procedure TTestPhasedSyntaxCheck.TestReportCounters;
var
  C: TClaims;
  V: array of TVerdict;
  P, S: TStrArr;
  Mx: TPhasedMatrixRun;
  D: TJSONData;
  Ctr: TJSONObject;
  i: Integer;
begin
  SetLength(C, 3);
  C[0] := ClaimOn('py/cfg.py:6', 'SyntaxError');
  C[1] := ClaimOn('web/app.js:1', 'SyntaxError');
  C[2] := ClaimOn('py/cfg.py:7', 'Hardcoded password');
  SetLength(V, 3);
  V[0].Kind := 'REFUTED';
  V[0].Note := 'unterminated string';
  V[0].KpCheck := SyntaxFalsePositiveTag;
  V[0].KpReason := 'o arquivo real compila';
  V[1] := Confirmed('web/app.js:1', 'x');
  V[1].KpCheck := SyntaxUncheckedKind;
  V[1].KpReason := 'sem parser para .js';
  V[2] := Confirmed('py/cfg.py:7', 'literal');
  SetLength(P, 3);
  SetLength(S, 3);
  for i := 0 to 2 do
  begin
    V[i].Loc := C[i].Loc;
    P[i] := 'ext';
    S[i] := 'validate';
  end;
  Mx.Mode := pmmPr;
  Mx.SubjectRef := '7';
  Mx.Repo := 'DataBoar/example';
  Mx.PassID := 'pass-syntax';
  Mx.HeadSHA := 'abcdef0123456789abcdef0123456789abcdef01';
  Mx.Transport := 'exec';
  Mx.Isolated := nil;
  D := GetJSON(BuildPhasedReviewReportJSON(Mx, 'ok', 1, 0, 3, 2, 1, 0, C, V, P, S));
  try
    Ctr := TJSONObject(D).Objects['counters'];
    AssertEquals('syntax_false_positives', 1, Ctr.Get('syntax_false_positives', -1));
    AssertEquals('syntax_unchecked', 1, Ctr.Get('syntax_unchecked', -1));
    AssertEquals('redaction_artifacts', 0, Ctr.Get('redaction_artifacts', -1));
  finally
    D.Free;
  end;
end;

procedure TTestPhasedSyntaxCheck.TestSummaryCommentListsDiscardedApart;
var
  Doc: TPhasedReportDoc;
  Body, Discarded, Refuted: string;
  P: Integer;

  procedure Row(i: Integer; const Text, Refutation, KpCheck, KpReason: string);
  begin
    Doc.ClaimRows[i].ID := 'claim-' + IntToStr(i + 1);
    Doc.ClaimRows[i].Severity := 'CRITICAL';
    Doc.ClaimRows[i].FilePath := 'py/cfg.py';
    Doc.ClaimRows[i].Line := IntToStr(i + 6);
    Doc.ClaimRows[i].Verdict := 'refuted';
    Doc.ClaimRows[i].Claim := Text;
    Doc.ClaimRows[i].Refutation := Refutation;
    Doc.ClaimRows[i].KpCheck := KpCheck;
    Doc.ClaimRows[i].KpReason := KpReason;
    SetLength(Doc.ClaimRows[i].Opinions, 1);
    Doc.ClaimRows[i].Opinions[0].Stage := 'validate';
    Doc.ClaimRows[i].Opinions[0].Profile := 'ext';
    Doc.ClaimRows[i].Opinions[0].Kind := 'confirmed';
    Doc.ClaimRows[i].Opinions[0].Note := 'model said so';
    Doc.ClaimRows[i].Opinions[0].ModelText := 'm';
  end;

begin
  Doc := Default(TPhasedReportDoc);
  Doc.Repo := 'DataBoar/example';
  Doc.PR := '7';
  Doc.HeadSHA := 'abcdef0';
  Doc.ClaimCount := 4;
  Doc.Refuted := 4;
  SetLength(Doc.ClaimRows, 4);
  Row(0, 'FALSO-SINTAXE unterminated string', 'RAZAO-PY o arquivo real compila', SyntaxFalsePositiveTag,
    'RAZAO-PY o arquivo real compila');
  Row(1, 'ARTEFATO unterminated string', 'RAZAO-RED linha redigida', RedactionArtifactTag, 'RAZAO-RED linha redigida');
  Row(2, 'REFUTADA-NORMAL sql injection', 'o parâmetro é bind', '', '');
  { S2: a model whose refutation starts with the KP's tag is a model refutation, not a KP discard }
  Row(3, 'IMITA-TAG token leak', SyntaxFalsePositiveTag + ': o modelo escreveu isto', '', '');
  Body := BuildPhasedSummaryComment(Doc);
  P := Pos('<details><summary>Descartadas pelo KP (2)', Body);
  AssertTrue('the discards are listed apart, never hidden', P > 0);
  Discarded := Copy(Body, P, Pos('</details>', Copy(Body, P, MaxInt)));
  AssertTrue('with the claim text', Pos('FALSO-SINTAXE unterminated string', Discarded) > 0);
  AssertTrue('and the artifact', Pos('ARTEFATO unterminated string', Discarded) > 0);
  AssertTrue('with the KP reason', Pos('RAZAO-PY', Discarded) > 0);
  AssertTrue('with file:line', Pos('`py/cfg.py:6`', Discarded) > 0);
  AssertFalse('a model refutation is not a discard', Pos('REFUTADA-NORMAL', Discarded) > 0);
  AssertFalse('S2: nor one that imitates the tag', Pos('IMITA-TAG', Discarded) > 0);
  P := Pos('<details><summary>Refutadas (2)', Body);
  AssertTrue('the model refutations keep their own list', P > 0);
  Refuted := Copy(Body, P, Pos('</details>', Copy(Body, P, MaxInt)));
  AssertTrue(Pos('REFUTADA-NORMAL', Refuted) > 0);
  AssertTrue(Pos('IMITA-TAG', Refuted) > 0);
  AssertFalse('a discard is not repeated among the refuted', Pos('FALSO-SINTAXE', Refuted) > 0);
end;

procedure TTestPhasedSyntaxCheck.TestParseRefusesSymlinkedDirectory;
var
  Reason: string;
begin
  WriteHeadFile('real/ok.py', RealPy);
  AssertEquals(0, fpSymlink(PChar(FRoot + '/real'), PChar(FRoot + '/lnk')));
  AssertTrue('S1: the real directory parses', ParsePythonFile(FRoot, 'real/ok.py', Reason) = spParses);
  AssertTrue('S1: a symlink in an intermediate directory is refused',
    ParsePythonFile(FRoot, 'lnk/ok.py', Reason) = spUnavailable);
  AssertTrue('and the reason is said', Reason <> '');
end;

procedure TTestPhasedSyntaxCheck.TestParseSaysPythonVersion;
var
  Reason: string;
begin
  WriteHeadFile('py/cfg.py', RealPy);
  AssertTrue(ParsePythonFile(FRoot, 'py/cfg.py', Reason) = spParses);
  AssertEquals('S4: the reason names the python3 that compiled', 'python3 3.', Copy(Reason, 1, 10));
  WriteHeadFile('py/bad.py', BrokenPy);
  AssertTrue(ParsePythonFile(FRoot, 'py/bad.py', Reason) = spFails);
  AssertEquals('python3 3.', Copy(Reason, 1, 10));
end;

procedure TTestPhasedSyntaxCheck.TestRealFindingsWithSyntaxWordsStand;
const
  SentGo = 'Code of cmd/db.go around line 12 ("<n>| " is the line number):' + LineEnding +
    '~~~code' + LineEnding + '12| password := "[REDACTED:secret]"' + LineEnding + '~~~' + LineEnding;

  { contrato 17 (5.45): a claim that only mentions syntax, on a Python file that compiles, stands with the note
    sintaxe_citada_arquivo_compila; Mark is the kp_check expected }
  procedure Stands(const Loc, Name, ClaimText, Note, Sent: string; const Mark: string = '');
  var
    V: TVerdict;
  begin
    V := Confirmed(Loc, Note);
    ApplySyntaxClaimChecks(ClaimOn(Loc, ClaimText), DiffsOf(Name), Sent, V);
    AssertEquals('B1 stands: ' + ClaimText + ' / ' + Note, 'CONFIRMED', V.Kind);
    AssertEquals('B1 KP mark: ' + ClaimText, Mark, V.KpCheck);
    AssertEquals('B1 note kept: ' + ClaimText, Note, V.Note);
  end;

begin
  WriteHeadFile('py/cfg.py', RealPy);
  WriteHeadFile('cmd/db.go', 'package main' + LineEnding);
  Stands('py/cfg.py:6', 'py/cfg.py', 'Auth bypass: a token parse error in verify() is swallowed',
    'the except swallows the parse error', SentBroken, SyntaxCitedCompilesKind);
  Stands('py/cfg.py:6', 'py/cfg.py', 'DB connection left unclosed on the error path (DoS)',
    'unclosed connection', SentBroken);
  Stands('py/cfg.py:6', 'py/cfg.py', 'Hardcoded database password',
    'Confirmado: não é erro de sintaxe, é senha real', SentBroken);
  Stands('cmd/db.go:12', 'cmd/db.go', 'Hardcoded database password', 'not a syntax error, real credential',
    SentGo);
  Stands('py/cfg.py:6', 'py/cfg.py', 'Hardcoded password; this is not a syntax error',
    'unterminated? no: the literal is real', SentBroken, SyntaxCitedCompilesKind);
end;

procedure TTestPhasedSyntaxCheck.TestSemanticParseClaimUntouchedOnCompilingPy;
var
  V: TVerdict;
begin
  WriteHeadFile('py/cfg.py', RealPy);
  V := Confirmed('py/cfg.py:6', 'runtime JSON payload is invalid');
  ApplySyntaxClaimChecks(ClaimOn('py/cfg.py:6', 'the dict fails to parse'), DiffsOf('py/cfg.py'), SentPlain, V);
  AssertEquals('B1: semantic parse failure is not file syntax', 'CONFIRMED', V.Kind);
  { contrato 17: 'fails to parse' is a mention; on a compiling Python file it is noted, never refuted }
  AssertEquals(SyntaxCitedCompilesKind, V.KpCheck);
  AssertEquals('runtime JSON payload is invalid', V.Note);
end;

procedure TTestPhasedSyntaxCheck.TestModelNoteWithTagIsNotAKpDiscard;
var
  Vs: array of TVerdict;
begin
  SetLength(Vs, 3);
  Vs[0].Kind := 'REFUTED';
  Vs[0].Note := SyntaxFalsePositiveTag + ': o modelo escreveu a etiqueta';
  Vs[1].Kind := 'REFUTED';
  Vs[1].Note := RedactionArtifactTag + ': idem';
  Vs[2] := Confirmed('a.js:1', 'x [kp: sintaxe não checada no arquivo real: imitado]');
  AssertEquals('S2: a model note never counts as the KP', 0, CountSyntaxFalsePositives(Vs));
  AssertEquals(0, CountRedactionArtifacts(Vs));
  AssertEquals(0, CountSyntaxUnchecked(Vs));
end;

initialization
  RegisterTest(TTestPhasedSyntaxCheck);
end.
