unit kpreviewtier0;

{$mode objfpc}{$H+}

{ kp-review CLJ tier-0 — external Sage Remora only (#211). Faithful Ferret: KP_FERRET_DIR reserved, no dispatch. }

interface

uses
  Classes, SysUtils, kpremoraclient;

type
  TReviewTier0Input = record
    ScannerText: string;
    PRNumber: string;
    PRRepo: string;
    PRTitle: string;
    TargetPath: string;
    SemgrepJson: string;
    { Envelope from the private JSON pass. Keys ruff, shellcheck, bandit,
      gitleaks. Empty means that pass did not run. }
    ScannerJson: string;
    { Repo root. Finding locations under this directory are stored relative
      to it. Empty leaves the scanner path unchanged. }
    RootDir: string;
    { Unified diff of the change under review. Empty means the diff was not
      examined: BuildReviewManifest omits every surface_* key. A non-empty
      diff emits the five integer counters. Zero means examined and not
      detected, never safe. }
    DiffText: string;
  end;

  TReviewTier0Result = record
    EscalateLLM: Boolean;
    Tier0Source: string;
    Summary: string;
    RawRemoraJSON: string;
    StrictBlocked: Boolean;
    { 5.28, contract 5: why the Remora gave no decision (racNone when it did, or was skipped) }
    Cause: TRemoraUnavailableCause;
    TrustMissing: Boolean;   { the embedded license trust anchor is missing }
    BadResponse: Boolean;    { the Remora answered empty or not JSON }
  end;

function ReviewTier0SkipRequested: Boolean;
function ReviewTier0StrictRequired: Boolean;
function NormalizeRemoraVerdict(const Verdict: string): string;
function VerdictResolvedWithoutLLM(const NormalizedVerdict: string): Boolean;
function ReviewInputFromJson(const Raw: string; out Input: TReviewTier0Input): Boolean;
function BuildReviewManifest(const Input: TReviewTier0Input): string;
function IncompleteCoverageReason(const ManifestJSON: string): string;
function BeginCodeReviewSemgrepJson(out Dir, Err: string): Boolean;
function TakeCodeReviewSemgrepJson(const Dir: string): string;
procedure MergeSemgrepJson(var Acc: string; const Piece: string);
procedure FinishCodeReviewSemgrepJson(const Dir: string);
function BeginCodeReviewScannerJson(out Dir, Err: string): Boolean;
function TakeCodeReviewScannerJson(const Dir: string): string;
procedure MergeScannerJson(var Acc: string; const Piece: string);
procedure FinishCodeReviewScannerJson(const Dir: string);
function RunReviewCljTier0(const BinPath: string; const Input: TReviewTier0Input;
  out ResultRec: TReviewTier0Result): Boolean;
function RemoraNonMonitorReason(const RawJSON: string): string;
function FormatReviewTier0Report(const ResultRec: TReviewTier0Result): string;
{ Empty ExistingDiff synthesizes an added-file diff of Targets. A non-empty
  ExistingDiff is the pull-request diff and is returned unchanged. }
function ReviewSurfaceDiff(const ExistingDiff, Root: string;
  const Targets: array of string): string;

implementation

uses
  fpjson, jsonparser, RegExpr, kpcommon, kpcodereview, kpsecuretemp, kplicensetrust
  {$IFDEF UNIX}, BaseUnix{$ENDIF};

const
  SurfaceFileByteCap = 1024 * 1024;
  SurfaceTotalByteCap = 8 * 1024 * 1024;

var
  InertMedia, CodeBearing: TStringList;
  FileClassesLoaded: Boolean;

function LoadFileClasses: Boolean;
var
  Root, Path: string;
  SL: TStringList;
  Data: TJSONData;
  Arr: TJSONArray;

  procedure Take(const Key: string; Dest: TStringList);
  var
    n: Integer;
  begin
    if not (TJSONObject(Data).Find(Key) is TJSONArray) then
      Exit;
    Arr := TJSONArray(TJSONObject(Data).Find(Key));
    for n := 0 to Arr.Count - 1 do
      Dest.Add(LowerCase(Arr.Items[n].AsString));
  end;

begin
  if FileClassesLoaded then
    Exit((InertMedia <> nil) and (CodeBearing <> nil) and
      (InertMedia.Count > 0) and (CodeBearing.Count > 0));
  FileClassesLoaded := True;
  InertMedia := TStringList.Create;
  CodeBearing := TStringList.Create;
  InertMedia.Sorted := True;
  CodeBearing.Sorted := True;
  InertMedia.Duplicates := dupIgnore;
  CodeBearing.Duplicates := dupIgnore;
  Root := ResolveRepoRoot(ParamStr(0));
  Path := IncludeTrailingPathDelimiter(Root) + 'templates' + DirectorySeparator +
    'kp-review-tier0' + DirectorySeparator + 'surface-file-classes.json';
  if not FileExists(Path) then
    Exit;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    try
      Data := GetJSON(SL.Text);
    except
      Data := nil;
    end;
  finally
    SL.Free;
  end;
  if not (Data is TJSONObject) then
  begin
    Data.Free;
    Exit;
  end;
  try
    Take('inert_media', InertMedia);
    Take('code_bearing_binary', CodeBearing);
  finally
    Data.Free;
  end;
  Result := (InertMedia.Count > 0) and (CodeBearing.Count > 0);
end;

function ExtensionOf(const Path: string): string;
begin
  Result := LowerCase(ExtractFileExt(Path));
  if (Result <> '') and (Result[1] = '.') then
    Delete(Result, 1, 1);
end;

function PathOnRoot(const Root, Target: string): string;
var
  Full, RootExp: string;
begin
  Result := '';
  if (Root = '') or (Target = '') then
    Exit;
  RootExp := IncludeTrailingPathDelimiter(ExpandFileName(Root));
  if (Target <> '') and (Target[1] = DirectorySeparator) then
    Full := ExpandFileName(Target)
  else
    Full := ExpandFileName(RootExp + Target);
  if (Full <> ExcludeTrailingPathDelimiter(RootExp)) and (Copy(Full, 1, Length(RootExp)) <> RootExp) then
    Exit;
  Result := Full;
end;

function RelUnderRoot(const Root, Full: string): string;
var
  RootExp: string;
begin
  RootExp := IncludeTrailingPathDelimiter(ExpandFileName(Root));
  if Copy(Full, 1, Length(RootExp)) <> RootExp then
    Exit('');
  Result := StringReplace(Copy(Full, Length(RootExp) + 1, MaxInt), '\', '/', [rfReplaceAll]);
end;

function FileBytes(const Path: string; out Bytes: Int64): Boolean;
{$IFDEF UNIX}
var
  Info: Stat;
{$ENDIF}
begin
  Bytes := 0;
  Result := False;
  {$IFDEF UNIX}
  if fpLstat(PChar(Path), Info) <> 0 then
    Exit;
  if fpS_ISLNK(Info.st_mode) or not fpS_ISREG(Info.st_mode) then
    Exit;
  Bytes := Info.st_size;
  Result := True;
  {$ENDIF}
end;

function ReadExaminedLines(const Path: string; Lines: TStringList): Boolean;
var
  FS: TFileStream;
  Body: RawByteString;
  i: Integer;
begin
  Result := False;
  FS := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    if FS.Size > SurfaceFileByteCap then
      Exit;
    SetLength(Body, FS.Size);
    if FS.Size > 0 then
      FS.ReadBuffer(Body[1], FS.Size);
  finally
    FS.Free;
  end;
  for i := 1 to Length(Body) do
    if Body[i] = #0 then
      Exit;
  Lines.Text := string(Body);
  Result := True;
end;

function AddedHeader(const Rel: string): string;
begin
  Result := 'diff --git a/' + Rel + ' b/' + Rel + LineEnding +
    '--- /dev/null' + LineEnding +
    '+++ b/' + Rel + LineEnding;
end;

function SyntheticAddedDiff(const Root: string; const Targets: array of string): string;
var
  Files, Seen, Lines: TStringList;
  i, n: Integer;
  Full, Rel, Ext, Buf: string;
  Used: Integer;
  Total, Bytes: Int64;
  Partial: Boolean;

  procedure AddPiece(const Piece: string);
  var
    Need: Integer;
  begin
    if Piece = '' then
      Exit;
    Need := Used + Length(Piece);
    if Need > Length(Buf) then
    begin
      if Length(Buf) = 0 then
        SetLength(Buf, 4096)
      else if Length(Buf) > MaxInt div 2 then
        SetLength(Buf, Need)
      else if Need > Length(Buf) * 2 then
        SetLength(Buf, Need)
      else
        SetLength(Buf, Length(Buf) * 2);
    end;
    Move(Piece[1], Buf[Used + 1], Length(Piece));
    Used := Need;
  end;

begin
  Result := '';
  if (Root = '') or (Length(Targets) = 0) or not LoadFileClasses then
    Exit;
  Partial := False;
  Total := 0;
  Used := 0;
  Files := TStringList.Create;
  Seen := TStringList.Create;
  Seen.Sorted := True;
  Seen.Duplicates := dupIgnore;
  Lines := TStringList.Create;
  try
    for i := 0 to High(Targets) do
    begin
      Full := PathOnRoot(Root, Targets[i]);
      if Full = '' then
      begin
        Partial := True;
        Break;
      end;
      CollectReviewTargetFiles(Full, Files);
    end;
    if not Partial then
      for i := 0 to Files.Count - 1 do
      begin
        Full := Files[i];
        Rel := RelUnderRoot(Root, Full);
        if Rel = '' then
        begin
          Partial := True;
          Break;
        end;
        if Seen.IndexOf(Rel) >= 0 then
          Continue;
        Seen.Add(Rel);
        Ext := ExtensionOf(Full);
        if InertMedia.IndexOf(Ext) >= 0 then
          Continue;
        if CodeBearing.IndexOf(Ext) >= 0 then
        begin
          AddPiece(AddedHeader(Rel));
          Continue;
        end;
        if not FileBytes(Full, Bytes) or (Bytes > SurfaceFileByteCap) or
          (Total > SurfaceTotalByteCap - Bytes) then
        begin
          Partial := True;
          Break;
        end;
        Lines.Clear;
        if not ReadExaminedLines(Full, Lines) then
        begin
          Partial := True;
          Break;
        end;
        Total := Total + Bytes;
        AddPiece(AddedHeader(Rel) +
          '@@ -0,0 +1,' + IntToStr(Lines.Count) + ' @@' + LineEnding);
        for n := 0 to Lines.Count - 1 do
          AddPiece('+' + Lines[n] + LineEnding);
      end;
    if Partial then
      Result := ''
    else
    begin
      SetLength(Buf, Used);
      Result := Buf;
    end;
  finally
    Lines.Free;
    Seen.Free;
    Files.Free;
  end;
end;

function ReviewSurfaceDiff(const ExistingDiff, Root: string;
  const Targets: array of string): string;
begin
  if Trim(ExistingDiff) <> '' then
    Exit(ExistingDiff);
  Result := SyntheticAddedDiff(Root, Targets);
end;

function ReviewTier0SkipRequested: Boolean;
begin
  Result := Trim(KpGetenv('KP_REVIEW_SKIP_CLJ')) = '1';
end;

function ReviewTier0StrictRequired: Boolean;
begin
  Result := Trim(KpGetenv('KP_REVIEW_CLJ_REQUIRED')) = '1';
end;

function NormalizeRemoraVerdict(const Verdict: string): string;
begin
  Result := LowerCase(Trim(Verdict));
  if (Length(Result) > 0) and (Result[1] = ':') then
    Delete(Result, 1, 1);
end;

{ Only explicit sage-remora verdicts documented as "resolved" close without LLM.
  :escalate, unknown patterns, missing fields, and engine default → escalate LLM (8.2). }
function VerdictResolvedWithoutLLM(const NormalizedVerdict: string): Boolean;
begin
  Result := NormalizedVerdict = 'monitor';
end;

function ListHasTool(const List, Tool: string): Boolean;
begin
  Result := Pos(',' + Tool + ',', ',' + List + ',') > 0;
end;

function MergeToolLists(const A, B: string): string;
var
  Rest, Piece: string;
  P: Integer;
begin
  Result := A;
  Rest := B;
  while Rest <> '' do
  begin
    P := Pos(',', Rest);
    if P = 0 then
    begin
      Piece := Trim(Rest);
      Rest := '';
    end
    else
    begin
      Piece := Trim(Copy(Rest, 1, P - 1));
      Rest := Copy(Rest, P + 1, MaxInt);
    end;
    if (Piece <> '') and not ListHasTool(Result, Piece) then
    begin
      if Result <> '' then
        Result := Result + ',';
      Result := Result + Piece;
    end;
  end;
end;

{ A typed finding is not coverage. tools_unparsed or tools_skipped means the
  scanner spoke and the manifest could not read it, so tier-0 must not close. }
function IncompleteCoverageReason(const ManifestJSON: string): string;
var
  Data: TJSONData;
  Root, Summary: TJSONObject;
  Tools: string;
begin
  Result := '';
  if Trim(ManifestJSON) = '' then
    Exit;
  Data := nil;
  try
    Data := GetJSON(ManifestJSON);
  except
    Exit;
  end;
  try
    if not (Data is TJSONObject) then
      Exit;
    Root := TJSONObject(Data);
    if not (Root.Find('summary') is TJSONObject) then
      Exit;
    Summary := TJSONObject(Root.Find('summary'));
    Tools := '';
    if Summary.Find('tools_unparsed') <> nil then
      Tools := Summary.Get('tools_unparsed', '');
    if Summary.Find('tools_skipped') <> nil then
      Tools := MergeToolLists(Tools, Summary.Get('tools_skipped', ''));
    if Tools <> '' then
      Result := 'cobertura incompleta: ' + Tools;
  finally
    Data.Free;
  end;
end;

function LastDotSegment(const S: string): string;
var
  i: Integer;
begin
  Result := S;
  for i := Length(S) downto 1 do
    if S[i] = '.' then
      Exit(Copy(S, i + 1, MaxInt));
end;

function MatchesExpr(const Expr, S: string): Boolean;
var
  Re: TRegExpr;
begin
  Re := TRegExpr.Create;
  try
    Re.Expression := Expr;
    Result := Re.Exec(S);
  finally
    Re.Free;
  end;
end;

function ClassifierOf(const Rule: string): string;
var
  i: Integer;
  C: Char;
  Raw: string;
begin
  Raw := Rule;
  if Pos('.', Raw) > 0 then
    Raw := LastDotSegment(Raw);
  Result := '';
  for i := 1 to Length(Raw) do
  begin
    C := Raw[i];
    if C in ['A'..'Z', 'a'..'z', '0'..'9', '_', '-'] then
      Result := Result + C;
    if Length(Result) >= 64 then
      Break;
  end;
  if (Result = '') or not (Result[1] in ['A'..'Z', 'a'..'z']) then
    Result := '';
end;

function NormTagOf(const Rule: string): string;
var
  i: Integer;
  C: Char;
  Raw: string;
begin
  Raw := Rule;
  if Pos('.', Raw) > 0 then
    Raw := LastDotSegment(Raw);
  Result := '';
  for i := 1 to Length(Raw) do
  begin
    C := Raw[i];
    if C in ['A'..'Z'] then
      C := Chr(Ord(C) + 32);
    if C = '-' then
      C := '_';
    if C in ['a'..'z', '0'..'9', '_'] then
      Result := Result + C;
    if Length(Result) >= 32 then
      Break;
  end;
  if (Result = '') or not (Result[1] in ['a'..'z']) then
    Result := '';
end;

var
  ActiveReviewRoot: string;

function SplitLocationSuffix(const Location: string; out PathPart, Suffix: string): Boolean;
var
  Rest, Piece: string;
  Colon, i, Cuts: Integer;
  Digits: Boolean;
begin
  Result := True;
  Rest := Location;
  Suffix := '';
  for Cuts := 1 to 2 do
  begin
    Colon := 0;
    for i := Length(Rest) downto 1 do
      if Rest[i] = ':' then
      begin
        Colon := i;
        Break;
      end;
    if (Colon <= 1) or (Colon = Length(Rest)) then
      Break;
    Digits := True;
    for i := Colon + 1 to Length(Rest) do
      if not (Rest[i] in ['0'..'9']) then
        Digits := False;
    if not Digits then
      Break;
    Piece := Copy(Rest, Colon, MaxInt);
    Rest := Copy(Rest, 1, Colon - 1);
    Suffix := Piece + Suffix;
  end;
  PathPart := Rest;
end;

function LocationUnderRoot(const Root, Full: string): Boolean;
begin
  Result := (Root <> '') and ((Full = Root) or
    ((Length(Full) > Length(Root)) and (Copy(Full, 1, Length(Root)) = Root) and
     (Full[Length(Root) + 1] = DirectorySeparator)));
end;

function HasDotDotComponent(const Rel: string): Boolean;
var
  i, StartAt: Integer;
  Part: string;
begin
  Result := False;
  StartAt := 1;
  for i := 1 to Length(Rel) + 1 do
    if (i > Length(Rel)) or (Rel[i] = DirectorySeparator) then
    begin
      Part := Copy(Rel, StartAt, i - StartAt);
      if Part = '..' then
        Exit(True);
      StartAt := i + 1;
    end;
end;

function BareLocation(const Full, Suffix: string): string;
begin
  Result := ExtractFileName(Full);
  if (Result = '') or (Result = '.') or (Result = '..') then
    Result := 'file';
  Result := Result + Suffix;
end;

function RelativizeLocation(const Root, Location: string): string;
var
  PathPart, Suffix, Full, Home, Rel, RootAbs: string;
begin
  Result := Location;
  if (Trim(Root) = '') or (Trim(Location) = '') then
    Exit;
  SplitLocationSuffix(Location, PathPart, Suffix);
  if PathPart = '' then
    Exit;
  RootAbs := ExcludeTrailingPathDelimiter(ExpandFileName(Root));
  if (Length(PathPart) > 0) and (PathPart[1] = DirectorySeparator) then
    Full := ExpandFileName(PathPart)
  else
    Full := ExpandFileName(IncludeTrailingPathDelimiter(RootAbs) + PathPart);
  { A sibling such as /tmp/kp-loc-rootx is outside /tmp/kp-loc-root. Keep it. }
  if not LocationUnderRoot(RootAbs, Full) then
    Exit;
  if Full = RootAbs then
    Rel := ''
  else
    Rel := Copy(Full, Length(RootAbs) + 2, MaxInt);
  Home := ExcludeTrailingPathDelimiter(GetEnvironmentVariable('HOME'));
  { ExpandFileName already collapsed directory '..'. A name like a..b.py is
    not that component. A refusal must not put the absolute checkout path back. }
  if HasDotDotComponent(Rel) or ((Home <> '') and (Pos(Home, Rel) > 0)) then
  begin
    Result := BareLocation(Full, Suffix);
    Exit;
  end;
  if Rel = '' then
    Result := Suffix
  else
    Result := Rel + Suffix;
  if (Length(Result) > 0) and ((Result[1] = DirectorySeparator) or (Result[1] = ':')) then
    Result := BareLocation(Full, Suffix);
end;

function BoundLocation(const S: string): string;
begin
  Result := RelativizeLocation(ActiveReviewRoot, S);
  if Length(Result) > 512 then
    SetLength(Result, 512);
end;

function SectionTool(const Line: string): string;
var
  Name: string;
begin
  Result := '';
  if (Length(Line) < 7) or (Copy(Line, 1, 4) <> '--- ') then
    Exit;
  if Copy(Line, Length(Line) - 3, 4) <> ' ---' then
    Exit;
  Name := LowerCase(Copy(Line, 5, Length(Line) - 8));
  if Pos('shellcheck', Name) > 0 then
    Exit('shellcheck');
  if Pos('ruff', Name) > 0 then
    Exit('ruff');
  if Pos('bandit', Name) > 0 then
    Exit('bandit');
  if Pos('gitleaks', Name) > 0 then
    Exit('gitleaks');
  if Pos('semgrep', Name) > 0 then
    Exit('semgrep');
end;

function StatusLine(const Line: string): Boolean;
begin
  Result := (Copy(Line, 1, 3) = '[!]') or (Copy(Line, 1, 3) = '[i]') or
    (Copy(Line, 1, 3) = '===');
end;

{ The end banner closes the scanner section. A later kp-otel export line is
  telemetry on the merged stderr, not a semgrep body and not scanner noise. }
function CodeReviewEndLine(const Line: string): Boolean;
begin
  Result := Copy(Line, 1, 23) = '=== kp-code-review: fim';
end;

function KpTelemetryLine(const Line: string): Boolean;
begin
  Result := (Copy(Line, 1, 8) = 'kp-otel:') or (Copy(Line, 1, 10) = '# kp-otel:');
end;

function Capture(const Expr, Line: string; Group: Integer): string;
var
  Re: TRegExpr;
begin
  Result := '';
  Re := TRegExpr.Create;
  try
    Re.Expression := Expr;
    if Re.Exec(Line) then
      Result := Re.Match[Group];
  finally
    Re.Free;
  end;
end;

function ShellSensitivity(const Word: string): string;
begin
  if Word = 'error' then
    Exit('high');
  if Word = 'warning' then
    Exit('medium');
  Result := 'low';
end;

function BanditSensitivity(const Word: string): string;
var
  Norm: string;
begin
  Norm := LowerCase(Trim(Word));
  if (Norm = 'high') or (Norm = 'medium') or (Norm = 'low') then
    Exit(Norm);
  Result := '';
end;

function BanditStructuredLine(const Line: string): Boolean;
begin
  { These lines are real Bandit text. The issue line stores the rule and does
    not emit yet; CWE, More Info, Severity, and Location are the rest of the
    record; a leading number plus whitespace is the code context. }
  Result := (Copy(Line, 1, 9) = '>> Issue:') or (Copy(Line, 1, 9) = 'Severity:') or
    (Copy(Line, 1, 4) = 'CWE:') or (Copy(Line, 1, 10) = 'More Info:') or
    (Copy(Line, 1, 9) = 'Location:') or MatchesExpr('^[0-9]+[ \t]', Line);
end;

function SemgrepSensitivity(const Word: string): string;
begin
  if Word = 'ERROR' then
    Exit('high');
  if Word = 'WARNING' then
    Exit('medium');
  if Word = 'INFO' then
    Exit('low');
  Result := '';
end;

procedure AddTyped(Arr: TJSONArray; const Tool, Rule, Sensitivity, Location: string;
  var Index: Integer);
var
  Finding: TJSONObject;
  Pattern, Tag, Loc: string;
begin
  Pattern := ClassifierOf(Rule);
  Tag := NormTagOf(Rule);
  if (Pattern = '') or (Tag = '') then
    Exit;
  Inc(Index);
  Loc := BoundLocation(Location);
  Finding := TJSONObject.Create;
  Arr.Add(Finding);
  Finding.Add('finding_id', Tool + ':' + Pattern + ':' + IntToStr(Index));
  Finding.Add('source_type', Tool);
  Finding.Add('pattern', Pattern);
  if Sensitivity <> '' then
    Finding.Add('sensitivity', Sensitivity);
  Finding.Add('norm_tag', Tag);
  if Loc <> '' then
    Finding.Add('location', Loc);
end;

function JsonRequestField(Obj: TJSONObject; const Name: string): string;
var
  D: TJSONData;
begin
  Result := '';
  if Obj = nil then
    Exit;
  D := Obj.Find(Name);
  if not Assigned(D) or (D is TJSONNull) then
    Exit;
  if (D is TJSONObject) or (D is TJSONArray) then
    Result := D.AsJSON
  else
    Result := D.AsString;
end;

function ReviewInputFromJson(const Raw: string; out Input: TReviewTier0Input): Boolean;
var
  Data: TJSONData;
  Root: TJSONObject;
begin
  Result := False;
  Input.ScannerText := '';
  Input.PRNumber := '';
  Input.PRRepo := '';
  Input.PRTitle := '';
  Input.TargetPath := '';
  Input.SemgrepJson := '';
  Input.ScannerJson := '';
  Input.RootDir := '';
  Input.DiffText := '';
  if Trim(Raw) = '' then
    Exit;
  Data := nil;
  try
    try
      Data := GetJSON(Raw);
    except
      Exit;
    end;
    if not (Data is TJSONObject) then
      Exit;
    Root := TJSONObject(Data);
    Input.ScannerText := JsonRequestField(Root, 'scanner_text');
    Input.SemgrepJson := JsonRequestField(Root, 'semgrep_json');
    Input.ScannerJson := JsonRequestField(Root, 'scanner_json');
    Input.PRNumber := JsonRequestField(Root, 'pr_number');
    Input.PRRepo := JsonRequestField(Root, 'pr_repo');
    Input.PRTitle := JsonRequestField(Root, 'pr_title');
    Input.TargetPath := JsonRequestField(Root, 'target_path');
    Input.RootDir := JsonRequestField(Root, 'root_dir');
    Input.DiffText := JsonRequestField(Root, 'diff');
    Result := True;
  finally
    Data.Free;
  end;
end;

function CompileSurfaceRe(const Expr: string; CaseInsensitive: Boolean; out Re: TRegExpr;
  out Err: string): Boolean;
begin
  Result := False;
  Re := nil;
  Err := '';
  if Expr = '' then
  begin
    Err := 'expressao vazia';
    Exit;
  end;
  Re := TRegExpr.Create;
  try
    Re.ModifierI := CaseInsensitive;
    Re.Expression := Expr;
    Re.Compile;
    Result := True;
  except
    on E: Exception do
    begin
      Err := E.Message;
      FreeAndNil(Re);
    end;
  end;
end;

function LoadSurfaceTable(out Reason: string): TJSONData;
var
  Root, Path: string;
  SL: TStringList;
begin
  Result := nil;
  Reason := '';
  Root := ResolveRepoRoot(ParamStr(0));
  if Root = '' then
  begin
    Reason := 'raiz do repositorio ausente';
    Exit;
  end;
  Path := IncludeTrailingPathDelimiter(Root) + 'templates' + DirectorySeparator +
    'kp-review-tier0' + DirectorySeparator + 'pr-surfaces.json';
  if not FileExists(Path) then
  begin
    Reason := 'arquivo ausente';
    Exit;
  end;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    try
      Result := GetJSON(SL.Text);
    except
      Reason := 'json';
      Result := nil;
    end;
  finally
    SL.Free;
  end;
  if (Result <> nil) and not (Result is TJSONObject) then
  begin
    Reason := 'json';
    FreeAndNil(Result);
  end;
end;

function JsonField(Obj: TJSONObject; const Name: string): string;
var
  D: TJSONData;
begin
  Result := '';
  if Obj = nil then
    Exit;
  D := Obj.Find(Name);
  if (D = nil) or (D is TJSONNull) then
    Exit;
  Result := D.AsString;
end;

function JsonFlag(Obj: TJSONObject; const Name: string): Boolean;
var
  D: TJSONData;
begin
  Result := False;
  if Obj = nil then
    Exit;
  D := Obj.Find(Name);
  Result := (D <> nil) and (D.JSONType = jtBoolean) and D.AsBoolean;
end;

function DiffPathAfterMarker(const Line, Marker: string): string;
var
  P: Integer;
begin
  Result := '';
  P := Pos(Marker, Line);
  if P = 0 then
    Exit;
  Result := Copy(Line, P + Length(Marker), MaxInt);
  P := Pos(#9, Result);
  if P > 0 then
    Result := Copy(Result, 1, P - 1);
end;

type
  TSurfaceRow = class
    Surface: string;
    Language: string;
    IsPath: Boolean;
    Expr: TRegExpr;
  end;

{ Counts come from templates/kp-review-tier0/pr-surfaces.json. Each row is one
  surface plus a line or path expression. One hit counts the file once.
  The loop does not name a surface. An invalid table emits no surface_* key. }
procedure AddSurfaceCounts(Summary: TJSONObject; const Diff: string);
var
  TableData: TJSONData;
  Table, Row: TJSONObject;
  Surfaces, Languages, Signals: TJSONArray;
  Files, Added, Current, LangIds, Touched: TStringList;
  Rows: TList;
  DiffLines: TStringList;
  i, j, k: Integer;
  Line, Path, CurrentPath, Lang, Expr, Reason, Err: string;
  Item: TJSONData;
  Compiled: TRegExpr;
  SignalRow: TSurfaceRow;
  Known: Boolean;

  procedure Reject(const Why: string);
  begin
    Reason := Why;
  end;

  procedure FlushFile;
  begin
    if Current = nil then
      Exit;
    if CurrentPath <> '' then
      Files.AddObject(CurrentPath, Current)
    else
      Current.Free;
    Current := nil;
    CurrentPath := '';
  end;

  function KnownSurface(const Name: string): Boolean;
  var
    n: Integer;
  begin
    Result := False;
    for n := 0 to Surfaces.Count - 1 do
      if Surfaces.Items[n].AsString = Name then
        Exit(True);
  end;

  procedure Bump(const SurfaceName: string);
  var
    Key: string;
  begin
    Key := 'surface_' + SurfaceName;
    Summary.Integers[Key] := Summary.Integers[Key] + 1;
  end;

begin
  if Trim(Diff) = '' then
    Exit;
  Reason := '';
  TableData := LoadSurfaceTable(Reason);
  if TableData = nil then
  begin
    if Reason = '' then
      Reason := 'json';
    WriteLn(StdErr, 'pr-surfaces: tabela invalida: ' + Reason);
    Exit;
  end;
  Table := TJSONObject(TableData);
  Files := TStringList.Create;
  DiffLines := TStringList.Create;
  LangIds := TStringList.Create;
  Rows := TList.Create;
  Current := nil;
  CurrentPath := '';
  try
    if not (Table.Find('surfaces') is TJSONArray) then
      Reject('surfaces');
    if not (Table.Find('signals') is TJSONArray) then
      Reject('signals');
    if not (Table.Find('languages') is TJSONArray) then
      Reject('languages');
    if Reason <> '' then
    begin
      WriteLn(StdErr, 'pr-surfaces: tabela invalida: ' + Reason);
      Exit;
    end;
    Surfaces := TJSONArray(Table.Find('surfaces'));
    Signals := TJSONArray(Table.Find('signals'));
    Languages := TJSONArray(Table.Find('languages'));
    if (Surfaces.Count = 0) or (Signals.Count = 0) or (Languages.Count = 0) then
    begin
      WriteLn(StdErr, 'pr-surfaces: tabela invalida: vazia');
      Exit;
    end;
    for i := 0 to Languages.Count - 1 do
    begin
      if not (Languages.Items[i] is TJSONObject) then
      begin
        Reject('languages');
        Break;
      end;
      Row := TJSONObject(Languages.Items[i]);
      Lang := JsonField(Row, 'id');
      if Lang = '' then
      begin
        Reject('languages');
        Break;
      end;
      LangIds.Add(Lang);
      if JsonField(Row, 'path') <> '' then
        Expr := JsonField(Row, 'path')
      else
        Expr := JsonField(Row, 'shebang');
      if not CompileSurfaceRe(Expr, False, Compiled, Err) then
      begin
        Reject('regex ' + Err);
        Break;
      end;
      SignalRow := TSurfaceRow.Create;
      SignalRow.Surface := '';
      SignalRow.Language := Lang;
      SignalRow.IsPath := JsonField(Row, 'path') <> '';
      SignalRow.Expr := Compiled;
      Rows.Add(SignalRow);
    end;
    if Reason <> '' then
    begin
      WriteLn(StdErr, 'pr-surfaces: tabela invalida: ' + Reason);
      Exit;
    end;
    for i := 0 to Signals.Count - 1 do
    begin
      Item := Signals.Items[i];
      if not (Item is TJSONObject) then
      begin
        Reject('signals');
        Break;
      end;
      Row := TJSONObject(Item);
      Lang := JsonField(Row, 'surface');
      if not KnownSurface(Lang) then
      begin
        Reject('superficie ' + Lang);
        Break;
      end;
      Expr := JsonField(Row, 'line');
      Path := JsonField(Row, 'path');
      if (Expr = '') and (Path = '') then
      begin
        Reject('sinal sem expressao');
        Break;
      end;
      if Expr <> '' then
      begin
        if (JsonField(Row, 'language') = '') or (LangIds.IndexOf(JsonField(Row, 'language')) < 0) then
        begin
          Reject('language ' + JsonField(Row, 'language'));
          Break;
        end;
        if not CompileSurfaceRe(Expr, JsonFlag(Row, 'ci'), Compiled, Err) then
        begin
          Reject('regex ' + Err);
          Break;
        end;
        SignalRow := TSurfaceRow.Create;
        SignalRow.Surface := Lang;
        SignalRow.Language := JsonField(Row, 'language');
        SignalRow.IsPath := False;
        SignalRow.Expr := Compiled;
        Rows.Add(SignalRow);
      end;
      if Path <> '' then
      begin
        if not CompileSurfaceRe(Path, JsonFlag(Row, 'ci'), Compiled, Err) then
        begin
          Reject('regex ' + Err);
          Break;
        end;
        SignalRow := TSurfaceRow.Create;
        SignalRow.Surface := Lang;
        SignalRow.Language := '';
        SignalRow.IsPath := True;
        SignalRow.Expr := Compiled;
        Rows.Add(SignalRow);
      end;
    end;
    if Reason <> '' then
    begin
      WriteLn(StdErr, 'pr-surfaces: tabela invalida: ' + Reason);
      Exit;
    end;
    DiffLines.Text := Diff;
    for i := 0 to DiffLines.Count - 1 do
    begin
      Line := DiffLines[i];
      if Copy(Line, 1, 11) = 'diff --git ' then
      begin
        FlushFile;
        CurrentPath := DiffPathAfterMarker(Line, ' b/');
        Current := TStringList.Create;
      end
      else if Copy(Line, 1, 4) = '+++ ' then
      begin
        Path := DiffPathAfterMarker(Line, '+++ ');
        if Copy(Path, 1, 2) = 'b/' then
          Delete(Path, 1, 2);
        if Path = '/dev/null' then
          Path := '';
        CurrentPath := Path;
        if Current = nil then
          Current := TStringList.Create;
      end
      else if (Length(Line) > 0) and (Line[1] = '+') and (Copy(Line, 1, 3) <> '+++') then
      begin
        if Current = nil then
          Current := TStringList.Create;
        Current.Add(Copy(Line, 2, MaxInt));
      end;
    end;
    FlushFile;
    for i := 0 to Surfaces.Count - 1 do
      Summary.Add('surface_' + Surfaces.Items[i].AsString, 0);
    Summary.Add('surface_unexamined_files', 0);
    for i := 0 to Files.Count - 1 do
    begin
      Path := Files[i];
      Added := TStringList(Files.Objects[i]);
      Lang := '';
      for j := 0 to Rows.Count - 1 do
      begin
        SignalRow := TSurfaceRow(Rows[j]);
        if SignalRow.Surface <> '' then
          Continue;
        if not SignalRow.IsPath then
          Continue;
        if SignalRow.Expr.Exec(Path) then
        begin
          Lang := SignalRow.Language;
          Break;
        end;
      end;
      if Lang = '' then
        for j := 0 to Rows.Count - 1 do
        begin
          SignalRow := TSurfaceRow(Rows[j]);
          if (SignalRow.Surface <> '') or SignalRow.IsPath then
            Continue;
          for k := 0 to Added.Count - 1 do
            if SignalRow.Expr.Exec(Added[k]) then
            begin
              Lang := SignalRow.Language;
              Break;
            end;
          if Lang <> '' then
            Break;
        end;
      if Lang = '' then
        Bump('unexamined_files');
      Touched := TStringList.Create;
      try
        Touched.Sorted := True;
        Touched.Duplicates := dupIgnore;
        for j := 0 to Rows.Count - 1 do
        begin
          SignalRow := TSurfaceRow(Rows[j]);
          if SignalRow.Surface = '' then
            Continue;
          Known := False;
          if SignalRow.IsPath then
            Known := SignalRow.Expr.Exec(Path)
          else if SignalRow.Language = Lang then
            for k := 0 to Added.Count - 1 do
              if SignalRow.Expr.Exec(Added[k]) then
              begin
                Known := True;
                Break;
              end;
          if Known then
            Touched.Add(SignalRow.Surface);
        end;
        for j := 0 to Touched.Count - 1 do
          Bump(Touched[j]);
      finally
        Touched.Free;
      end;
    end;
  finally
    for i := 0 to Files.Count - 1 do
      Files.Objects[i].Free;
    Files.Free;
    DiffLines.Free;
    LangIds.Free;
    Current.Free;
    for i := 0 to Rows.Count - 1 do
    begin
      SignalRow := TSurfaceRow(Rows[i]);
      SignalRow.Expr.Free;
      SignalRow.Free;
    end;
    Rows.Free;
    TableData.Free;
  end;
end;

function BuildReviewManifest(const Input: TReviewTier0Input): string;
var
  Manifest, Application, Summary: TJSONObject;
  Findings: TJSONArray;
  Lines: TStringList;
  i, Index, Before, N: Integer;
  Line, Tool, Rule, Sens, Loc, Conf, PendingRule, PendingSens, FileHint, Unparsed, Skipped: string;
  Noise, SawSemgrepBody, RuffOwned, ShellOwned, BanditOwned, LeakOwned: Boolean;
  ConfHigh, ConfMed, ConfLow: Integer;
  SemConfHigh, SemConfMed, SemConfLow: Integer;
  SemLikeHigh, SemLikeMed, SemLikeLow: Integer;
  SemImpHigh, SemImpMed, SemImpLow: Integer;
  Counts: array[0..4] of Integer;
  Names: array[0..4] of string;

  procedure BumpTriple(const Word: string; var Hi, Med, Lo: Integer);
  var
    Norm: string;
  begin
    Norm := UpperCase(Trim(Word));
    if Norm = 'HIGH' then
      Inc(Hi)
    else if Norm = 'MEDIUM' then
      Inc(Med)
    else if Norm = 'LOW' then
      Inc(Lo);
  end;

  function ApplySemgrepJson(const Body: string): Boolean;
  var
    Data: TJSONData;
    Root, Item, Extra, Meta: TJSONObject;
    Arr: TJSONArray;
    n, LineNo, Added: Integer;
    CheckId, PathName, SensWord: string;
  begin
    Result := False;
    if Trim(Body) = '' then
      Exit;
    Data := nil;
    try
      Data := GetJSON(Body);
    except
      Exit;
    end;
    try
      if not (Data is TJSONObject) then
        Exit;
      Root := TJSONObject(Data);
      if not (Root.Find('results') is TJSONArray) then
        Exit;
      Arr := TJSONArray(Root.Find('results'));
      Added := Index;
      for n := 0 to Arr.Count - 1 do
      begin
        if not (Arr.Items[n] is TJSONObject) then
          Continue;
        Item := TJSONObject(Arr.Items[n]);
        CheckId := Item.Get('check_id', '');
        PathName := Item.Get('path', '');
        LineNo := 0;
        SensWord := '';
        if Item.Find('start') is TJSONObject then
          LineNo := TJSONObject(Item.Find('start')).Get('line', 0);
        if Item.Find('extra') is TJSONObject then
        begin
          Extra := TJSONObject(Item.Find('extra'));
          SensWord := SemgrepSensitivity(Extra.Get('severity', ''));
          if Extra.Find('metadata') is TJSONObject then
          begin
            Meta := TJSONObject(Extra.Find('metadata'));
            BumpTriple(Meta.Get('confidence', ''), SemConfHigh, SemConfMed, SemConfLow);
            BumpTriple(Meta.Get('likelihood', ''), SemLikeHigh, SemLikeMed, SemLikeLow);
            BumpTriple(Meta.Get('impact', ''), SemImpHigh, SemImpMed, SemImpLow);
          end;
        end;
        if LineNo > 0 then
          AddTyped(Findings, 'semgrep', CheckId, SensWord,
            PathName + ':' + IntToStr(LineNo), Index)
        else
          AddTyped(Findings, 'semgrep', CheckId, SensWord, PathName, Index);
      end;
      Counts[3] := Counts[3] + (Index - Added);
      Result := True;
    finally
      Data.Free;
    end;
  end;

  procedure MarkUnparsed(const Which: string);
  begin
    if (Which <> '') and (Pos(Which + ',', Unparsed + ',') = 0) then
      Unparsed := Unparsed + Which + ',';
  end;

  function ToolCountIndex(const Which: string): Integer;
  var
    n: Integer;
  begin
    Result := -1;
    for n := 0 to 4 do
      if Names[n] = Which then
        Exit(n);
  end;

  procedure NoteAdded(const Which: string; const Added: Integer);
  var
    n: Integer;
  begin
    n := ToolCountIndex(Which);
    if n >= 0 then
      Counts[n] := Counts[n] + (Index - Added);
  end;

  function ApplyRuffJson(const Body: string): Boolean;
  var
    Data: TJSONData;
    Arr: TJSONArray;
    Item, LocObj: TJSONObject;
    n, LineNo, Added: Integer;
    Rule, PathName: string;
  begin
    Result := False;
    Data := nil;
    try
      Data := GetJSON(Body);
    except
      Exit;
    end;
    try
      if Data is TJSONArray then
        Arr := TJSONArray(Data)
      else if (Data is TJSONObject) and
        (TJSONObject(Data).Find('diagnostics') is TJSONArray) then
        Arr := TJSONArray(TJSONObject(Data).Find('diagnostics'))
      else
        Exit;
      Added := Index;
      for n := 0 to Arr.Count - 1 do
      begin
        if not (Arr.Items[n] is TJSONObject) then
          Continue;
        Item := TJSONObject(Arr.Items[n]);
        Rule := Item.Get('code', '');
        PathName := Item.Get('filename', '');
        LineNo := 0;
        if Item.Find('location') is TJSONObject then
        begin
          LocObj := TJSONObject(Item.Find('location'));
          LineNo := LocObj.Get('row', 0);
        end;
        if LineNo > 0 then
          AddTyped(Findings, 'ruff', Rule, '', PathName + ':' + IntToStr(LineNo), Index)
        else
          AddTyped(Findings, 'ruff', Rule, '', PathName, Index);
      end;
      NoteAdded('ruff', Added);
      Result := True;
    finally
      Data.Free;
    end;
  end;

  function ApplyShellcheckJson(const Body: string): Boolean;
  var
    Data: TJSONData;
    Arr: TJSONArray;
    Item: TJSONObject;
    n, LineNo, Added, CodeNum: Integer;
    Rule, PathName, Level: string;
  begin
    Result := False;
    Data := nil;
    try
      Data := GetJSON(Body);
    except
      Exit;
    end;
    try
      if not (Data is TJSONArray) then
        Exit;
      Arr := TJSONArray(Data);
      Added := Index;
      for n := 0 to Arr.Count - 1 do
      begin
        if not (Arr.Items[n] is TJSONObject) then
          Continue;
        Item := TJSONObject(Arr.Items[n]);
        CodeNum := 0;
        if Item.Find('code') is TJSONNumber then
          CodeNum := Item.Get('code', 0);
        if CodeNum > 0 then
          Rule := 'SC' + IntToStr(CodeNum)
        else
          Rule := Item.Get('code', '');
        PathName := Item.Get('file', '');
        LineNo := Item.Get('line', 0);
        Level := LowerCase(Item.Get('level', ''));
        if LineNo > 0 then
          AddTyped(Findings, 'shellcheck', Rule, ShellSensitivity(Level),
            PathName + ':' + IntToStr(LineNo), Index)
        else
          AddTyped(Findings, 'shellcheck', Rule, ShellSensitivity(Level), PathName, Index);
      end;
      NoteAdded('shellcheck', Added);
      Result := True;
    finally
      Data.Free;
    end;
  end;

  function ApplyBanditJson(const Body: string): Boolean;
  var
    Data: TJSONData;
    Root, Item: TJSONObject;
    Arr: TJSONArray;
    n, LineNo, Added: Integer;
    Rule, PathName, SensWord, ConfWord: string;
  begin
    Result := False;
    Data := nil;
    try
      Data := GetJSON(Body);
    except
      Exit;
    end;
    try
      if not (Data is TJSONObject) then
        Exit;
      Root := TJSONObject(Data);
      if not (Root.Find('results') is TJSONArray) then
        Exit;
      Arr := TJSONArray(Root.Find('results'));
      Added := Index;
      for n := 0 to Arr.Count - 1 do
      begin
        if not (Arr.Items[n] is TJSONObject) then
          Continue;
        Item := TJSONObject(Arr.Items[n]);
        Rule := Item.Get('test_id', '');
        PathName := Item.Get('filename', '');
        LineNo := Item.Get('line_number', 0);
        SensWord := BanditSensitivity(Item.Get('issue_severity', ''));
        ConfWord := Item.Get('issue_confidence', '');
        if ConfWord = 'HIGH' then
          Inc(ConfHigh)
        else if ConfWord = 'MEDIUM' then
          Inc(ConfMed)
        else if ConfWord = 'LOW' then
          Inc(ConfLow);
        if LineNo > 0 then
          AddTyped(Findings, 'bandit', Rule, SensWord, PathName + ':' + IntToStr(LineNo), Index)
        else
          AddTyped(Findings, 'bandit', Rule, SensWord, PathName, Index);
      end;
      NoteAdded('bandit', Added);
      Result := True;
    finally
      Data.Free;
    end;
  end;

  function ApplyGitleaksJson(const Body: string): Boolean;
  var
    Data: TJSONData;
    Arr: TJSONArray;
    Item: TJSONObject;
    n, LineNo, Added: Integer;
    Rule, PathName: string;
  begin
    Result := False;
    Data := nil;
    try
      Data := GetJSON(Body);
    except
      Exit;
    end;
    try
      if not (Data is TJSONArray) then
        Exit;
      Arr := TJSONArray(Data);
      Added := Index;
      for n := 0 to Arr.Count - 1 do
      begin
        if not (Arr.Items[n] is TJSONObject) then
          Continue;
        Item := TJSONObject(Arr.Items[n]);
        Rule := Item.Get('RuleID', '');
        PathName := Item.Get('File', '');
        LineNo := Item.Get('StartLine', 0);
        if LineNo > 0 then
          AddTyped(Findings, 'gitleaks', Rule, '', PathName + ':' + IntToStr(LineNo), Index)
        else
          AddTyped(Findings, 'gitleaks', Rule, '', PathName, Index);
      end;
      NoteAdded('gitleaks', Added);
      Result := True;
    finally
      Data.Free;
    end;
  end;

  function EnvelopeField(const Key: string): string;
  var
    Data, Child: TJSONData;
  begin
    Result := '';
    if Trim(Input.ScannerJson) = '' then
      Exit;
    Data := nil;
    try
      Data := GetJSON(Input.ScannerJson);
    except
      Exit;
    end;
    try
      if not (Data is TJSONObject) then
        Exit;
      Child := TJSONObject(Data).Find(Key);
      if Child = nil then
        Exit;
      Result := Child.AsJSON;
    finally
      Data.Free;
    end;
  end;

begin
  ActiveReviewRoot := ExcludeTrailingPathDelimiter(Input.RootDir);
  try
  Names[0] := 'shellcheck';
  Names[1] := 'ruff';
  Names[2] := 'bandit';
  Names[3] := 'semgrep';
  Names[4] := 'gitleaks';
  for i := 0 to 4 do
    Counts[i] := 0;
  Findings := TJSONArray.Create;
  Index := 0;
  Tool := '';
  PendingRule := '';
  PendingSens := '';
  ConfHigh := 0;
  ConfMed := 0;
  ConfLow := 0;
  SemConfHigh := 0;
  SemConfMed := 0;
  SemConfLow := 0;
  SemLikeHigh := 0;
  SemLikeMed := 0;
  SemLikeLow := 0;
  SemImpHigh := 0;
  SemImpMed := 0;
  SemImpLow := 0;
  SawSemgrepBody := False;
  FileHint := '';
  Unparsed := '';
  Skipped := '';
  RuffOwned := False;
  ShellOwned := False;
  BanditOwned := False;
  LeakOwned := False;
  if EnvelopeField('shellcheck') <> '' then
  begin
    ShellOwned := True;
    if not ApplyShellcheckJson(EnvelopeField('shellcheck')) then
      MarkUnparsed('shellcheck');
  end;
  if EnvelopeField('ruff') <> '' then
  begin
    RuffOwned := True;
    if not ApplyRuffJson(EnvelopeField('ruff')) then
      MarkUnparsed('ruff');
  end;
  if EnvelopeField('bandit') <> '' then
  begin
    BanditOwned := True;
    if not ApplyBanditJson(EnvelopeField('bandit')) then
      MarkUnparsed('bandit');
  end;
  if EnvelopeField('gitleaks') <> '' then
  begin
    LeakOwned := True;
    if not ApplyGitleaksJson(EnvelopeField('gitleaks')) then
      MarkUnparsed('gitleaks');
  end;
  Lines := TStringList.Create;
  try
    Lines.Text := Input.ScannerText;
    i := 0;
    while i < Lines.Count do
    begin
      Line := Trim(Lines[i]);
      if SectionTool(Line) <> '' then
      begin
        Tool := SectionTool(Line);
        PendingRule := '';
        PendingSens := '';
        FileHint := '';
        Inc(i);
        Continue;
      end;
      if CodeReviewEndLine(Line) then
        Tool := '';
      if (Tool = '') or (Line = '') or StatusLine(Line) or KpTelemetryLine(Line) then
      begin
        if (Tool <> '') and (Pos('não instalado', Line) > 0) and (Pos(Tool, Skipped) = 0) then
          Skipped := Skipped + Tool + ',';
        Inc(i);
        Continue;
      end;
      Before := Index;
      if (Tool = 'shellcheck') or (Tool = 'ruff') or (Tool = 'gitleaks') then
      begin
        { JSON owns these tools. Text is the human report, not a second parser. }
        if ((Tool = 'shellcheck') and ShellOwned) or ((Tool = 'ruff') and RuffOwned) or
          ((Tool = 'gitleaks') and LeakOwned) then
        begin
          Inc(i);
          Continue;
        end;
        MarkUnparsed(Tool);
      end
      else if Tool = 'bandit' then
      begin
        if BanditOwned then
        begin
          Inc(i);
          Continue;
        end;
        Rule := Capture('^>> Issue: \[(B[0-9]+):', Line, 1);
        if Rule <> '' then
        begin
          PendingRule := Rule;
          PendingSens := '';
        end
        else if PendingRule <> '' then
        begin
          Sens := Capture('^Severity: ([A-Za-z]+)', Line, 1);
          if Sens <> '' then
            PendingSens := BanditSensitivity(Sens);
          Conf := Capture('Confidence: (High|Medium|Low)', Line, 1);
          if Conf = 'High' then
            Inc(ConfHigh)
          else if Conf = 'Medium' then
            Inc(ConfMed)
          else if Conf = 'Low' then
            Inc(ConfLow);
          Loc := Capture('^Location: (.+):([0-9]+):[0-9]+$', Line, 1);
          if Loc <> '' then
          begin
            Loc := Loc + ':' + Capture('^Location: (.+):([0-9]+):[0-9]+$', Line, 2);
            AddTyped(Findings, Tool, PendingRule, PendingSens, Loc, Index);
            PendingRule := '';
            PendingSens := '';
          end;
        end;
      end
      else if Tool = 'semgrep' then
      begin
        SawSemgrepBody := True;
        Inc(i);
        Continue;
      end;
      Noise := (Index = Before) and (Pos(':', Line) > 0) and
        MatchesExpr('[0-9]', Line) and (Length(Line) > 20) and
        not ((Tool = 'bandit') and BanditStructuredLine(Line));
      if Noise and (Pos(Tool, Unparsed) = 0) then
        Unparsed := Unparsed + Tool + ',';
      for N := 0 to 4 do
        if Names[N] = Tool then
          Counts[N] := Counts[N] + (Index - Before);
      Inc(i);
    end;
    if not ApplySemgrepJson(Input.SemgrepJson) then
      if SawSemgrepBody or (Trim(Input.SemgrepJson) <> '') then
        if Pos('semgrep', Unparsed) = 0 then
          Unparsed := Unparsed + 'semgrep,';
  finally
    Lines.Free;
  end;
  if (Unparsed <> '') and (Unparsed[Length(Unparsed)] = ',') then
    SetLength(Unparsed, Length(Unparsed) - 1);
  if (Skipped <> '') and (Skipped[Length(Skipped)] = ',') then
    SetLength(Skipped, Length(Skipped) - 1);

  Application := TJSONObject.Create;
  Application.Add('producer', 'kp-code-review');
  if Input.PRNumber <> '' then
    Application.Add('pr', Copy(Input.PRNumber, 1, 32));
  if Input.PRRepo <> '' then
    Application.Add('repo', Copy(Input.PRRepo, 1, 200));
  if Input.PRTitle <> '' then
    Application.Add('title', Copy(Trim(Input.PRTitle), 1, 200));
  if Input.TargetPath <> '' then
    Application.Add('target', Copy(Input.TargetPath, 1, 200));

  Summary := TJSONObject.Create;
  Summary.Add('finding_count', Index);
  for N := 0 to 4 do
    Summary.Add(Names[N] + '_findings', Counts[N]);
  Summary.Add('bandit_confidence_high', ConfHigh);
  Summary.Add('bandit_confidence_medium', ConfMed);
  Summary.Add('bandit_confidence_low', ConfLow);
  Summary.Add('semgrep_confidence_high', SemConfHigh);
  Summary.Add('semgrep_confidence_medium', SemConfMed);
  Summary.Add('semgrep_confidence_low', SemConfLow);
  Summary.Add('semgrep_likelihood_high', SemLikeHigh);
  Summary.Add('semgrep_likelihood_medium', SemLikeMed);
  Summary.Add('semgrep_likelihood_low', SemLikeLow);
  Summary.Add('semgrep_impact_high', SemImpHigh);
  Summary.Add('semgrep_impact_medium', SemImpMed);
  Summary.Add('semgrep_impact_low', SemImpLow);
  AddSurfaceCounts(Summary, Input.DiffText);
  if Skipped <> '' then
    Summary.Add('tools_skipped', Skipped);
  if Unparsed <> '' then
    Summary.Add('tools_unparsed', Unparsed);

  Manifest := TJSONObject.Create;
  try
    Manifest.Add('contract_version', '1.1.0');
    Manifest.Add('kind', 'metadata_manifest');
    Manifest.Add('plane', 'L1');
    Manifest.Add('application', Application);
    Manifest.Add('summary', Summary);
    Manifest.Add('findings', Findings);
    Result := Manifest.AsJSON;
  finally
    Manifest.Free;
  end;
  finally
    ActiveReviewRoot := '';
  end;
end;

function BeginCodeReviewSemgrepJson(out Dir, Err: string): Boolean;
var
  JsonPath: string;
begin
  Dir := '';
  Err := '';
  if not MakePrivateTempDir('kp-semgrep-json', Dir, Err) then
  begin
    Dir := '';
    Exit(False);
  end;
  JsonPath := IncludeTrailingPathDelimiter(Dir) + 'semgrep.json';
  KpSetEnv('KP_CODE_REVIEW_SEMGREP_JSON', JsonPath);
  Result := True;
end;

function TakeCodeReviewSemgrepJson(const Dir: string): string;
var
  Path: string;
  SL: TStringList;
begin
  Result := '';
  if Dir = '' then
    Exit;
  Path := IncludeTrailingPathDelimiter(Dir) + 'semgrep.json';
  if not FileExists(Path) then
    Exit;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Result := SL.Text;
  finally
    SL.Free;
  end;
  DeleteFile(Path);
end;

procedure MergeSemgrepJson(var Acc: string; const Piece: string);
var
  AccData, PieceData: TJSONData;
  AccArr, PieceArr: TJSONArray;
  i: Integer;

  function HasResults(const Body: string; out Data: TJSONData): Boolean;
  begin
    Data := nil;
    Result := False;
    try
      Data := GetJSON(Body);
    except
      Exit;
    end;
    Result := (Data is TJSONObject) and
      (TJSONObject(Data).Find('results') is TJSONArray);
    if not Result then
    begin
      Data.Free;
      Data := nil;
    end;
  end;

begin
  if Trim(Piece) = '' then
    Exit;
  if Trim(Acc) = '' then
  begin
    Acc := Piece;
    Exit;
  end;
  AccData := nil;
  PieceData := nil;
  try
    if (not HasResults(Acc, AccData)) or (not HasResults(Piece, PieceData)) then
    begin
      Acc := '{';
      Exit;
    end;
    AccArr := TJSONArray(TJSONObject(AccData).Find('results'));
    PieceArr := TJSONArray(TJSONObject(PieceData).Find('results'));
    for i := 0 to PieceArr.Count - 1 do
      AccArr.Add(PieceArr.Items[i].Clone);
    Acc := TJSONObject(AccData).AsJSON;
  finally
    AccData.Free;
    PieceData.Free;
  end;
end;

procedure FinishCodeReviewSemgrepJson(const Dir: string);
begin
  KpSetEnv('KP_CODE_REVIEW_SEMGREP_JSON', '');
  if Dir <> '' then
    RemovePrivateTempDir(Dir);
end;

function BeginCodeReviewScannerJson(out Dir, Err: string): Boolean;
var
  Base: string;
begin
  Dir := '';
  Err := '';
  if not MakePrivateTempDir('kp-scanner-json', Dir, Err) then
  begin
    Dir := '';
    Exit(False);
  end;
  Base := IncludeTrailingPathDelimiter(Dir);
  KpSetEnv('KP_CODE_REVIEW_RUFF_JSON', Base + 'ruff.json');
  KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_JSON', Base + 'shellcheck.json');
  KpSetEnv('KP_CODE_REVIEW_BANDIT_JSON', Base + 'bandit.json');
  KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', Base + 'gitleaks.json');
  Result := True;
end;

function ReadPrivateJson(const Path: string): string;
var
  SL: TStringList;
begin
  Result := '';
  if (Path = '') or not FileExists(Path) then
    Exit;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Result := SL.Text;
  finally
    SL.Free;
  end;
  DeleteFile(Path);
end;

function ParseScannerPiece(const Body: string): TJSONData;
begin
  try
    Result := GetJSON(Body);
  except
    { Not an array and not a Bandit results object, so the apply step
      records the tool as unparsed instead of dropping the file. }
    Result := TJSONObject.Create;
  end;
end;

function TakeCodeReviewScannerJson(const Dir: string): string;
var
  Base, Ruff, Shell, Bandit, Leaks: string;
  Env: TJSONObject;
begin
  Result := '';
  if Dir = '' then
    Exit;
  Base := IncludeTrailingPathDelimiter(Dir);
  Ruff := ReadPrivateJson(Base + 'ruff.json');
  Shell := ReadPrivateJson(Base + 'shellcheck.json');
  Bandit := ReadPrivateJson(Base + 'bandit.json');
  Leaks := ReadPrivateJson(Base + 'gitleaks.json');
  if (Trim(Ruff) = '') and (Trim(Shell) = '') and (Trim(Bandit) = '') and
    (Trim(Leaks) = '') then
    Exit;
  Env := TJSONObject.Create;
  try
    if Trim(Ruff) <> '' then
      Env.Add('ruff', ParseScannerPiece(Ruff));
    if Trim(Shell) <> '' then
      Env.Add('shellcheck', ParseScannerPiece(Shell));
    if Trim(Bandit) <> '' then
      Env.Add('bandit', ParseScannerPiece(Bandit));
    if Trim(Leaks) <> '' then
      Env.Add('gitleaks', ParseScannerPiece(Leaks));
    Result := Env.AsJSON;
  finally
    Env.Free;
  end;
end;

procedure MergeScannerJson(var Acc: string; const Piece: string);
var
  AccData, PieceData: TJSONData;
  AccObj, PieceObj: TJSONObject;
  Key: string;
  AccChild, PieceChild: TJSONData;
  AccArr, PieceArr: TJSONArray;
  i, j: Integer;
  Keys: array[0..3] of string;
begin
  if Trim(Piece) = '' then
    Exit;
  if Trim(Acc) = '' then
  begin
    Acc := Piece;
    Exit;
  end;
  Keys[0] := 'ruff';
  Keys[1] := 'shellcheck';
  Keys[2] := 'bandit';
  Keys[3] := 'gitleaks';
  AccData := nil;
  PieceData := nil;
  try
    try
      AccData := GetJSON(Acc);
      PieceData := GetJSON(Piece);
    except
      Acc := '{';
      Exit;
    end;
    if not ((AccData is TJSONObject) and (PieceData is TJSONObject)) then
    begin
      Acc := '{';
      Exit;
    end;
    AccObj := TJSONObject(AccData);
    PieceObj := TJSONObject(PieceData);
    for i := 0 to 3 do
    begin
      Key := Keys[i];
      PieceChild := PieceObj.Find(Key);
      if PieceChild = nil then
        Continue;
      AccChild := AccObj.Find(Key);
      if AccChild = nil then
      begin
        AccObj.Add(Key, PieceChild.Clone);
        Continue;
      end;
      if (Key = 'bandit') and (AccChild is TJSONObject) and (PieceChild is TJSONObject) and
        (TJSONObject(AccChild).Find('results') is TJSONArray) and
        (TJSONObject(PieceChild).Find('results') is TJSONArray) then
      begin
        AccArr := TJSONArray(TJSONObject(AccChild).Find('results'));
        PieceArr := TJSONArray(TJSONObject(PieceChild).Find('results'));
        for j := 0 to PieceArr.Count - 1 do
          AccArr.Add(PieceArr.Items[j].Clone);
      end
      else if (AccChild is TJSONArray) and (PieceChild is TJSONArray) then
      begin
        AccArr := TJSONArray(AccChild);
        PieceArr := TJSONArray(PieceChild);
        for j := 0 to PieceArr.Count - 1 do
          AccArr.Add(PieceArr.Items[j].Clone);
      end
      else
      begin
        Acc := '{';
        Exit;
      end;
    end;
    Acc := AccObj.AsJSON;
  finally
    AccData.Free;
    PieceData.Free;
  end;
end;

procedure FinishCodeReviewScannerJson(const Dir: string);
begin
  KpSetEnv('KP_CODE_REVIEW_RUFF_JSON', '');
  KpSetEnv('KP_CODE_REVIEW_SHELLCHECK_JSON', '');
  KpSetEnv('KP_CODE_REVIEW_BANDIT_JSON', '');
  KpSetEnv('KP_CODE_REVIEW_GITLEAKS_JSON', '');
  if Dir <> '' then
    RemovePrivateTempDir(Dir);
end;

function RunReviewCljTier0(const BinPath: string; const Input: TReviewTier0Input;
  out ResultRec: TReviewTier0Result): Boolean;
var
  Persona, RequestBody, Combined, Verdict, Reason, Norm: string;
  SageResp: TJSONObject;
  RecommendDeep: Boolean;
  Code: Integer;
  Parsed: Boolean;
  Cause: TRemoraUnavailableCause;
begin
  ResultRec.EscalateLLM := True;
  ResultRec.Tier0Source := 'skipped';
  ResultRec.Summary := '';
  ResultRec.RawRemoraJSON := '';
  ResultRec.StrictBlocked := False;
  ResultRec.Cause := racNone;
  ResultRec.TrustMissing := False;
  ResultRec.BadResponse := False;
  Result := True;

  if ReviewTier0SkipRequested then
  begin
    ResultRec.Tier0Source := 'skipped';
    ResultRec.Summary := 'tier-0 CLJ ignorado (KP_REVIEW_SKIP_CLJ=1)';
    if ReviewTier0StrictRequired then
    begin
      ResultRec.StrictBlocked := True;
      ResultRec.EscalateLLM := False;
    end;
    Exit;
  end;

  if not EmbeddedLicenseTrustReady then
  begin
    ResultRec.Tier0Source := 'unavailable';
    ResultRec.Summary := 'embedded hybrid trust anchor missing';
    ResultRec.TrustMissing := True;
    if ReviewTier0StrictRequired then
      ResultRec.StrictBlocked := True;
    Exit;
  end;

  RequestBody := BuildReviewManifest(Input);
  Persona := Trim(KpGetenv('KP_REVIEW_REMORA_PERSONA'));
  if Persona = '' then
    Persona := 'code-review';

  if not InvokeRemoraDetailed(BinPath, RequestBody, Persona, Combined, Code, Cause) then
  begin
    ResultRec.Tier0Source := 'unavailable';
    if Cause = racNone then
      Cause := racLicenseMissing;
    ResultRec.Cause := Cause;
    if (Cause = racLicenseMissing) and (not RemoraLicenseConfigured) then
      ResultRec.Summary := RemoraUnavailableSummary(racLicenseMissing, Code, '')
    else
      ResultRec.Summary := RemoraUnavailableSummary(Cause, Code, BoundRemoraProcessLine(Combined));
    if ReviewTier0StrictRequired then
      ResultRec.StrictBlocked := True;
    Exit;
  end;

  Combined := Trim(Combined);
  ResultRec.RawRemoraJSON := Combined;
  if Combined = '' then
  begin
    ResultRec.Tier0Source := 'unavailable';
    ResultRec.Summary := RemoraUnavailableSummary(racProcessExit, Code, BoundRemoraProcessLine(Combined));
    ResultRec.BadResponse := True;
    if ReviewTier0StrictRequired then
      ResultRec.StrictBlocked := True;
    Exit;
  end;

  try
    SageResp := GetJSON(Combined) as TJSONObject;
  except
    ResultRec.Tier0Source := 'unavailable';
    ResultRec.Summary := 'Resposta Remora não é JSON válido';
    ResultRec.BadResponse := True;
    if ReviewTier0StrictRequired then
      ResultRec.StrictBlocked := True;
    Exit;
  end;

  try
    Parsed := ParseRemoraFirstDecision(SageResp, Verdict, Reason, RecommendDeep);
    if not Parsed then
    begin
      ResultRec.Tier0Source := 'remora';
      ResultRec.Summary := RemoraUnavailableSummary(racNoDecision, 0, '');
      ResultRec.Cause := racNoDecision;
      Exit;
    end;
    Norm := NormalizeRemoraVerdict(Verdict);
    ResultRec.Tier0Source := 'remora';
    if Reason = '' then
      Reason := 'verdict=' + Verdict;
    ResultRec.Summary := Reason;
    if VerdictResolvedWithoutLLM(Norm) then
    begin
      ResultRec.Summary := RemoraNonMonitorReason(Combined);
      if ResultRec.Summary <> '' then
      begin
        ResultRec.Summary := ResultRec.Summary + ' (verdict :escalate — escalar LLM)';
        ResultRec.EscalateLLM := True;
        Exit;
      end;
      ResultRec.Summary := IncompleteCoverageReason(RequestBody);
      if ResultRec.Summary <> '' then
      begin
        ResultRec.EscalateLLM := True;
        Exit;
      end;
      ResultRec.Summary := Reason;
      ResultRec.EscalateLLM := False;
      Exit;
    end;
    ResultRec.EscalateLLM := True;
    if Norm = 'escalate' then
      ResultRec.Summary := Reason + ' (verdict :escalate — escalar LLM)'
    else
      ResultRec.Summary := Reason + ' (verdict desconhecido: ' + Verdict +
        ' — escalar LLM, fail-closed como sage-remora)';
  finally
    SageResp.Free;
  end;
end;

function RemoraNonMonitorReason(const RawJSON: string): string;
var
  Data: TJSONData;
  Root, Item: TJSONObject;
  Decisions: TJSONArray;
  i: Integer;
  Verdict: string;
begin
  Result := 'JSON inválido';
  if Trim(RawJSON) = '' then
    Exit;
  Data := nil;
  try
    try
      Data := GetJSON(RawJSON);
    except
      Exit;
    end;
    if not (Data is TJSONObject) then
      Exit;
    Root := TJSONObject(Data);
    if not (Root.Find('decisions') is TJSONArray) then
      Exit;
    Decisions := TJSONArray(Root.Find('decisions'));
    if Decisions.Count = 0 then
      Exit;
    Result := '';
    for i := 0 to Decisions.Count - 1 do
    begin
      if not (Decisions.Items[i] is TJSONObject) then
        Exit('decisão ilegível');
      Item := TJSONObject(Decisions.Items[i]);
      Verdict := NormalizeRemoraVerdict(Item.Get('verdict', ''));
      if not VerdictResolvedWithoutLLM(Verdict) then
      begin
        Result := Item.Get('reason', '');
        if Result = '' then
          Result := 'verdict=' + Item.Get('verdict', '');
        Exit;
      end;
    end;
  finally
    Data.Free;
  end;
end;

function FormatRuffGuidelineSection(const RawJSON: string): string;
const
  MaxLocs = 3;
var
  Data: TJSONData;
  Root, Item, Group, Groups: TJSONObject;
  Decisions, Locs: TJSONArray;
  Order: TStringList;
  i, n: Integer;
  Pattern, Focus, Loc, Line: string;
  Guideline: Boolean;
begin
  Result := '';
  if Trim(RawJSON) = '' then
    Exit;
  Data := nil;
  Groups := TJSONObject.Create;
  Order := TStringList.Create;
  try
    try
      Data := GetJSON(RawJSON);
    except
      Exit;
    end;
    if not (Data is TJSONObject) then
      Exit;
    Root := TJSONObject(Data);
    if not (Root.Find('decisions') is TJSONArray) then
      Exit;
    Decisions := TJSONArray(Root.Find('decisions'));
    for i := 0 to Decisions.Count - 1 do
    begin
      if not (Decisions.Items[i] is TJSONObject) then
        Continue;
      Item := TJSONObject(Decisions.Items[i]);
      Guideline := (Item.Find('guideline') is TJSONBoolean) and
        TJSONBoolean(Item.Find('guideline')).AsBoolean;
      if not Guideline then
        Continue;
      if Item.Get('source_type', '') <> 'ruff' then
        Continue;
      Pattern := Item.Get('pattern', '');
      if Pattern = '' then
        Continue;
      if Groups.Find(Pattern) = nil then
      begin
        Group := TJSONObject.Create;
        Group.Add('count', 0);
        Group.Add('focus', Item.Get('focus', ''));
        Group.Add('locations', TJSONArray.Create);
        Groups.Add(Pattern, Group);
        Order.Add(Pattern);
      end;
      Group := TJSONObject(Groups.Find(Pattern));
      Group.Integers['count'] := Group.Integers['count'] + 1;
      Loc := Item.Get('location', '');
      Locs := TJSONArray(Group.Find('locations'));
      if (Loc <> '') and (Group.Integers['count'] <= MaxLocs) then
        Locs.Add(Loc);
    end;
    if Order.Count = 0 then
      Exit;
    Result := '## Diretrizes (ruff)' + LineEnding + LineEnding;
    for i := 0 to Order.Count - 1 do
    begin
      Group := TJSONObject(Groups.Find(Order[i]));
      Focus := Group.Get('focus', '');
      Line := '- **' + Order[i] + '** (' + IntToStr(Group.Integers['count']) + ')';
      if Focus <> '' then
        Line := Line + ' - ' + Focus;
      Result := Result + Line + LineEnding;
      Locs := TJSONArray(Group.Find('locations'));
      for n := 0 to Locs.Count - 1 do
        if n < MaxLocs then
          Result := Result + '  - ' + Locs.Strings[n] + LineEnding;
    end;
  finally
    Data.Free;
    Groups.Free;
    Order.Free;
  end;
end;

function FormatReviewTier0Report(const ResultRec: TReviewTier0Result): string;
var
  Section: string;
begin
  Result :=
    '# kp-review — tier-0 CLJ (Sage Remora externo)' + LineEnding + LineEnding +
    '- **fonte:** ' + ResultRec.Tier0Source + LineEnding +
    '- **escalar LLM:** ' + BoolToStr(ResultRec.EscalateLLM, 'sim', 'não') + LineEnding +
    '- **resumo:** ' + ResultRec.Summary + LineEnding + LineEnding +
    'Nenhuma chamada LLM neste caminho (issue #211).' + LineEnding;
  Section := FormatRuffGuidelineSection(ResultRec.RawRemoraJSON);
  if Section <> '' then
    Result := Result + LineEnding + Section;
end;

end.
