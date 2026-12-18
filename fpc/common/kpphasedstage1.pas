unit kpphasedstage1;

{$mode objfpc}{$H+}

{ 5.36, contract 0 (keen-platypus#515, docs/desenho/5.36.md): stage 1 is a result of its own. In PR
  mode the findings of the deterministic stage reach stdout and a provisional --json-out before the
  first stage 2 call, so a run cut by the caller's timeout (kp-saida-124) or an LLM that never answers
  still delivers them. The LLM is enrichment: outcome.stage1 / outcome.llm say how far each part got.
  New code of the phased review goes in a unit of its own (ADR-0023). }

interface

uses
  Classes, SysUtils, fpjson, kpreviewgrounding, kpphasedclaims, kpphasedoutcome, kpphasedargs, kpphasedreport,
  kpphasedrunstate;

const
  Stage1Heading = '=== kp-review-phased: estágio 1 (determinístico) ===';
  Stage1MaxLines = 400;
  { 5.36 contract 0.5 (S17): the default deadline of --pr when KP_REVIEW_PHASED_DEADLINE_S is unset }
  PrDefaultDeadlineS = 300;

type
  TStage1Writer = procedure(const S: string);

{ the readable stage 1 block: heading, the stage1 line and one line per scanner signal (severity,
  file:line, rule, tool; never the matched text), in file and line order }
function Stage1FindingsText(const State: string; FilesScanned, FilesTotal: Integer;
  const Signals: TSignals): string;
{ outcome.llm.state: in_progress (provisional report) | not_run | partial | complete }
function Stage1LlmState(Provisional: Boolean; const Status: string; const O: TOutcome): string;
{ outcome.llm.reason: the first reason of O that belongs to the LLM ('' = none) }
function Stage1LlmReason(const O: TOutcome): string;

{ outcome.stage1.state from the counts: complete when every file was scanned, else partial }
function Stage1StateOf(FilesScanned, FilesTotal: Integer): string;
{ a new run }
procedure Stage1Reset;
{ the CLI programs stream: the block goes to the writer (stdout by default) when stage 1 is recorded }
procedure SetPhasedStdoutStreaming(On: Boolean);
{ where a streamed block goes (nil = the process stdout, flushed) }
procedure SetStage1Writer(W: TStage1Writer);
{ stage 1 finished: keep its state and signals for the report and emit the block }
procedure Stage1Record(const State: string; FilesScanned, FilesTotal: Integer; const Signals: TSignals);
{ '' (not recorded: outcome.stage1/llm are left out) | complete | partial | not_run }
function Stage1State: string;
{ TextOut starts with the stage 1 block, once }
procedure Stage1PrefixOut(var TextOut: string);
{ the bytes at the start of TextOut that were already streamed }
function PhasedStdoutFlushed: Integer;

{ the provisional report (contract 0.4): status partial, outcome.llm.state in_progress }
procedure WritePhasedProvisionalReport(const Opt: TPhasedOptions; const MxRun: TPhasedMatrixRun;
  var TextErr: string);
function Stage1Provisional: Boolean;
{ on while the provisional report is built and written (WritePhasedProvisionalReport sets it) }
procedure Stage1SetProvisional(On: Boolean);
{ while the provisional report is built, the outcome is llm_not_run (the LLM has not answered yet) }
procedure Stage1AdjustOutcome(var O: TOutcome);
{ outcome.stage1 and outcome.llm, when stage 1 was recorded }
procedure Stage1AddOutcome(Item: TJSONObject; const Status: string; const O: TOutcome);
{ the outcome the run computed (history), for the stdout line }
procedure Stage1NoteOutcome(const Status: string; const O: TOutcome);
{ '- **outcome_stages:** ...' + LineEnding, or '' when stage 1 was not recorded }
function Stage1OutcomeLine: string;
{ 5.36 (correction of the 1st real run, #515): the status of a run whose stage 1 is complete. A failed
  LLM part (every call failed, budget_exhausted included) is a partial result, not a failure: 'failed'
  becomes 'partial' (exit 0). Any other status, and a stage 1 not recorded or not complete, is unchanged. }
function Stage1RunStatus(const Status: string): string;
{ D5.36-18: the deadline cut stage 1 and stage 2 did not run; outcome.llm.state is not_run }
procedure Stage1MarkLlmNotRun;
{ writes a report: exclusive create the first time; over the provisional report of this run by an
  exclusive temporary in the same directory and rename(2), so a half report never exists }
function Stage1WriteReportFile(const Path, Content: string; out Err: string): Boolean;

{ --diff-only (order of the operator, 25/nov): stage 1 always runs. Without a checkout the files of
  the PR are read at its head through the API into a private directory (Root), which the run removes
  at its end (Stage1Finish) or on TERM (kpsecuretemp). Removed files are not read. A file the API does
  not give is left out (Err says which; stage 1 is then partial) and never refuses the run: the
  refusal stage1_failed stays the one of a kp-code-review that failed. False (Root '') when not even
  the head could be read. }
function Stage1FetchHeadFiles(const Repo, PR: string; const Files: TChangedFiles; out Root, Err: string): Boolean;
{ a path the API may name and the private directory may hold: relative, no '.', '..' or '.git' part }
function Stage1SafeRelPath(const P: string): Boolean;
{ the end of a run: the private directory of Stage1FetchHeadFiles goes away }
procedure Stage1Finish;

type
  { 5.36 contract 8: what RunStage1ForFiles gives the --pr and the --base }
  TStage1Join = record
    CrAbs: string;
    Scanner: string;          { the stage 1 block, in file order (stderr and the tier-0 scanner text) }
    SemJson, ScanJson: string;
    Names, Texts: TStrArr;    { the scanned files and their text for the prompts }
    Unans: TUnansweredList;   { the files the deadline cut (stage1, budget_exhausted) }
    Scanned, Total: Integer;
    Cut: Boolean;
    ErrMsg: string;           { the kp-bin line of a failure (stage1_failed) }
  end;

{ 5.36 contract 8: the text of one file for the prompts: the text of its child plus one line per
  semgrep result of the set JSON on AbsPath ('semgrep: <SEVERITY> <RelPath>:<line> <check_id>', or
  'semgrep: nenhum achado') and one per gitleaks finding whose File is RelPath (or AbsPath)
  ('gitleaks: <RuleID> <RelPath>:<StartLine> (commit <7>)', or 'gitleaks: nenhum achado neste
  arquivo'). Never the matched text, the Secret or the Match. }
function Stage1SetFileText(const ChildOut, RelPath, AbsPath, SemJson, GlJson: string): string;
{ 5.36 contract 8: stage 1 of --pr and --base. Files not removed (and, with DiffOnly, present under
  S1Root) are scanned under S1Root: one kp-code-review --set job and one per-file job each, at most
  KP_REVIEW_PHASED_STAGE1_PARALLEL at a time, with the trusted configs of RootDir at BaseRef armed.
  RemovedWord names the subject in the line of a removed file ('PR' or 'diff'). At its end the LLM
  budget starts (StartPhasedLlmBudget) and GStage1S is the duration. False on a failure (J.ErrMsg). }
function RunStage1ForFiles(const Argv0, RootDir, BaseRef, S1Root, RemovedWord: string;
  const Files: TChangedFiles; DiffOnly: Boolean; out J: TStage1Join): Boolean;

implementation

uses
{$IFDEF UNIX}
  BaseUnix,
{$ENDIF}
  kpcommon, kpjsonutf8, kpsecuretemp, kpreviewtier0, kpphasedpr, kpphasedstage1pool;

var
  GStream: Boolean = False;
  GWriter: TStage1Writer = nil;
  GBlock: string = '';
  GFlushed: Integer = 0;
  GState: string = '';
  GScanned: Integer = 0;
  GTotal: Integer = 0;
  GFindings: Integer = 0;
  GProvisional: Boolean = False;
  GProvPath: string = '';
  GNoted: Boolean = False;
  GNotedStatus: string = '';
  GNotedOutcome: TOutcome;
  GHeadRoot: string = '';
  GLlmNotRun: Boolean = False;

const
  { the reasons of outcome that belong to the LLM, in the precedence of ComputeOutcome }
  LlmReasons: array[0..7] of string = ('external_not_authorized', 'tier_blocked', 'budget_exhausted',
    'harness_error', 'format_error', 'llm_not_run', 'unverified_claims', 'claims_capped');
  { the reasons that leave the LLM part partial (run_error is the run's, but the LLM did not finish) }
  LlmPartialReasons: array[0..7] of string = ('run_error', 'external_not_authorized', 'tier_blocked',
    'budget_exhausted', 'harness_error', 'format_error', 'unverified_claims', 'claims_capped');

function InList(const S: string; const L: array of string): Boolean;
var
  i: Integer;
begin
  for i := 0 to High(L) do
    if L[i] = S then
      Exit(True);
  Result := False;
end;

function LineNum(const S: string): Int64;
begin
  if not TryStrToInt64(S, Result) then
    Result := High(Int64);
end;

{ file, then numeric line, then the original order }
function SignalBefore(const A, B: TSignal; IA, IB: Integer): Boolean;
begin
  if A.FilePath <> B.FilePath then
    Exit(A.FilePath < B.FilePath);
  if LineNum(A.Line) <> LineNum(B.Line) then
    Exit(LineNum(A.Line) < LineNum(B.Line));
  Result := IA < IB;
end;

function Stage1FindingsText(const State: string; FilesScanned, FilesTotal: Integer;
  const Signals: TSignals): string;
var
  Ord: array of Integer;
  i, j, k: Integer;
  Loc, Sev, Rule, Tool: string;
begin
  SetLength(Ord, Length(Signals));
  for i := 0 to High(Ord) do
    Ord[i] := i;
  for i := 1 to High(Ord) do
  begin
    k := Ord[i];
    j := i - 1;
    while (j >= 0) and SignalBefore(Signals[k], Signals[Ord[j]], k, Ord[j]) do
    begin
      Ord[j + 1] := Ord[j];
      Dec(j);
    end;
    Ord[j + 1] := k;
  end;
  Result := Stage1Heading + LineEnding + '- **stage1:** ' + State + ' files=' + IntToStr(FilesScanned) + '/' +
    IntToStr(FilesTotal) + ' findings=' + IntToStr(Length(Signals)) + LineEnding;
  for i := 0 to High(Ord) do
  begin
    if i >= Stage1MaxLines then
    begin
      Result := Result + '- ... +' + IntToStr(Length(Ord) - i) + ' (signals[] do --json-out)' + LineEnding;
      Break;
    end;
    k := Ord[i];
    Loc := Signals[k].FilePath;
    if Signals[k].Line <> '' then
      Loc := Loc + ':' + Signals[k].Line;
    Sev := Signals[k].Severity;
    if Sev = '' then
      Sev := '-';
    Rule := Signals[k].Rule;
    if Rule = '' then
      Rule := '-';
    Tool := Signals[k].Tool;
    if Tool = '' then
      Tool := '-';
    Result := Result + '- ' + Sev + ' ' + Loc + ' ' + Rule + ' (' + Tool + ')' + LineEnding;
  end;
  Result := Result + LineEnding;
end;

function Stage1LlmState(Provisional: Boolean; const Status: string; const O: TOutcome): string;
var
  i: Integer;
begin
  if Provisional then
    Exit('in_progress');
  if GLlmNotRun or (Status = 'tier0_only') then
    Exit('not_run');
  if Status <> 'ok' then
    Exit('partial');
  for i := 0 to High(O.Reasons) do
    if InList(O.Reasons[i], LlmPartialReasons) then
      Exit('partial');
  Result := 'complete';
end;

function Stage1LlmReason(const O: TOutcome): string;
var
  i: Integer;
begin
  for i := 0 to High(O.Reasons) do
    if InList(O.Reasons[i], LlmReasons) then
      Exit(O.Reasons[i]);
  Result := '';
end;

function Stage1StateOf(FilesScanned, FilesTotal: Integer): string;
begin
  if FilesScanned >= FilesTotal then
    Result := 'complete'
  else
    Result := 'partial';
end;

procedure Stage1Reset;
begin
  GBlock := '';
  GFlushed := 0;
  GState := '';
  GScanned := 0;
  GTotal := 0;
  GFindings := 0;
  GProvisional := False;
  GProvPath := '';
  GNoted := False;
  GNotedStatus := '';
  GNotedOutcome.Reasons := nil;
  GLlmNotRun := False;
end;

procedure SetPhasedStdoutStreaming(On: Boolean);
begin
  GStream := On;
end;

procedure SetStage1Writer(W: TStage1Writer);
begin
  GWriter := W;
end;

procedure Stage1Record(const State: string; FilesScanned, FilesTotal: Integer; const Signals: TSignals);
begin
  GState := State;
  GScanned := FilesScanned;
  GTotal := FilesTotal;
  GFindings := Length(Signals);
  GBlock := Stage1FindingsText(State, FilesScanned, FilesTotal, Signals);
  GFlushed := 0;
  if not GStream then
    Exit;
  if Assigned(GWriter) then
    GWriter(GBlock)
  else
  begin
    Write(Output, GBlock);
    Flush(Output);
  end;
  GFlushed := Length(GBlock);
end;

function Stage1State: string;
begin
  Result := GState;
end;

procedure Stage1PrefixOut(var TextOut: string);
begin
  if (GBlock <> '') and (Copy(TextOut, 1, Length(GBlock)) <> GBlock) then
    TextOut := GBlock + TextOut;
end;

function PhasedStdoutFlushed: Integer;
begin
  Result := GFlushed;
end;

procedure WritePhasedProvisionalReport(const Opt: TPhasedOptions; const MxRun: TPhasedMatrixRun;
  var TextErr: string);
var
  NoClaims: TClaims;
  NoVerdicts: array of TVerdict;
  NoStr: TStrArr;
  NoExtras: TPhasedReportExtras;
begin
  if Trim(Opt.JsonOutPath) = '' then
    Exit;
  NoClaims := nil;
  SetLength(NoVerdicts, 0);
  NoStr := nil;
  NoExtras.Stage2Ran := False;
  NoExtras.Skipped := nil;
  NoExtras.Capped := nil;
  NoExtras.Opinions := nil;
  NoExtras.ClaimQs := nil;
  NoExtras.Unanswered := nil;
  NoExtras.ChronicRuns := 0;
  NoExtras.ChronicReason := '';
  NoExtras.ChronicHint := '';
  GProvisional := True;
  try
    WritePhasedReviewReportIfRequested(Opt, MxRun, 'partial', 0, 0, 0, 0, 0, 0, NoClaims, NoVerdicts, NoStr, NoStr,
      NoExtras, TextErr);
  finally
    GProvisional := False;
  end;
end;

function Stage1Provisional: Boolean;
begin
  Result := GProvisional;
end;

procedure Stage1SetProvisional(On: Boolean);
begin
  GProvisional := On;
end;

procedure Stage1AdjustOutcome(var O: TOutcome);
begin
  if not GProvisional then
    Exit;
  SetLength(O.Reasons, 1);
  O.Reasons[0] := 'llm_not_run';
  O.Reason := 'llm_not_run';
  O.Conclusive := False;
end;

procedure Stage1AddOutcome(Item: TJSONObject; const Status: string; const O: TOutcome);
var
  St, Llm: TJSONObject;
  Why: string;
begin
  if GState = '' then
    Exit;
  St := TJSONObject.Create;
  St.Add('state', KpJsonStr(GState));
  St.Add('files_scanned', GScanned);
  St.Add('files_total', GTotal);
  St.Add('findings', GFindings);
  Item.Add('stage1', St);
  Llm := TJSONObject.Create;
  Llm.Add('state', KpJsonStr(Stage1LlmState(GProvisional, Status, O)));
  Why := Stage1LlmReason(O);
  if Why <> '' then
    Llm.Add('reason', KpJsonStr(Why));
  Item.Add('llm', Llm);
end;

procedure Stage1NoteOutcome(const Status: string; const O: TOutcome);
begin
  GNoted := True;
  GNotedStatus := Status;
  GNotedOutcome := O;
end;

function Stage1OutcomeLine: string;
var
  Why: string;
begin
  if (GState = '') or not GNoted then
    Exit('');
  Result := '- **outcome_stages:** stage1=' + GState + ' findings=' + IntToStr(GFindings) + ' files=' +
    IntToStr(GScanned) + '/' + IntToStr(GTotal) + ' · llm=' + Stage1LlmState(False, GNotedStatus, GNotedOutcome);
  Why := Stage1LlmReason(GNotedOutcome);
  if (Why <> '') and (Stage1LlmState(False, GNotedStatus, GNotedOutcome) <> 'complete') then
    Result := Result + ' reason=' + Why;
  Result := Result + LineEnding;
end;

function Stage1RunStatus(const Status: string): string;
begin
  if (Status = 'failed') and (GState = 'complete') then
    Result := 'partial'
  else
    Result := Status;
end;

procedure Stage1MarkLlmNotRun;
begin
  GLlmNotRun := True;
end;

function Stage1WriteReportFile(const Path, Content: string; out Err: string): Boolean;
var
  Tmp: string;
  N: Integer;
begin
  Err := '';
  if (GProvPath = '') or (Path <> GProvPath) or GProvisional then
  begin
    Result := WritePrivateFileExclusive(Path, Content, Err);
    if Result and GProvisional then
      GProvPath := Path;
    Exit;
  end;
  { over the provisional report of this run: an exclusive temporary next to it, then rename(2) }
  Result := False;
  for N := 1 to 8 do
  begin
    Tmp := Path + '.kp-' + IntToStr(GetProcessID) + '-' + IntToStr(GetTickCount64) + '-' + IntToStr(N) + '.tmp';
    if WritePrivateFileExclusive(Tmp, Content, Err) then
    begin
{$IFDEF UNIX}
      if FpRename(Tmp, Path) <> 0 then
      begin
        Err := 'rename: errno ' + IntToStr(fpgeterrno);
        FpUnlink(Tmp);
        Exit;
      end;
{$ELSE}
      DeleteFile(Path);
      if not RenameFile(Tmp, Path) then
      begin
        Err := 'rename falhou';
        DeleteFile(Tmp);
        Exit;
      end;
{$ENDIF}
      GProvPath := '';
      Exit(True);
    end;
  end;
end;

function Stage1SafeRelPath(const P: string): Boolean;
var
  Parts: TStringList;
  i: Integer;
begin
  Result := False;
  if (P = '') or (P[1] = '/') or (Pos('\', P) > 0) or (Pos(#0, P) > 0) then
    Exit;
  Parts := TStringList.Create;
  try
    Parts.StrictDelimiter := True;
    Parts.Delimiter := '/';
    Parts.DelimitedText := P;
    for i := 0 to Parts.Count - 1 do
      if (Parts[i] = '') or (Parts[i] = '.') or (Parts[i] = '..') or SameText(Parts[i], '.git') then
        Exit;
  finally
    Parts.Free;
  end;
  Result := True;
end;

function UrlPathEscape(const P: string): string;
const
  Hex = '0123456789ABCDEF';
var
  i: Integer;
  C: Char;
begin
  Result := '';
  for i := 1 to Length(P) do
  begin
    C := P[i];
    if C in ['A'..'Z', 'a'..'z', '0'..'9', '-', '.', '_', '~', '/'] then
      Result := Result + C
    else
      Result := Result + '%' + Hex[(Ord(C) shr 4) + 1] + Hex[(Ord(C) and 15) + 1];
  end;
end;

function HexLower(const S: string): Boolean;
var
  i: Integer;
begin
  for i := 1 to Length(S) do
    if not (S[i] in ['0'..'9', 'a'..'f']) then
      Exit(False);
  Result := True;
end;

function Stage1FetchHeadFiles(const Repo, PR: string; const Files: TChangedFiles; out Root, Err: string): Boolean;
var
  Head, Body, StdErrT, Target: string;
  Code, i: Integer;
  FS: TFileStream;
begin
  Result := False;
  Root := '';
  Err := '';
  if not RunCaptureStreams('gh', ['pr', 'view', PR, '--repo', Repo, '--json', 'headRefOid', '--jq', '.headRefOid'],
    60000, Head, StdErrT, Code) or (Code <> 0) then
  begin
    Err := 'gh pr view headRefOid falhou: ' + Copy(Trim(StdErrT), 1, 300);
    Exit;
  end;
  Head := Trim(Head);
  if (Length(Head) < 7) or (Length(Head) > 64) or not HexLower(Head) then
  begin
    Err := 'headRefOid inválido';
    Exit;
  end;
  if not MakePrivateTempDir('kp-stage1-head', GHeadRoot, Err) then
  begin
    GHeadRoot := '';
    Exit;
  end;
  for i := 0 to High(Files) do
  begin
    if ChangedFileRemoved(Files[i]) then
      Continue;
    if not Stage1SafeRelPath(Files[i].Filename) then
    begin
      Err := Err + 'caminho recusado: ' + Files[i].Filename + LineEnding;
      Continue;
    end;
    if not RunCaptureStreams('gh', ['api', '-H', 'Accept: application/vnd.github.raw',
      'repos/' + Repo + '/contents/' + UrlPathEscape(Files[i].Filename) + '?ref=' + Head], 120000, Body, StdErrT,
      Code) or (Code <> 0) then
    begin
      Err := Err + 'gh api contents falhou em ' + Files[i].Filename + ': ' + Copy(Trim(StdErrT), 1, 300) +
        LineEnding;
      Continue;
    end;
    Target := IncludeTrailingPathDelimiter(GHeadRoot) + Files[i].Filename;
    if not ForceDirectories(ExtractFileDir(Target)) then
    begin
      Err := Err + 'não criou o diretório de ' + Files[i].Filename + LineEnding;
      Continue;
    end;
    try
      FS := TFileStream.Create(Target, fmCreate or fmShareExclusive);
      try
        if Body <> '' then
          FS.WriteBuffer(Body[1], Length(Body));
      finally
        FS.Free;
      end;
    except
      on E: Exception do
      begin
        Err := Err + 'não gravou ' + Files[i].Filename + ': ' + E.Message + LineEnding;
        DeleteFile(Target);
      end;
    end;
  end;
  Root := GHeadRoot;
  Result := True;
end;

procedure Stage1Finish;
begin
  if GHeadRoot <> '' then
    RemovePrivateTempDir(GHeadRoot);
  GHeadRoot := '';
end;

function Stage1SetFileText(const ChildOut, RelPath, AbsPath, SemJson, GlJson: string): string;
var
  D: TJSONData;
  Arr: TJSONArray;
  O, St, Ex: TJSONObject;
  i, n: Integer;
  F, Sev, Line: string;
begin
  Result := ChildOut;
  if (Result <> '') and (Result[Length(Result)] <> #10) then
    Result := Result + LineEnding;
  if Trim(SemJson) <> '' then
  begin
    n := 0;
    D := nil;
    try
      try
        D := KpJsonParseUtf8(SemJson);
      except
        D := nil;
      end;
      if (D is TJSONObject) and (TJSONObject(D).Find('results') is TJSONArray) then
      begin
        Arr := TJSONArray(TJSONObject(D).Find('results'));
        for i := 0 to Arr.Count - 1 do
        begin
          if not (Arr.Items[i] is TJSONObject) then
            Continue;
          O := TJSONObject(Arr.Items[i]);
          if KpJsonGetUtf8(O, 'path') <> AbsPath then
            Continue;
          Line := '?';
          if O.Find('start') is TJSONObject then
          begin
            St := TJSONObject(O.Find('start'));
            if St.Find('line') is TJSONNumber then
              Line := IntToStr(St.Find('line').AsInt64);
          end;
          Sev := '';
          if O.Find('extra') is TJSONObject then
          begin
            Ex := TJSONObject(O.Find('extra'));
            Sev := KpJsonGetUtf8(Ex, 'severity');
          end;
          Result := Result + 'semgrep: ' + Sev + ' ' + RelPath + ':' + Line + ' ' +
            KpJsonGetUtf8(O, 'check_id') + LineEnding;
          Inc(n);
        end;
      end;
    finally
      D.Free;
    end;
    if n = 0 then
      Result := Result + 'semgrep: nenhum achado' + LineEnding;
  end;
  if Trim(GlJson) <> '' then
  begin
    n := 0;
    D := nil;
    try
      try
        D := KpJsonParseUtf8(GlJson);
      except
        D := nil;
      end;
      if D is TJSONArray then
        for i := 0 to TJSONArray(D).Count - 1 do
        begin
          if not (TJSONArray(D).Items[i] is TJSONObject) then
            Continue;
          O := TJSONObject(TJSONArray(D).Items[i]);
          F := KpJsonGetUtf8(O, 'File');
          if (F <> RelPath) and (F <> AbsPath) then
            Continue;
          Line := '?';
          if O.Find('StartLine') is TJSONNumber then
            Line := IntToStr(O.Find('StartLine').AsInt64);
          Result := Result + 'gitleaks: ' + KpJsonGetUtf8(O, 'RuleID') + ' ' + RelPath + ':' + Line;
          { --root (--diff-only) has no history: no Commit, no (commit …) }
          if KpJsonGetUtf8(O, 'Commit') <> '' then
            Result := Result + ' (commit ' + Copy(KpJsonGetUtf8(O, 'Commit'), 1, 7) + ')';
          Result := Result + LineEnding;
          Inc(n);
        end;
    finally
      D.Free;
    end;
    if n = 0 then
      Result := Result + 'gitleaks: nenhum achado neste arquivo' + LineEnding;
  end;
end;

{ the private 0600 list of the --set job: absolute paths separated by NUL }
function WriteSetList(const Paths: array of string; out Dir, Path, Err: string): Boolean;
var
  Body: string;
  i: Integer;
begin
  Dir := '';
  Path := '';
  Body := '';
  for i := 0 to High(Paths) do
    Body := Body + Paths[i] + #0;
  Result := MakePrivateTempDir('kp-s1-set', Dir, Err);
  if not Result then
    Exit;
  Path := IncludeTrailingPathDelimiter(Dir) + 'list';
  Result := WritePrivateFileExclusive(Path, Body, Err);
  if not Result then
  begin
    RemovePrivateTempDir(Dir);
    Dir := '';
    Path := '';
  end;
end;

function RunStage1ForFiles(const Argv0, RootDir, BaseRef, S1Root, RemovedWord: string;
  const Files: TChangedFiles; DiffOnly: Boolean; out J: TStage1Join): Boolean;
var
  Paths: array of string;
  Idx: array of Integer;
  Res: TStage1JobResults;
  SetRes: TStage1JobResult;
  ListDir, ListPath, Err, Abs, Root, SetRoot: string;
  i, k, Failed: Integer;
  SetFailed, SetCut: Boolean;
  T0: Int64;
begin
  J := Default(TStage1Join);
  T0 := PhasedElapsedMs;
  Paths := nil;
  Idx := nil;
  Root := S1Root;
  if Root <> '' then
    Root := ExpandFileName(Root);
  for i := 0 to High(Files) do
    if not ChangedFileRemoved(Files[i]) then
    begin
      Inc(J.Total);
      Abs := IncludeTrailingPathDelimiter(Root) + Files[i].Filename;
      if DiffOnly and ((Root = '') or not FileExists(Abs)) then
        Continue;
      SetLength(Paths, Length(Paths) + 1);
      Paths[High(Paths)] := Abs;
      SetLength(Idx, Length(Idx) + 1);
      Idx[High(Idx)] := i;
    end;
  ListDir := '';
  ListPath := '';
  Result := True;
  try
    if Length(Paths) > 0 then
      if not WriteSetList(Paths, ListDir, ListPath, Err) then
      begin
        J.ErrMsg := 'kp-review-phased: lista do kp-code-review --set indisponível: ' + Err;
        Exit(False);
      end;
    try
      ArmTrustedRuffConfig(RootDir, BaseRef);
      ArmTrustedReviewConfig(RootDir, BaseRef);
      SetRoot := '';
      if DiffOnly then
        SetRoot := Root;
      Result := RunStage1PoolWithSet(Argv0, Paths, ListPath, SetRoot,
        Stage1ParallelOf(KpGetenv('KP_REVIEW_PHASED_STAGE1_PARALLEL')), J.CrAbs, Res, SetRes, Failed,
        SetFailed, J.Cut, J.ErrMsg);
    finally
      DisarmTrustedRuffConfig;
      DisarmTrustedReviewConfig;
    end;
  finally
    if ListDir <> '' then
      RemovePrivateTempDir(ListDir);
  end;
  if not Result then
    Exit;
  { a file counts as scanned only when its child and the set job finished }
  SetCut := (Length(Paths) > 0) and (SetRes.State <> sjOk);
  if (Length(Paths) > 0) and not SetCut then
  begin
    J.SemJson := SetRes.SemgrepJson;
    J.Scanner := J.Scanner + 'kp-bin: kp-code-review `' + J.CrAbs + '` (--set)' + LineEnding +
      SetRes.Output + LineEnding;
  end;
  k := 0;
  for i := 0 to High(Files) do
  begin
    if ChangedFileRemoved(Files[i]) then
    begin
      J.Scanner := J.Scanner + '[kp-review-phased: ' + Files[i].Filename + ' removido no ' + RemovedWord +
        ', pulando scanner]' + LineEnding;
      Continue;
    end;
    if (k > High(Idx)) or (Idx[k] <> i) then
    begin
      J.Scanner := J.Scanner + '[kp-review-phased: ' + Files[i].Filename +
        ' ilegível na cabeça do PR, não varrido]' + LineEnding;
      Continue;
    end;
    if SetCut or (Res[k].State <> sjOk) then
    begin
      { cut by the deadline (D5.36-18): unanswered, never a finding }
      J.Scanner := J.Scanner + '[kp-review-phased: ' + Files[i].Filename +
        ' cortado pelo prazo da rodada, não varrido]' + LineEnding;
      SetLength(J.Unans, Length(J.Unans) + 1);
      J.Unans[High(J.Unans)].Stage := 'stage1';
      J.Unans[High(J.Unans)].Target := Files[i].Filename;
      J.Unans[High(J.Unans)].Reason := 'budget_exhausted';
      Inc(k);
      Continue;
    end;
    MergeScannerJson(J.ScanJson, Res[k].ScannerJson);
    J.Scanner := J.Scanner + 'kp-bin: kp-code-review `' + J.CrAbs + '`' + LineEnding;
    SetLength(J.Names, Length(J.Names) + 1);
    SetLength(J.Texts, Length(J.Texts) + 1);
    J.Names[High(J.Names)] := Files[i].Filename;
    J.Texts[High(J.Texts)] := Stage1SetFileText(Res[k].Output, Files[i].Filename, Paths[k], SetRes.SemgrepJson,
      SetRes.GitleaksJson);
    J.Scanner := J.Scanner + Res[k].Output + LineEnding;
    Inc(J.Scanned);
    Inc(k);
  end;
  { the gitleaks of the set job goes into the signals once }
  if not SetCut then
    MergeScannerJson(J.ScanJson, SetRes.ScannerJson);
  if SetCut or (Length(J.Unans) > 0) then
    J.Cut := True;
  GStage1S := (PhasedElapsedMs - T0) div 1000;
  { 5.36 (correction of the 1st real run): the LLM budget counts from the end of stage 1 }
  StartPhasedLlmBudget;
end;

end.
