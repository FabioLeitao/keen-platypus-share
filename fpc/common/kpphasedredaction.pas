unit kpphasedredaction;

{$mode objfpc}{$H+}

{ The redaction artifact (keen-platypus#533; field case: data-boar#2436, a false CRITICAL).
  What goes to an external tier passes through kp-redact first. A model that reads a redacted line
  and claims a syntax error there (an unterminated string, a parse error) judges the redaction, not
  the code: such a CONFIRMED never stands. The check reads the prompt the answering call actually
  sent (GLastSentPrompt of kpphasedladder): a local tier saw the real code, so its prompt carries no
  marker and nothing changes. A claim whose excerpt is not in that prompt (line outside every hunk,
  file outside the diff) is not overturned here: there is no sent line to read. }

interface

uses
  Classes, SysUtils, kpphasedclaims;

const
  { the tag that starts the note of a claim this check refuted; the report counts it }
  RedactionArtifactTag = 'redaction_artifact';
  RedactionArtifactNote = RedactionArtifactTag +
    ': a alegação de sintaxe cita uma linha que chegou ao modelo redigida ([REDACTED]); ' +
    'o modelo julgou a redação, não o código';
  RedactionArtifactReason = 'a alegação de sintaxe cita uma linha que chegou ao modelo redigida ' +
    '([REDACTED]); o modelo julgou a redação, não o código';

{ whether Claim.Text says the file itself does not parse or compile; never the model note (B1) }
function IsSyntaxClaim(const S: string): Boolean;
{ contract 17 (5.45, revisão de 03/dez): whether the text mentions syntax anywhere (the list T); never refutes,
  at most annotates; IsSyntaxClaim implies it }
function ClaimMentionsSyntax(const S: string): Boolean;
{ whether a line First..Last of the "<n>| code" excerpt in Sent carries a redaction marker }
function SentLinesRedacted(const Sent: string; First, Last: Integer): Boolean;
{ whether a CONFIRMED of this claim, with this note, over this sent prompt is a redaction artifact }
function RedactionArtifactOverturns(const Claim: TClaim; const Note, Sent: string): Boolean;
function RedactionArtifactOverturns(const Claim: TClaim; const Sent: string): Boolean;
{ turns a CONFIRMED that is a redaction artifact into REFUTED, with RedactionArtifactNote }
procedure ApplyRedactionArtifactCheck(const Claim: TClaim; const Sent: string; var Verdict: TVerdict);
{ counters.redaction_artifacts: the REFUTED verdicts whose KpCheck is RedactionArtifactTag }
function CountRedactionArtifacts(const Verdicts: array of TVerdict): Integer;

implementation

uses
  kpphaseddiff, kpphasedsyntaxclaim;

{ contract 17 (5.45, revisão de 03/dez): the closed grammar of kpphasedsyntaxclaim replaces the word lists }
function IsSyntaxClaim(const S: string): Boolean;
begin
  Result := SyntaxClaimStrict(S);
end;

function ClaimMentionsSyntax(const S: string): Boolean;
begin
  Result := SyntaxClaimMentions(S);
end;

function SentLinesRedacted(const Sent: string; First, Last: Integer): Boolean;
var
  Lines: TStringList;
  i, j, N: Integer;
  Ln: string;
begin
  Result := False;
  if (Sent = '') or (First < 1) then
    Exit;
  if Last < First then
    Last := First;
  Lines := TStringList.Create;
  try
    Lines.Text := Sent;
    for i := 0 to Lines.Count - 1 do
    begin
      Ln := TrimLeft(Lines[i]);
      j := 1;
      while (j <= Length(Ln)) and (Ln[j] in ['0'..'9']) do
        Inc(j);
      if (j = 1) or (j > Length(Ln)) or (Ln[j] <> '|') then
        Continue;
      N := StrToIntDef(Copy(Ln, 1, j - 1), 0);
      if (N >= First) and (N <= Last) and (Pos('[REDACTED', Ln) > 0) then
        Exit(True);
    end;
  finally
    Lines.Free;
  end;
end;

function RedactionArtifactOverturns(const Claim: TClaim; const Sent: string): Boolean;
var
  First, Last: Integer;
begin
  Result := False;
  if not IsSyntaxClaim(Claim.Text) then
    Exit;
  ClaimLineRange(Claim.Loc, First, Last);
  Result := SentLinesRedacted(Sent, First, Last);
end;

function RedactionArtifactOverturns(const Claim: TClaim; const Note, Sent: string): Boolean;
begin
  Result := RedactionArtifactOverturns(Claim, Sent); { Note ignored: B1 decides from Claim.Text only }
end;

procedure ApplyRedactionArtifactCheck(const Claim: TClaim; const Sent: string; var Verdict: TVerdict);
begin
  if (Verdict.Kind = 'CONFIRMED') and RedactionArtifactOverturns(Claim, Sent) then
  begin
    Verdict.Kind := 'REFUTED';
    Verdict.KpCheck := RedactionArtifactTag;
    Verdict.KpReason := RedactionArtifactReason;
  end;
end;

function CountRedactionArtifacts(const Verdicts: array of TVerdict): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(Verdicts) do
    if (Verdicts[i].Kind = 'REFUTED') and (Verdicts[i].KpCheck = RedactionArtifactTag) then
      Inc(Result);
end;

end.