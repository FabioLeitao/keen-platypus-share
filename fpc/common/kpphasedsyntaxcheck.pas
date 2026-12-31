unit kpphasedsyntaxcheck;

{$mode objfpc}{$H+}

{ The syntax claim against the real file (keen-platypus#533; field case: data-boar#2436, where two models
  confirmed a false CRITICAL "unterminated string" on tests/test_postgres_posture_integration.py:143 from
  a redacted prompt, while the file at the head parses). A CONFIRMED syntax claim (IsSyntaxClaim of kpphasedredaction)
  never stands on what the model read alone:
    1. a Python file of the head that compiles (compile() under python3 -I, as py_compile does but with no
       .pyc written; never imported nor run) refutes it:
       falso_positivo_sintaxe;
    2. a Python file that does NOT compile keeps it CONFIRMED (a real error), and the redaction check does
       not touch it;
    3. without a parser (another language, no python3, file not readable at the head), the redaction check
       of kpphasedredaction runs; if it does not refute either, the claim stays CONFIRMED with a note that
       the real file was not checked, and counters.syntax_unchecked counts it.
  The path comes from the diff (Diffs[Claim.FileIdx].Name), never from the model's Loc. The head root is
  the checkout (--base, PR with grounding) or the head files stage 1 fetched (--diff-only). A claim this
  check or the redaction check refuted is discarded by the KP: it is listed apart in the PR comment. }

interface

uses
  Classes, SysUtils, kpphasedclaims, kpphaseddiff;

type
  TSyntaxParse = (spParses, spFails, spUnavailable);

const
  SyntaxFalsePositiveTag = 'falso_positivo_sintaxe';
  SyntaxUncheckedTag = '[kp: sintaxe não checada no arquivo real';
  SyntaxUncheckedKind = 'sintaxe_nao_checada';
  { contract 17: a CONFIRMED that only mentions syntax, on a Python file of the head that compiles; never a
    discard, never counted by the KP }
  SyntaxCitedCompilesKind = 'sintaxe_citada_arquivo_compila';

var
  { the root the head files are read from ('' = none); set by the run before stage 2 }
  GSyntaxHeadRoot: string = '';

{ parses Root/RelPath as Python; Reason says why when spUnavailable, or names python3 on success/failure (S4) }
function ParsePythonFile(const Root, RelPath: string; out Reason: string): TSyntaxParse;
{ the two defences, in order, on a CONFIRMED verdict of a syntax claim (B1: only Claim.Text) }
procedure ApplySyntaxClaimChecks(const Claim: TClaim; const Diffs: TFileDiffs; const Sent: string;
  var Verdict: TVerdict);
{ counters.syntax_false_positives and counters.syntax_unchecked }
function CountSyntaxFalsePositives(const Verdicts: array of TVerdict): Integer;
function CountSyntaxUnchecked(const Verdicts: array of TVerdict): Integer;
{ a refuted claim the KP discarded deterministically (legacy reports: refutation prefix) }
function RefutationDiscardedByKP(const Refutation: string): Boolean;
{ whether a KpCheck kind is a discard of the KP (the claim is refuted by the KP, listed apart) }
function KpCheckDiscards(const Kind: string): Boolean;

implementation

uses
  BaseUnix, kpcommon, kpphasedredaction, kpphasedstage1;

const
  { exit 0 = compiles, 3 = SyntaxError/ValueError (a NUL byte), 2 = not readable }
  PyCompileScript =
    'import sys' + LineEnding +
    'try:' + LineEnding +
    '    src = open(sys.argv[1], "rb").read()' + LineEnding +
    'except OSError:' + LineEnding +
    '    sys.exit(2)' + LineEnding +
    'try:' + LineEnding +
    '    compile(src, "<head>", "exec", dont_inherit=True)' + LineEnding +
    'except (SyntaxError, ValueError):' + LineEnding +
    '    sys.exit(3)' + LineEnding;

