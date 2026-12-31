unit kpphasedclaims;

{$mode objfpc}{$H+}

{ The line protocol of the answers: CLAIM/VERDICT, the claim caps and text sanitising.
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils;

const
  ModelValueMax = 128;                 { a model, profile or provider name in the report }

type
  TStrArr = array of string;

  TClaim = record
    Loc: string;
    Severity: string;
    Text: string;
    FileIdx: Integer;   { index of the file diff whose stage raised it; -1 unknown }
    OutOfDiff: Boolean; { claim line falls outside every new-side hunk of that file's diff }
    Stage: string;      { 5.25: the matrix stage that raised it }
    Profile: string;    { 5.25: the profile that raised it ("(ativo)" for the active one) }
  end;
  TClaims = array of TClaim;

  TVerdict = record
    Kind: string;
    Loc: string;
    Note: string;      { the model's note, as the model wrote it }
    KpCheck: string;   { a deterministic check of the KP that marked this verdict ('' = none) }
    KpReason: string;  { why, in the KP's words }
  end;

  { a claim cut by KP_REVIEW_PHASED_MAX_CLAIMS: over the limit of one answer, or over the total budget }
  TCappedClaim = record
    Claim: TClaim;
    Cap: string;        { per_answer | total }
    Stage: string;      { per_answer: the stage id }
    SourceFile: string; { per_answer: the diff file that was asked }
  end;
  TCappedClaims = array of TCappedClaim;


function SanitizeOneLine(const S: string; MaxLen: Integer): string;
function NormalizeClaimLoc(const Loc: string): string;
function TildeFence(const Values: array of string): string;
function CountClaimsFor(const All: TClaims; FileIdx: Integer): Integer;
function PriorClaimsText(const All: TClaims; FileIdx: Integer): string;
function ParseClaims(const Text: string; MaxClaims: Integer): TClaims;
function ParseClaimsEx(const Text: string; MaxClaims: Integer; out Dropped: Integer): TClaims;
function ClaimFileOf(const Loc: string): string;
function AnswerSaysNoClaims(const Text: string): Boolean;
{ a NO_CLAIMS|<file> line of a batch answer (contract 12, 5.45): True with the path, never with an empty one }
function ParseNoClaimsFileLine(const Line: string; out FilePath: string): Boolean;
{ the answer has at least one NO_CLAIMS|<file> line }
function AnswerHasFileNoClaims(const Text: string): Boolean;
function ParseVerdict(const Text: string): TVerdict;
function SeverityRank(const Sev: string): Integer;
function ParseClaimsCapped(const Text: string; MaxClaims: Integer; out Dropped: Integer;
  out Excess: TClaims): TClaims;
function PerAnswerCapLine(const StageId, FileName: string; N, MaxClaims: Integer): string;
procedure AddPerAnswerCapped(var Capped: TCappedClaims; const Excess: TClaims;
  const StageId, FileName: string);
procedure DropCappedAlreadyKept(var Capped: TCappedClaims; const All: TClaims);
function ApplyTotalClaimCap(var All: TClaims; MaxClaims: Integer; var Capped: TCappedClaims): string;
function HasClaim(const All: TClaims; const C: TClaim): Boolean;

implementation

uses
  fpjson, jsonparser, DateUtils, kpreviewtier0, kpsecuretemp, kpsqlitero, kpphasedlog, kpphasedrefusal;

{ Text written by a third party (a PR or issue title) goes into the instruction part of a prompt: one line,
  no control characters, no double quote (the templates quote it), and a length cap that never cuts a
  UTF-8 sequence in half. }
function SanitizeOneLine(const S: string; MaxLen: Integer): string;
var
  i, k, n, need: Integer;
  b: Byte;
  C: Char;
  LastSpace: Boolean;
begin
  Result := '';
  LastSpace := True;
  for i := 1 to Length(S) do
  begin
    C := S[i];
    if (C < ' ') or (C = #127) or (C = ' ') then
    begin
      if not LastSpace then
        Result := Result + ' ';
      LastSpace := True;
    end
    else
    begin
      if C = '"' then
        C := '''';
      Result := Result + C;
      LastSpace := False;
    end;
  end;
  Result := Trim(Result);
  if (MaxLen > 0) and (Length(Result) > MaxLen) then
  begin
    Result := Copy(Result, 1, MaxLen);
    { drop a UTF-8 sequence the cut left incomplete: find its lead byte and count the bytes that follow it }
    k := Length(Result);
    n := 0;
    while (k > 0) and ((Ord(Result[k]) and $C0) = $80) and (n < 3) do
    begin
      Dec(k);
      Inc(n);
    end;
    if k > 0 then
    begin
      b := Ord(Result[k]);
      if b >= $F0 then
        need := 3
      else if b >= $E0 then
        need := 2
      else if b >= $C0 then
        need := 1
      else
        need := 0;
      if (need > 0) and (n < need) then
        SetLength(Result, k - 1);
    end;
  end;
end;

{ A claim location is produced by a model that has read untrusted text, and it reaches the skill line and the prompts of the
  next passes. It keeps its shape file:line (or file:first-last) and nothing rides on the line part; anything else is not a
  location and the claim is dropped (empty result). }
function NormalizeClaimLoc(const Loc: string): string;
var
  P, i, j: Integer;
  FileName, Rest: string;
begin
  Result := '';
  P := 0;
  for i := Length(Loc) downto 1 do
    if Loc[i] = ':' then
    begin
      P := i;
      Break;
    end;
  if P < 2 then
    Exit;
  FileName := Trim(Copy(Loc, 1, P - 1));
  Rest := Trim(Copy(Loc, P + 1, Length(Loc)));
  i := 1;
  while (i <= Length(Rest)) and (Rest[i] in ['0'..'9']) do
    Inc(i);
  { a line number has at most nine digits: a longer run is not a location }
  if (i = 1) or (i > 10) or (FileName = '') then
    Exit;
  Result := FileName + ':' + Copy(Rest, 1, i - 1);
  if (i < Length(Rest)) and (Rest[i] = '-') and (Rest[i + 1] in ['0'..'9']) then
  begin
    j := i + 1;
    while (j <= Length(Rest)) and (Rest[j] in ['0'..'9']) do
      Inc(j);
    if j - i - 1 > 9 then
      Exit('');
    Result := Result + '-' + Copy(Rest, i + 1, j - i - 1);
  end;
end;

{ The file of a claim location: everything before the LAST colon, the same split NormalizeClaimLoc makes. }
function ClaimFileOf(const Loc: string): string;
var
  i: Integer;
begin
  Result := '';
  for i := Length(Loc) downto 1 do
    if Loc[i] = ':' then
      Exit(Trim(Copy(Loc, 1, i - 1)));
end;

{ The fence that wraps untrusted text in a prompt: at least four tildes and always longer than the longest run of
  tildes in any value, so no line of the wrapped text can close it early. Templates write it as {fence}. }
function TildeFence(const Values: array of string): string;
var
  i, j, Run, Best: Integer;
begin
  Best := 3;
  for i := 0 to High(Values) do
  begin
    Run := 0;
    for j := 1 to Length(Values[i]) do
      if Values[i][j] = '~' then
      begin
        Inc(Run);
        if Run > Best then
          Best := Run;
      end
      else
        Run := 0;
  end;
  Result := StringOfChar('~', Best + 1);
end;

function HasClaim(const All: TClaims; const C: TClaim): Boolean;
var
  k: Integer;
begin
  Result := False;
  for k := 0 to High(All) do
    if (All[k].FileIdx = C.FileIdx) and (All[k].Loc = C.Loc) and (All[k].Text = C.Text) then
      Exit(True);
end;

function CountClaimsFor(const All: TClaims; FileIdx: Integer): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(All) do
    if All[i].FileIdx = FileIdx then
      Inc(Result);
end;

{ what earlier rows raised on this file, fed to the next question }
function PriorClaimsText(const All: TClaims; FileIdx: Integer): string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(All) do
    if All[i].FileIdx = FileIdx then
      Result := Result + 'CLAIM|' + All[i].Loc + '|' + All[i].Severity + '|' + All[i].Text + LineEnding;
  if Result = '' then
    Result := '(nothing raised so far)' + LineEnding;
end;

function SeverityRank(const Sev: string): Integer;
begin
  if Sev = 'CRITICAL' then
    Result := 4
  else if Sev = 'HIGH' then
    Result := 3
  else if Sev = 'MEDIUM' then
    Result := 2
  else if Sev = 'LOW' then
    Result := 1
  else
    Result := 0;
end;

function StripLead(const S: string): string;
var
  i: Integer;
begin
  i := 1;
  while (i <= Length(S)) and (S[i] in [' ', #9, '`', '*', '-', '>', '_']) do
    Inc(i);
  Result := Copy(S, i, MaxInt);
end;

function StripTrail(const S: string): string;
var
  n: Integer;
begin
  n := Length(S);
  while (n > 0) and (S[n] in [' ', #9, '`', '*', '.', '_']) do
    Dec(n);
  Result := Copy(S, 1, n);
end;

function SplitPipes(const Line: string; MaxParts: Integer): TStrArr;
var
  Rest: string;
  P: Integer;
begin
  SetLength(Result, 0);
  Rest := Line;
  while True do
  begin
    P := Pos('|', Rest);
    if (P = 0) or (Length(Result) = MaxParts - 1) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Rest;
      Break;
    end;
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Copy(Rest, 1, P - 1);
    Rest := Copy(Rest, P + 1, MaxInt);
  end;
end;

function ParseClaims(const Text: string; MaxClaims: Integer): TClaims;
var
  Dropped: Integer;
begin
  Result := ParseClaimsEx(Text, MaxClaims, Dropped);
end;

function ParseClaimsEx(const Text: string; MaxClaims: Integer; out Dropped: Integer): TClaims;
var
  Excess: TClaims;
begin
  Result := ParseClaimsCapped(Text, MaxClaims, Dropped, Excess);
end;

{ Excess: the valid claims of the answer past MaxClaims, which used to vanish without a count
  (keen-platypus#464). Dropped keeps its meaning of before: bad lines up to the cap. }
function ParseClaimsCapped(const Text: string; MaxClaims: Integer; out Dropped: Integer;
  out Excess: TClaims): TClaims;
var
  SL: TStringList;
  i, j, P: Integer;
  Line: string;
  Parts: TStrArr;
  Loc, Sev, Body: string;
  Dup, Full: Boolean;
begin
  SetLength(Result, 0);
  SetLength(Excess, 0);
  Dropped := 0;
  Full := False;
  SL := TStringList.Create;
  try
    SL.Text := Text;
    for i := 0 to SL.Count - 1 do
    begin
      { the marker may follow prose on the same line: agent message chunks are concatenated }
      Line := Trim(SL[i]);
      P := Pos('CLAIM|', Line);
      if P = 0 then
        Continue;
      Parts := SplitPipes(Copy(Line, P + 6, MaxInt), 3);
      if Length(Parts) < 3 then
        Continue;
      Loc := Trim(Parts[0]);
      Sev := UpperCase(Trim(Parts[1]));
      Body := Trim(Parts[2]);
      { a placeholder echoed from the prompt ("<file>:<line>") is not a claim, and is not counted }
      if ((Loc <> '') and (Loc[1] = '<')) or ((Body <> '') and (Body[1] = '<')) then
        Continue;
      { a real claim without a location or a body is not silently lost either: the caller reports it }
      if (Loc = '') or (Pos(':', Loc) = 0) or (Body = '') then
      begin
        if not Full then
          Inc(Dropped);
        Continue;
      end;
      Loc := NormalizeClaimLoc(Loc);
      if Loc = '' then
      begin
        { a claim the model formatted badly is not silently lost: the caller reports how many were dropped }
        if not Full then
          Inc(Dropped);
        Continue;
      end;
      if SeverityRank(Sev) = 0 then
        Sev := 'MEDIUM';
      Dup := False;
      for j := 0 to High(Result) do
        if (Result[j].Loc = Loc) and (Result[j].Text = Body) then
          Dup := True;
      for j := 0 to High(Excess) do
        if (Excess[j].Loc = Loc) and (Excess[j].Text = Body) then
          Dup := True;
      if Dup then
        Continue;
      if Full then
      begin
        SetLength(Excess, Length(Excess) + 1);
        Excess[High(Excess)].Loc := Loc;
        Excess[High(Excess)].Severity := Sev;
        Excess[High(Excess)].Text := Body;
        Excess[High(Excess)].FileIdx := -1;
        Excess[High(Excess)].OutOfDiff := False;
        Continue;
      end;
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)].Loc := Loc;
      Result[High(Result)].Severity := Sev;
      Result[High(Result)].Text := Body;
      Result[High(Result)].FileIdx := -1;
      if (MaxClaims > 0) and (Length(Result) >= MaxClaims) then
        Full := True;
    end;
  finally
    SL.Free;
  end;
end;

function AnswerSaysNoClaims(const Text: string): Boolean;
var
  SL: TStringList;
  i, P: Integer;
  Line: string;
begin
  Result := False;
  SL := TStringList.Create;
  try
    SL.Text := Text;
    for i := 0 to SL.Count - 1 do
    begin
      Line := StripTrail(Trim(SL[i]));
      P := Length(Line) - Length('NO_CLAIMS');
      if (P >= 0) and (Copy(Line, P + 1, MaxInt) = 'NO_CLAIMS') and
        ((P = 0) or not (Line[P] in ['A'..'Z', 'a'..'z', '0'..'9', '_'])) then
        Exit(True);
    end;
  finally
    SL.Free;
  end;
end;

function ParseNoClaimsFileLine(const Line: string; out FilePath: string): Boolean;
var
  L, Rest: string;
  P: Integer;
begin
  Result := False;
  FilePath := '';
  L := Trim(Line);
  while (Length(L) > 0) and (L[Length(L)] in ['.', ' ', #9]) do
    Delete(L, Length(L), 1);
  { contract 12: only a line that starts with NO_CLAIMS| answers a file, and the rest is exactly one path (no
    blank, no pipe). A NO_CLAIMS| quoted inside a claim or after prose never answers the neighbour of a batch. }
  if Copy(L, 1, Length('NO_CLAIMS|')) <> 'NO_CLAIMS|' then
    Exit;
  Rest := Trim(Copy(L, Length('NO_CLAIMS|') + 1, MaxInt));
  if Rest = '' then
    Exit;
  for P := 1 to Length(Rest) do
    if Rest[P] in [' ', #9, '|'] then
      Exit;
  FilePath := Rest;
  Result := True;
end;

function AnswerHasFileNoClaims(const Text: string): Boolean;
var
  SL: TStringList;
  i: Integer;
  F: string;
begin
  Result := False;
  SL := TStringList.Create;
  try
    SL.Text := Text;
    for i := 0 to SL.Count - 1 do
      if ParseNoClaimsFileLine(SL[i], F) then
        Exit(True);
  finally
    SL.Free;
  end;
end;

function LineVerdict(const Line: string; out Kind, Loc, Note: string): Boolean;
var
  P: Integer;
  Body, Head: string;
  Parts: TStrArr;
begin
  Result := False;
  Kind := '';
  Loc := '';
  Note := '';
  P := Pos('VERDICT|', Line);
  Head := UpperCase(Line);
  if P > 0 then
    Body := Copy(Line, P + Length('VERDICT|'), MaxInt)
  else if (Copy(Head, 1, 10) = 'CONFIRMED|') or (Copy(Head, 1, 8) = 'REFUTED|') or
    (Copy(Head, 1, 13) = 'UNVERIFIABLE|') then
    Body := Line
  else
    Exit;
  Parts := SplitPipes(Body, 3);
  if Length(Parts) < 3 then
    Exit;
  Kind := UpperCase(Trim(Parts[0]));
  if (Kind <> 'CONFIRMED') and (Kind <> 'REFUTED') and (Kind <> 'UNVERIFIABLE') then
    Exit;
  Loc := Trim(Parts[1]);
  Note := Trim(Parts[2]);
  Result := True;
end;

function ParseVerdict(const Text: string): TVerdict;
var
  SL: TStringList;
  i: Integer;
  Line, Kind, Loc, Note: string;
begin
  Result.Kind := '';
  Result.Loc := '';
  Result.Note := '';
  SL := TStringList.Create;
  try
    SL.Text := Text;
    for i := 0 to SL.Count - 1 do
    begin
      Line := Trim(SL[i]);
      if Line = '' then
        Continue;
      if not LineVerdict(Line, Kind, Loc, Note) then
        Continue;
      if (Result.Kind <> '') and
        ((Kind <> Result.Kind) or (Loc <> Result.Loc) or (Note <> Result.Note)) then
      begin
        Result.Kind := '';
        Result.Loc := '';
        Result.Note := '';
        Exit;
      end;
      Result.Kind := Kind;
      Result.Loc := Loc;
      Result.Note := Note;
    end;
  finally
    SL.Free;
  end;
end;

{ The log line of a per-answer cut. It must never match the CORTE_RE the revisar-seguranca
  pipeline reads the total cut with: no "de menor severidade". }
function PerAnswerCapLine(const StageId, FileName: string; N, MaxClaims: Integer): string;
begin
  Result := '  - ' + StageId + ' ' + FileName + ': ' + IntToStr(N) +
    ' alegação(ões) além do limite na resposta, cortadas (KP_REVIEW_PHASED_MAX_CLAIMS=' +
    IntToStr(MaxClaims) + ')';
end;

procedure AddPerAnswerCapped(var Capped: TCappedClaims; const Excess: TClaims;
  const StageId, FileName: string);
var
  i, j: Integer;
  Seen: Boolean;
begin
  for i := 0 to High(Excess) do
  begin
    { a later row that gives the same answer does not count the same cut claim twice }
    Seen := False;
    for j := 0 to High(Capped) do
      if (Capped[j].Claim.Loc = Excess[i].Loc) and (Capped[j].Claim.Text = Excess[i].Text) then
        Seen := True;
    if Seen then
      Continue;
    SetLength(Capped, Length(Capped) + 1);
    Capped[High(Capped)].Claim := Excess[i];
    Capped[High(Capped)].Cap := 'per_answer';
    Capped[High(Capped)].Stage := StageId;
    Capped[High(Capped)].SourceFile := FileName;
  end;
end;

{ A claim cut from one answer but raised within the cap by another row was reviewed: it is not cut. }
procedure DropCappedAlreadyKept(var Capped: TCappedClaims; const All: TClaims);
var
  i, k: Integer;
  Keep: TCappedClaims;
begin
  Keep := nil;
  for i := 0 to High(Capped) do
  begin
    if HasClaim(All, Capped[i].Claim) then
      Continue;
    k := Length(Keep);
    SetLength(Keep, k + 1);
    Keep[k] := Capped[i];
  end;
  Capped := Keep;
end;

{ All is already sorted by severity, highest first. Returns the stdout line of the total cut
  (byte for byte the one the CORTE_RE of the revisar-seguranca pipeline reads), or ''. }
function ApplyTotalClaimCap(var All: TClaims; MaxClaims: Integer; var Capped: TCappedClaims): string;
var
  i, k: Integer;
begin
  Result := '';
  if (MaxClaims <= 0) or (Length(All) <= MaxClaims) then
    Exit;
  Result := '  - ' + IntToStr(Length(All) - MaxClaims) +
    ' alegação(ões) de menor severidade não validadas (KP_REVIEW_PHASED_MAX_CLAIMS=' +
    IntToStr(MaxClaims) + ')';
  for i := MaxClaims to High(All) do
  begin
    k := Length(Capped);
    SetLength(Capped, k + 1);
    Capped[k].Claim := All[i];
    Capped[k].Cap := 'total';
    Capped[k].Stage := '';
    Capped[k].SourceFile := '';
  end;
  SetLength(All, MaxClaims);
end;

end.
