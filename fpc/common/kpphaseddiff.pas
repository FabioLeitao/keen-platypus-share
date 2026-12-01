unit kpphaseddiff;

{$mode objfpc}{$H+}

{ The per-file diff, hunks, claim in or out of the diff, the files stage 2 skips and the code excerpt.
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, kpphasedclaims;

type
  TFileDiff = record
    Name: string;
    Text: string;
  end;
  TFileDiffs = array of TFileDiff;

  THunkRange = record
    Start: Integer;  { new-side hunk start line (c in @@ -a,b +c,d @@) }
    Count: Integer;  { new-side line count d; 0 = no new lines in that hunk }
  end;
  THunkRanges = array of THunkRange;

  { keen-platypus#464: a file stage 2 did not review, with the stable code of the reason }
  TSkippedFile = record
    Idx: Integer;   { index in the diff list }
    Path: string;
    Reason: string; { the pt-BR text the stdout "skipped" section shows }
    Code: string;   { lockfile | binary | max_file_bytes | max_files }
  end;
  TSkippedFiles = array of TSkippedFile;


function SplitDiffByFile(const Diff: string): TFileDiffs;
function ParseNewSideHunkRanges(const FileDiff: string): THunkRanges;
function ClaimPrimaryLine(const Loc: string): Integer;
function ClaimLineInDiffHunks(const LineNo: Integer; const Ranges: THunkRanges): Boolean;
function ClaimIsInDiff(const Loc: string; const FileDiff: string): Boolean;
function ClaimIsOutOfDiff(const Loc: string; FileIdx: Integer; const Diffs: TFileDiffs): Boolean;
function DiffFileSkipReason(const Name, Text: string; MaxBytes: Integer): string;
function DiffFileSkip(const Name, Text: string; MaxBytes: Integer; out Code: string): string;
function PlanStage2Files(const Diffs: TFileDiffs; MaxFiles, MaxFileBytes: Integer): TSkippedFiles;
{ ---- keen-platypus#466 ---- }
{ the numbered new-side lines of FileDiff around [FirstLine, LastLine]; '' when the diff shows none }
function ClaimCodeExcerpt(const FileDiff: string; FirstLine, LastLine: Integer): string;
{ "19" or "19-25" after the last ':' of the location, the first line read as ClaimPrimaryLine }
procedure ClaimLineRange(const Loc: string; out First, Last: Integer);
function ClaimOutOfDiffSuffix(const C: TClaim): string;
procedure ChooseClaimDiff(const Claim: TClaim; const Diffs: TFileDiffs; out Idx: Integer;
  out WithExcerpt, CitedElsewhere: Boolean);

implementation

uses
  fpjson, jsonparser, DateUtils, kpreviewtier0, kpsecuretemp, kpsqlitero, kpphasedlog, kpphasedrefusal;

function SplitDiffByFile(const Diff: string): TFileDiffs;
var
  SL: TStringList;
  i, P: Integer;
  Line, Cur, Name: string;
  Have: Boolean;

  procedure Flush;
  begin
    if not Have then
      Exit;
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)].Name := Name;
    Result[High(Result)].Text := Cur;
  end;

begin
  SetLength(Result, 0);
  SL := TStringList.Create;
  try
    SL.Text := Diff;
    Have := False;
    Cur := '';
    Name := '';
    for i := 0 to SL.Count - 1 do
    begin
      Line := SL[i];
      if Copy(Line, 1, 11) = 'diff --git ' then
      begin
        Flush;
        Have := True;
        Cur := '';
        P := Pos(' b/', Line);
        while (P > 0) and (Pos(' b/', Copy(Line, P + 1, MaxInt)) > 0) do
          P := P + Pos(' b/', Copy(Line, P + 1, MaxInt));
        if P > 0 then
          Name := Copy(Line, P + 3, MaxInt)
        else
          Name := Trim(Copy(Line, 12, MaxInt));
      end;
      if Have then
        Cur := Cur + Line + LineEnding;
    end;
    Flush;
  finally
    SL.Free;
  end;
end;

procedure ParsePlusHunkSide(const Line: string; out Start, Count: Integer);
var
  i, P, C, D: Integer;
begin
  Start := 0;
  Count := 0;
  P := Pos('+', Line);
  if (P = 0) or (Copy(Line, 1, 2) <> '@@') then
    Exit;
  i := P + 1;
  while (i <= Length(Line)) and (Line[i] = ' ') do
    Inc(i);
  C := 0;
  while (i <= Length(Line)) and (Line[i] in ['0'..'9']) do
  begin
    C := C * 10 + (Ord(Line[i]) - Ord('0'));
    Inc(i);
  end;
  if C < 1 then
    Exit;
  D := 1;
  if (i <= Length(Line)) and (Line[i] = ',') then
  begin
    Inc(i);
    D := 0;
    while (i <= Length(Line)) and (Line[i] in ['0'..'9']) do
    begin
      D := D * 10 + (Ord(Line[i]) - Ord('0'));
      Inc(i);
    end;
  end;
  Start := C;
  Count := D;
end;

function ParseNewSideHunkRanges(const FileDiff: string): THunkRanges;
var
  SL: TStringList;
  i, Start, Count: Integer;
begin
  SetLength(Result, 0);
  SL := TStringList.Create;
  try
    SL.Text := FileDiff;
    for i := 0 to SL.Count - 1 do
    begin
      ParsePlusHunkSide(SL[i], Start, Count);
      if Start < 1 then
        Continue;
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)].Start := Start;
      Result[High(Result)].Count := Count;
    end;
  finally
    SL.Free;
  end;