function Python3VersionPrefix(const Py: string): string;
var
  Out: string;
  Code: Integer;
  L: string;
begin
  Result := '';
  if Py = '' then
    Exit;
  RunCapture(Py, ['--version'], 5000, Out, Code);
  L := Trim(Out);
  if Pos('Python ', L) = 1 then
    Result := 'python3 ' + Copy(L, 8, MaxInt)
  else if L <> '' then
    Result := 'python3 ' + L;
end;

{ S1: every path component under Root must exist and must not be a symlink }
function HeadPathHasSymlink(const Root, RelPath: string): Boolean;
var
  Parts: TStringList;
  Cur, Comp: string;
  St: Stat;
  i: Integer;
begin
  Result := False;
  Cur := ExcludeTrailingPathDelimiter(Root);
  Parts := TStringList.Create;
  try
    Parts.Delimiter := '/';
    Parts.StrictDelimiter := True;
    Parts.DelimitedText := StringReplace(RelPath, PathDelim, '/', [rfReplaceAll]);
    for i := 0 to Parts.Count - 1 do
    begin
      Comp := Parts[i];
      if (Comp = '') or (Comp = '.') then
        Continue;
      if Comp = '..' then
        Exit(True);
      Cur := IncludeTrailingPathDelimiter(Cur) + Comp;
      if fpLstat(PChar(Cur), St) <> 0 then
        Exit(True);
      if fpS_ISLNK(St.st_mode) then
        Exit(True);
    end;
  finally
    Parts.Free;
  end;
end;

function ParsePythonFile(const Root, RelPath: string; out Reason: string): TSyntaxParse;
var
  Path, Py, Out, Ver: string;
  St: Stat;
  Code: Integer;
begin
  Result := spUnavailable;
  Reason := '';
  if Root = '' then
  begin
    Reason := 'sem os arquivos do head';
    Exit;
  end;
  if not Stage1SafeRelPath(RelPath) then
  begin
    Reason := 'caminho recusado';
    Exit;
  end;
  if HeadPathHasSymlink(Root, RelPath) then
  begin
    Reason := 'caminho com symlink fora da raiz do head';
    Exit;
  end;
  Path := IncludeTrailingPathDelimiter(Root) + RelPath;
  if (fpLstat(Path, St) <> 0) or not fpS_ISREG(St.st_mode) then
  begin
    Reason := 'arquivo ausente no head ou não regular';
    Exit;
  end;
  if fpS_ISLNK(St.st_mode) then
  begin
    Reason := 'arquivo é symlink';
    Exit;
  end;
  Py := Which('python3');
  if Py = '' then
  begin
    Reason := 'sem python3';
    Exit;
  end;
  Ver := Python3VersionPrefix(Py);
  { RunCapture is True only on exit 0; the exit code decides (a timeout is neither 0 nor 3) }
  Code := -1;
  RunCapture(Py, ['-I', '-c', PyCompileScript, Path], 20000, Out, Code);
  case Code of
    0:
      begin
        Result := spParses;
        Reason := Ver;
      end;
    3:
      begin
        Result := spFails;
        Reason := Ver;
      end;
  else
    Reason := Ver;
    if Reason <> '' then
      Reason := Reason + ': ';
    Reason := Reason + 'python3 saiu ' + IntToStr(Code) + ' (ou não respondeu em 20 s)';
  end;
end;