end;

function ClaimPrimaryLine(const Loc: string): Integer;
var
  P, i, Code, N: Integer;
  Rest: string;
begin
  Result := 0;
  P := 0;
  for i := Length(Loc) downto 1 do
    if Loc[i] = ':' then
    begin
      P := i;
      Break;
    end;
  if P < 2 then
    Exit;
  Rest := Trim(Copy(Loc, P + 1, MaxInt));
  i := 1;
  while (i <= Length(Rest)) and (Rest[i] in ['0'..'9']) do
    Inc(i);
  if i = 1 then
    Exit;
  Val(Copy(Rest, 1, i - 1), N, Code);
  if (Code <> 0) or (N < 1) then
    Exit;
  Result := N;
end;

function ClaimLineInDiffHunks(const LineNo: Integer; const Ranges: THunkRanges): Boolean;
var
  i, EndLine: Integer;
begin
  Result := False;
  if LineNo < 1 then
    Exit;
  for i := 0 to High(Ranges) do
  begin
    if Ranges[i].Count < 1 then
      Continue;
    EndLine := Ranges[i].Start + Ranges[i].Count - 1;
    if (LineNo >= Ranges[i].Start) and (LineNo <= EndLine) then
      Exit(True);
  end;
end;

function ClaimIsInDiff(const Loc: string; const FileDiff: string): Boolean;
var
  LineNo: Integer;
  Ranges: THunkRanges;
begin
  LineNo := ClaimPrimaryLine(Loc);
  if LineNo < 1 then
    Exit(False);
  Ranges := ParseNewSideHunkRanges(FileDiff);
  Result := ClaimLineInDiffHunks(LineNo, Ranges);
end;

function FindDiffByFileName(const Name: string; const Diffs: TFileDiffs): Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to High(Diffs) do
    if Diffs[i].Name = Name then
      Exit(i);
end;

function ClaimIsOutOfDiff(const Loc: string; FileIdx: Integer; const Diffs: TFileDiffs): Boolean;
var
  Cited: string;
  Di: Integer;
begin
  Cited := ClaimFileOf(Loc);
  if Cited = '' then
  begin
    if (FileIdx >= 0) and (FileIdx <= High(Diffs)) then
      Result := not ClaimIsInDiff(Loc, Diffs[FileIdx].Text)
    else
      Result := False;
    Exit;
  end;
  Di := FindDiffByFileName(Cited, Diffs);
  if Di < 0 then
    Exit(True);
  Result := not ClaimIsInDiff(Loc, Diffs[Di].Text);
end;

function ClaimOutOfDiffSuffix(const C: TClaim): string;
begin
  if C.OutOfDiff then
    Result := ' [fora do diff — pré-existente]'
  else
    Result := '';
end;

function EndsWithText(const S, Suffix: string): Boolean;
begin
  Result := (Length(S) >= Length(Suffix)) and
    SameText(Copy(S, Length(S) - Length(Suffix) + 1, Length(Suffix)), Suffix);
end;

function DiffFileSkipReason(const Name, Text: string; MaxBytes: Integer): string;
var
  Code: string;
begin
  Result := DiffFileSkip(Name, Text, MaxBytes, Code);
end;

{ 5.38 (keen-platypus#518): git declares a binary file in the header of its diff, before the
  first hunk: `Binary files X and Y differ` (X or Y may be /dev/null or quoted) or, with --binary,
  `GIT binary patch`. Content never counts: every content line comes after an `@@`, and a lone CR
  in the content (TStringList splits on it) cannot reach the header either. }
function DiffDeclaresBinary(const FileDiff: string): Boolean;
var
  SL: TStringList;
  i: Integer;
  Line: string;
begin
  Result := False;
  SL := TStringList.Create;
  try
    SL.Text := FileDiff;
    for i := 1 to SL.Count - 1 do  { line 0 is `diff --git` }
    begin
      Line := SL[i];
      if Copy(Line, 1, 2) = '@@' then
        Exit;
      if (Line = 'GIT binary patch') or
        ((Copy(Line, 1, 13) = 'Binary files ') and EndsWithText(Line, ' differ')) then
        Exit(True);
    end;
  finally
    SL.Free;
  end;
end;

{ The pt-BR reason of today plus a stable code for the report (keen-platypus#464); '' = reviewable. }
function DiffFileSkip(const Name, Text: string; MaxBytes: Integer; out Code: string): string;
var
  Base: string;
begin
  Result := '';
  Code := '';
  Base := ExtractFileName(StringReplace(Name, '/', DirectorySeparator, [rfReplaceAll]));
  if EndsWithText(Base, '.lock') or SameText(Base, 'package-lock.json') or
    SameText(Base, 'pnpm-lock.yaml') or SameText(Base, 'go.sum') or
    EndsWithText(Base, '.min.js') or EndsWithText(Base, '.min.css') then
  begin
    Code := 'lockfile';
    Exit('lockfile ou artefato gerado');
  end;
  if DiffDeclaresBinary(Text) then
  begin
    Code := 'binary';
    Exit('arquivo binário');
  end;
  if (MaxBytes > 0) and (Length(Text) > MaxBytes) then
  begin
    Code := 'max_file_bytes';
    Exit('diff grande demais (' + IntToStr(Length(Text)) + ' bytes > ' + IntToStr(MaxBytes) + ')');
  end;
end;

{ Which files stage 2 leaves out, in diff order: the skip reasons first, then the files past
  KP_REVIEW_PHASED_MAX_FILES reviewable ones. }
function PlanStage2Files(const Diffs: TFileDiffs; MaxFiles, MaxFileBytes: Integer): TSkippedFiles;
var
  i, k, Taken: Integer;
  Reason, Code: string;
begin
  Result := nil;
  Taken := 0;
  for i := 0 to High(Diffs) do
  begin
    Reason := DiffFileSkip(Diffs[i].Name, Diffs[i].Text, MaxFileBytes, Code);
    if (Reason = '') and (Taken >= MaxFiles) then
    begin
      Reason := 'acima de KP_REVIEW_PHASED_MAX_FILES=' + IntToStr(MaxFiles);
      Code := 'max_files';
    end;
    if Reason = '' then
    begin
      Inc(Taken);
      Continue;
    end;
    k := Length(Result);
    SetLength(Result, k + 1);
    Result[k].Idx := i;
    Result[k].Path := Diffs[i].Name;
    Result[k].Reason := Reason;
    Result[k].Code := Code;
  end;
end;

{ ---- keen-platypus#466: skeletons ---- }

const
  ExcerptMargin = 8;      { lines of context on each side of the claimed range }
  ExcerptMaxLines = 40;
  ExcerptMaxLineBytes = 400;

{ A line cut to MaxBytes without splitting a UTF-8 character: never cut before a continuation byte. }
function CutUtf8Line(const S: string; MaxBytes: Integer): string;
var
  Cut: Integer;
begin
  if Length(S) <= MaxBytes then
    Exit(S);
  Cut := MaxBytes;
  while (Cut > 0) and ((Ord(S[Cut + 1]) and $C0) = $80) do
    Dec(Cut);
  Result := Copy(S, 1, Cut) + ' [...]';
end;

{ keen-platypus#466, contract 1: only the new side of the diff already in memory; no file, no git,
  no path from the model. The format "<n>| <code>" matches EvidenceCodeForLine, which is why the
  excerpt never feeds the deterministic check (contract 4). }
function ClaimCodeExcerpt(const FileDiff: string; FirstLine, LastLine: Integer): string;
var
  Nums: array of Integer;
  Codes: TStrArr;
  P, Q, Cur, Start, Count, Lo, Hi, k, Prev: Integer;
  Line: string;
  InHunk: Boolean;
begin
  Result := '';
  if FirstLine < 1 then
    Exit;
  if LastLine < FirstLine then
    LastLine := FirstLine;
  Nums := nil;
  Codes := nil;
  InHunk := False;
  Cur := 0;
  P := 1;
  while P <= Length(FileDiff) do
  begin
    Q := P;
    while (Q <= Length(FileDiff)) and (FileDiff[Q] <> #10) do
      Inc(Q);
    Line := Copy(FileDiff, P, Q - P);
    P := Q + 1;
    if (Line <> '') and (Line[Length(Line)] = #13) then
      SetLength(Line, Length(Line) - 1);
    if Copy(Line, 1, 2) = '@@' then
    begin
      ParsePlusHunkSide(Line, Start, Count);
      InHunk := Start >= 1;
      Cur := Start;
      Continue;
    end;
    if not InHunk then
      Continue;
    if (Line <> '') and (Line[1] in [' ', '+']) then
    begin
      k := Length(Nums);
      SetLength(Nums, k + 1);
      SetLength(Codes, k + 1);
      Nums[k] := Cur;
      Codes[k] := Copy(Line, 2, MaxInt);
      Inc(Cur);
    end
    else if (Line <> '') and (Line[1] in ['-', '\']) then
      Continue
    else if Line = '' then
    begin
      { an empty context line some tools write without the leading space }
      k := Length(Nums);
      SetLength(Nums, k + 1);
      SetLength(Codes, k + 1);
      Nums[k] := Cur;
      Codes[k] := '';
      Inc(Cur);
    end
    else
      InHunk := False;
  end;
  Lo := FirstLine - ExcerptMargin;
  Hi := LastLine + ExcerptMargin;
  if Hi - Lo + 1 > ExcerptMaxLines then
  begin
    { too wide: 40 lines centred on the first claimed line, held at the start of the file }
    Lo := FirstLine - ExcerptMaxLines div 2;
    if Lo < 1 then
      Lo := 1;
    Hi := Lo + ExcerptMaxLines - 1;
  end;
  Prev := -1;
  for k := 0 to High(Nums) do
  begin
    if (Nums[k] < Lo) or (Nums[k] > Hi) then
      Continue;
    if (Prev >= 0) and (Nums[k] <> Prev + 1) then
      Result := Result + '...' + LineEnding;
    Result := Result + IntToStr(Nums[k]) + '| ' + CutUtf8Line(Codes[k], ExcerptMaxLineBytes) + LineEnding;
    Prev := Nums[k];
  end;
end;

{ "19" or "19-25" after the last ':' of the location (a location without ':' is the line itself);
  0 when there is none. The first line is read by the rule of ClaimPrimaryLine, the leading digits
  (keen-platypus#476): "f.py:19 (x)" and "f.py:19,22" are line 19. }
procedure ClaimLineRange(const Loc: string; out First, Last: Integer);
var
  P, i, j: Integer;
  Rest: string;
begin
  First := 0;
  Last := 0;
  P := Length(Loc);
  while (P > 0) and (Loc[P] <> ':') do
    Dec(P);
  Rest := Trim(Copy(Loc, P + 1, MaxInt));
  i := 1;
  while (i <= Length(Rest)) and (Rest[i] in ['0'..'9']) do
    Inc(i);
  if i = 1 then
    Exit;
  First := StrToIntDef(Copy(Rest, 1, i - 1), 0);
  if First < 1 then
  begin
    First := 0;
    Exit;
  end;
  Last := First;
  { a range only as "N-M", digits right after the hyphen }
  if (i <= Length(Rest)) and (Rest[i] = '-') then
  begin
    j := i + 1;
    while (j <= Length(Rest)) and (Rest[j] in ['0'..'9']) do
      Inc(j);
    if j > i + 1 then
      Last := StrToIntDef(Copy(Rest, i + 1, j - i - 1), First);
  end;
  if Last < First then
    Last := First;
end;

{ contract 2: the cited file when it is in the diffs (excerpt and diff); without a file, the diff
  of the stage that raised the claim (excerpt and diff); a cited file not in the diffs: that diff
  only, no excerpt (code of the wrong file under that number would mislead). }
procedure ChooseClaimDiff(const Claim: TClaim; const Diffs: TFileDiffs; out Idx: Integer;
  out WithExcerpt, CitedElsewhere: Boolean);
var
  F: string;
begin
  F := ClaimFileOf(Claim.Loc);
  CitedElsewhere := False;
  WithExcerpt := True;
  Idx := -1;
  if F <> '' then
    Idx := FindDiffByFileName(F, Diffs);
  if Idx >= 0 then
    Exit;
  if F <> '' then
  begin
    CitedElsewhere := True;
    WithExcerpt := False;
  end;
  if (Claim.FileIdx >= 0) and (Claim.FileIdx <= High(Diffs)) then
    Idx := Claim.FileIdx;
end;

end.