{ whether the file part of the model's Loc is the diff file }
function LocNamesFile(const Loc, Name: string): Boolean;
var
  P: Integer;
  F: string;
begin
  F := Trim(Loc);
  P := Length(F);
  while (P > 0) and (F[P] <> ':') do
    Dec(P);
  if P > 0 then
    F := Copy(F, 1, P - 1);
  if Copy(F, 1, 2) = './' then
    Delete(F, 1, 2);
  Result := F = Name;
end;

procedure ApplySyntaxClaimChecks(const Claim: TClaim; const Diffs: TFileDiffs; const Sent: string;
  var Verdict: TVerdict);
var
  Name, Ext, Reason: string;
  LocOk: Boolean;
begin
  if Verdict.Kind <> 'CONFIRMED' then
    Exit;
  Name := '';
  if (Claim.FileIdx >= 0) and (Claim.FileIdx <= High(Diffs)) then
    Name := Diffs[Claim.FileIdx].Name;
  Ext := LowerCase(ExtractFileExt(Name));
  LocOk := (Name <> '') and LocNamesFile(Claim.Loc, Name);
  if not IsSyntaxClaim(Claim.Text) then
  begin
    { contract 17: a mere mention never refutes; on a Python file of the head that compiles it is noted, and
      otherwise nothing (neither redaction_artifact nor sintaxe_nao_checada) }
    if LocOk and ((Ext = '.py') or (Ext = '.pyi')) and ClaimMentionsSyntax(Claim.Text) and
      (ParsePythonFile(GSyntaxHeadRoot, Name, Reason) = spParses) then
    begin
      Verdict.KpCheck := SyntaxCitedCompilesKind;
      Verdict.KpReason := 'o arquivo real do head (' + Name + ') compila no Python; a alegação cita sintaxe ' +
        'junto com outro efeito, e o KP não a descarta';
      if Reason <> '' then
        Verdict.KpReason := Reason + ': ' + Verdict.KpReason;
    end;
    Exit;
  end;
  if Name = '' then
    Reason := 'arquivo fora do diff'
  else if not LocNamesFile(Claim.Loc, Name) then
    Reason := 'a alegação cita outro arquivo'
  else if (Ext <> '.py') and (Ext <> '.pyi') then
  begin
    if Ext = '' then
      Reason := 'sem parser para este arquivo'
    else
      Reason := 'sem parser para ' + Ext;
  end
  else
    case ParsePythonFile(GSyntaxHeadRoot, Name, Reason) of
      spParses:
        begin
          Verdict.Kind := 'REFUTED';
          Verdict.KpCheck := SyntaxFalsePositiveTag;
          if Reason <> '' then
            Verdict.KpReason := Reason + ': o arquivo real do head (' + Name +
              ') compila no Python; a alegação de sintaxe não se sustenta'
          else
            Verdict.KpReason := 'o arquivo real do head (' + Name +
              ') compila no Python; a alegação de sintaxe não se sustenta';
          Exit;
        end;
      spFails:
        Exit; { a real syntax error: the claim stands }
    end;
  if not LocOk then
  begin
    Verdict.KpCheck := SyntaxUncheckedKind;
    Verdict.KpReason := Reason;
    Exit;
  end;
  ApplyRedactionArtifactCheck(Claim, Sent, Verdict);
  if Verdict.Kind = 'CONFIRMED' then
  begin
    Verdict.KpCheck := SyntaxUncheckedKind;
    Verdict.KpReason := Reason;
  end;
end;

function CountSyntaxFalsePositives(const Verdicts: array of TVerdict): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(Verdicts) do
    if (Verdicts[i].Kind = 'REFUTED') and (Verdicts[i].KpCheck = SyntaxFalsePositiveTag) then
      Inc(Result);
end;

function CountSyntaxUnchecked(const Verdicts: array of TVerdict): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(Verdicts) do
    if (Verdicts[i].Kind = 'CONFIRMED') and (Verdicts[i].KpCheck = SyntaxUncheckedKind) then
      Inc(Result);
end;

function KpCheckDiscards(const Kind: string): Boolean;
begin
  Result := (Kind = SyntaxFalsePositiveTag) or (Kind = RedactionArtifactTag);
end;

function RefutationDiscardedByKP(const Refutation: string): Boolean;
begin
  Result := (Copy(Refutation, 1, Length(SyntaxFalsePositiveTag)) = SyntaxFalsePositiveTag) or
    (Copy(Refutation, 1, Length(RedactionArtifactTag)) = RedactionArtifactTag);
end;

end.