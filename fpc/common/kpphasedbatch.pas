unit kpphasedbatch;

{$mode objfpc}{$H+}

{ 5.45 (keen-platypus#533): batching stage-2 file lists by diff order and byte/file ceilings. }

interface

uses
  SysUtils, kpphasedclaims, kpphaseddiff, kpphasedmatrix, kpphasedrunstate;

type
  TBatchPlan = record
    FileIdx: array of Integer; { indices into Diffs, in diff order within the batch }
  end;
  TBatches = array of TBatchPlan;
  TBatchFileIdxs = array of Integer;

  TStage2LlmJob = record
    BatchIx: Integer;
    StageIx: Integer;
    BatchNo: Integer;
    BatchCount: Integer;
    LoteIdx: TBatchFileIdxs; { full batch file list; SubIdx is recomputed at dispatch (D5.45-8) }
    SubIdx: TBatchFileIdxs;
  end;

  TStage2LlmJobs = array of TStage2LlmJob;

function IsSkippedIdx(const Skipped: TSkippedFiles; Idx: Integer): Boolean;
function PlanBatches(const Diffs: TFileDiffs; const Skipped: TSkippedFiles; MaxBytes, MaxFiles: Integer): TBatches;
function BatchFileBytes(const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr; Idx: Integer): Integer;
function PlanBatchesWithScanner(const Diffs: TFileDiffs; const Skipped: TSkippedFiles;
  const ScanNames, ScanTexts: TStrArr; MaxBytes, MaxFiles: Integer): TBatches;
function StagesUseBatch(const Stages: TStageList): Boolean;
function StagesAllPerFileBatched(const Stages: TStageList): Boolean;
procedure BatchStageLimits(const Stages: TStageList; out MaxBytes, MaxFiles: Integer);
function BatchLoteNonce(BatchNo: Integer; const Diffs: TFileDiffs; const FileIdx: array of Integer): string;
function BatchFileHeader(MultiFile: Boolean; const Nonce, FileName: string): string;
procedure BatchPromptFields(BatchNo: Integer; const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  const FileIdx: array of Integer; const All: TClaims; out FileList, DiffBlock, ScanBlock, PriorBlock: string);
function BatchFenceInputs(const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  const FileIdx: array of Integer; const All: TClaims): TStrArr;
function BatchFileAnswered(const Answer: string; const FileName: string; MultiFile: Boolean): Boolean;
function BatchUnansweredInBatch(const Answer: string; const Diffs: TFileDiffs;
  const FileIdx: array of Integer): TStrArr;
function BatchCallLabel(const StageId: string; BatchNo, BatchCount: Integer;
  const Diffs: TFileDiffs; const FileIdx: array of Integer): string;
function BatchIdxAllowed(const FileIdx: array of Integer; Idx: Integer): Boolean;
function BatchClaimInLote(const Loc: string; const Diffs: TFileDiffs; const FileIdx: array of Integer): Boolean;
function BatchFilesForStage(const St: TStage; const Diffs: TFileDiffs; const All: TClaims;
  const FileIdx: TBatchFileIdxs): TBatchFileIdxs;
function PlanStage2LlmJobs(const Stages: TStageList; const Diffs: TFileDiffs; const All: TClaims;
  const Batches: TBatches): TStage2LlmJobs;
function Stage2LlmJobReady(const Jobs: TStage2LlmJobs; JobIx: Integer; const Done: array of Boolean): Boolean;
function Stage2PickDispatchJob(const Jobs: TStage2LlmJobs; const Skip: array of Boolean;
  const PriorComplete: array of Boolean; BatchCount: Integer; const BatchInFlight: array of Boolean): Integer;
function Stage2SimulateJobDispatchPeak(const Jobs: TStage2LlmJobs; Limit: Integer): Integer;
procedure BatchParseStage2Answer(const Answer: string; const Diffs: TFileDiffs; const FileIdx: TBatchFileIdxs;
  MaxClaims: Integer; out Kept, DroppedFora: TClaims; var Excess: TClaims; out DroppedEmptyLoc: Integer);
procedure BatchLadderFailureUnanswered(var U: TUnansweredList; const StageId: string;
  const Diffs: TFileDiffs; const FileIdx: TBatchFileIdxs; const Reason: string);

implementation

uses
  Classes, kpphasedapply;

function IsSkippedIdx(const Skipped: TSkippedFiles; Idx: Integer): Boolean;
var
  i: Integer;
begin
  for i := 0 to High(Skipped) do
    if Skipped[i].Idx = Idx then
      Exit(True);
  Result := False;
end;

procedure DropTrailingEmpty(var B: TBatches);
begin
  while (Length(B) > 0) and (Length(B[High(B)].FileIdx) = 0) do
    SetLength(B, Length(B) - 1);
end;

procedure AppendFile(var B: TBatches; var Open: Integer; var OpenSum: Integer; Idx, Bytes, MaxBytes, MaxFiles: Integer);
var
  k: Integer;
begin
  if (Open < 0) or (Length(B[Open].FileIdx) >= MaxFiles) or (OpenSum + Bytes > MaxBytes) then
  begin
    DropTrailingEmpty(B);
    Open := Length(B);
    SetLength(B, Open + 1);
    B[Open].FileIdx := nil;
    OpenSum := 0;
  end;
  k := Length(B[Open].FileIdx);
  SetLength(B[Open].FileIdx, k + 1);
  B[Open].FileIdx[k] := Idx;
  OpenSum := OpenSum + Bytes;
end;

function FileBytes(const Diffs: TFileDiffs; const ByteSizes: array of Integer; Idx: Integer): Integer;
begin
  if (Length(ByteSizes) > 0) and (Length(ByteSizes) > Idx) then
    Result := ByteSizes[Idx]
  else
    Result := Length(Diffs[Idx].Text);
end;

function PlanBatchesSized(const Diffs: TFileDiffs; const Skipped: TSkippedFiles;
  const ByteSizes: array of Integer; MaxBytes, MaxFiles: Integer): TBatches;
var
  i, Need, Open, OpenSum: Integer;
begin
  Result := nil;
  if MaxFiles < 1 then
    MaxFiles := 1;
  if MaxBytes < 1 then
    MaxBytes := 1;
  Open := -1;
  OpenSum := 0;
  for i := 0 to High(Diffs) do
  begin
    if IsSkippedIdx(Skipped, i) then
      Continue;
    Need := FileBytes(Diffs, ByteSizes, i);
    if Need > MaxBytes then
    begin
      DropTrailingEmpty(Result);
      Open := -1;
      OpenSum := 0;
      AppendFile(Result, Open, OpenSum, i, Need, MaxBytes, MaxFiles);
      DropTrailingEmpty(Result);
      Open := -1;
      OpenSum := 0;
      Continue;
    end;
    AppendFile(Result, Open, OpenSum, i, Need, MaxBytes, MaxFiles);
  end;
  DropTrailingEmpty(Result);
end;

function PlanBatches(const Diffs: TFileDiffs; const Skipped: TSkippedFiles; MaxBytes, MaxFiles: Integer): TBatches;
var
  Sizes: array of Integer;
begin
  SetLength(Sizes, 0);
  Result := PlanBatchesSized(Diffs, Skipped, Sizes, MaxBytes, MaxFiles);
end;

function ScannerTextFor(const ScanNames, ScanTexts: TStrArr; const Name: string): string;
var
  k: Integer;
begin
  for k := 0 to High(ScanNames) do
    if ScanNames[k] = Name then
      Exit(ScanTexts[k]);
  Result := '(sem evidência do scanner determinístico para este arquivo)';
end;

function BatchFileBytes(const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr; Idx: Integer): Integer;
begin
  Result := Length(Diffs[Idx].Text) + Length(ScannerTextFor(ScanNames, ScanTexts, Diffs[Idx].Name));
end;

function PlanBatchesWithScanner(const Diffs: TFileDiffs; const Skipped: TSkippedFiles;
  const ScanNames, ScanTexts: TStrArr; MaxBytes, MaxFiles: Integer): TBatches;
var
  Sizes: array of Integer;
  i: Integer;
begin
  SetLength(Sizes, Length(Diffs));
  for i := 0 to High(Diffs) do
    Sizes[i] := BatchFileBytes(Diffs, ScanNames, ScanTexts, i);
  Result := PlanBatchesSized(Diffs, Skipped, Sizes, MaxBytes, MaxFiles);
end;

function StagesUseBatch(const Stages: TStageList): Boolean;
var
  i: Integer;
begin
  for i := 0 to High(Stages) do
    if (Stages[i].Scope = 'per_file') and (Stages[i].BatchMaxFiles > 0) then
      Exit(True);
  Result := False;
end;

function StagesAllPerFileBatched(const Stages: TStageList): Boolean;
var
  i: Integer;
  Saw: Boolean;
begin
  Saw := False;
  for i := 0 to High(Stages) do
  begin
    if Stages[i].Scope <> 'per_file' then
      Continue;
    Saw := True;
    if Stages[i].BatchMaxFiles < 1 then
      Exit(False);
  end;
  Result := Saw;
end;

procedure BatchStageLimits(const Stages: TStageList; out MaxBytes, MaxFiles: Integer);
var
  i: Integer;
begin
  MaxBytes := 0;
  MaxFiles := 0;
  for i := 0 to High(Stages) do
    if (Stages[i].Scope = 'per_file') and (Stages[i].BatchMaxFiles > 0) then
    begin
      MaxBytes := Stages[i].BatchMaxBytes;
      MaxFiles := Stages[i].BatchMaxFiles;
      Exit;
    end;
end;

function BatchLoteNonce(BatchNo: Integer; const Diffs: TFileDiffs; const FileIdx: array of Integer): string;
const
  FNV_OFFSET: QWord = 14695981039346656037;
  FNV_PRIME: QWord = 1099511628211;
var
  k, i: Integer;
  H: QWord;
  S: string;
begin
  H := FNV_OFFSET xor QWord(Word(BatchNo and $FFFF));
  for k := 0 to High(FileIdx) do
  begin
    S := Diffs[FileIdx[k]].Name;
    for i := 1 to Length(S) do
      H := (H xor Ord(S[i])) * FNV_PRIME;
  end;
  Result := LowerCase(IntToHex(LongWord(H), 8));
end;

function BatchFileHeader(MultiFile: Boolean; const Nonce, FileName: string): string;
begin
  if MultiFile then
    Result := '### [' + Nonce + '] ' + FileName
  else
    Result := '### ' + FileName;
end;

procedure BatchPromptFields(BatchNo: Integer; const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  const FileIdx: array of Integer; const All: TClaims; out FileList, DiffBlock, ScanBlock, PriorBlock: string);
var
  k: Integer;
  Multi: Boolean;
  Nonce, Hdr: string;
begin
  Multi := Length(FileIdx) > 1;
  if Multi then
    Nonce := BatchLoteNonce(BatchNo, Diffs, FileIdx)
  else
    Nonce := '';
  FileList := '';
  DiffBlock := '';
  ScanBlock := '';
  PriorBlock := '';
  for k := 0 to High(FileIdx) do
  begin
    if k > 0 then
      FileList := FileList + ', ';
    FileList := FileList + Diffs[FileIdx[k]].Name;
    Hdr := BatchFileHeader(Multi, Nonce, Diffs[FileIdx[k]].Name);
    DiffBlock := DiffBlock + Hdr + LineEnding + Diffs[FileIdx[k]].Text;
    if k < High(FileIdx) then
      DiffBlock := DiffBlock + LineEnding;
    ScanBlock := ScanBlock + Hdr + LineEnding +
      ScannerTextFor(ScanNames, ScanTexts, Diffs[FileIdx[k]].Name);
    if k < High(FileIdx) then
      ScanBlock := ScanBlock + LineEnding;
    PriorBlock := PriorBlock + Hdr + LineEnding + PriorClaimsText(All, FileIdx[k]);
    if k < High(FileIdx) then
      PriorBlock := PriorBlock + LineEnding;
  end;
end;

function BatchFenceInputs(const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  const FileIdx: array of Integer; const All: TClaims): TStrArr;
var
  FileList, DiffBlock, ScanBlock, PriorBlock: string;
begin
  BatchPromptFields(1, Diffs, ScanNames, ScanTexts, FileIdx, All, FileList, DiffBlock, ScanBlock, PriorBlock);
  SetLength(Result, 4);
  Result[0] := FileList;
  Result[1] := DiffBlock;
  Result[2] := ScanBlock;
  Result[3] := PriorBlock;
end;

function BatchFileAnswered(const Answer: string; const FileName: string; MultiFile: Boolean): Boolean;
var
  SL: TStringList;
  i: Integer;
  Tagged: string;
  Claims: TClaims;
  Drop, j: Integer;
  Excess: TClaims;
begin
  if not MultiFile then
  begin
    if AnswerSaysNoClaims(Answer) then
      Exit(True);
    Claims := ParseClaimsCapped(Answer, 0, Drop, Excess);
    Exit(Length(Claims) > 0);
  end;
  SL := TStringList.Create;
  try
    SL.Text := Answer;
    for i := 0 to SL.Count - 1 do
      if ParseNoClaimsFileLine(SL[i], Tagged) and (Tagged = FileName) then
        Exit(True);
  finally
    SL.Free;
  end;
  Claims := ParseClaimsCapped(Answer, 0, Drop, Excess);
  for j := 0 to High(Claims) do
    if ClaimFileOf(Claims[j].Loc) = FileName then
      Exit(True);
  Result := False;
end;

function BatchUnansweredInBatch(const Answer: string; const Diffs: TFileDiffs;
  const FileIdx: array of Integer): TStrArr;
var
  k: Integer;
  Multi: Boolean;
begin
  Multi := Length(FileIdx) > 1;
  SetLength(Result, 0);
  for k := 0 to High(FileIdx) do
    if not BatchFileAnswered(Answer, Diffs[FileIdx[k]].Name, Multi) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Diffs[FileIdx[k]].Name;
    end;
end;

function BatchCallLabel(const StageId: string; BatchNo, BatchCount: Integer;
  const Diffs: TFileDiffs; const FileIdx: array of Integer): string;
begin
  if Length(FileIdx) = 1 then
    Exit(StageId + ' ' + Diffs[FileIdx[0]].Name);
  Result := StageId + ' lote ' + IntToStr(BatchNo) + '/' + IntToStr(BatchCount) + ' ' +
    Diffs[FileIdx[0]].Name + ' (+' + IntToStr(Length(FileIdx) - 1) + ')';
end;

function BatchNameInLote(const Path: string; const Diffs: TFileDiffs; const FileIdx: array of Integer): Boolean;
var
  k: Integer;
begin
  for k := 0 to High(FileIdx) do
    if Diffs[FileIdx[k]].Name = Path then
      Exit(True);
  Result := False;
end;

function BatchIdxAllowed(const FileIdx: array of Integer; Idx: Integer): Boolean;
var
  k: Integer;
begin
  for k := 0 to High(FileIdx) do
    if FileIdx[k] = Idx then
      Exit(True);
  Result := False;
end;

function BatchClaimInLote(const Loc: string; const Diffs: TFileDiffs; const FileIdx: array of Integer): Boolean;
var
  F: string;
  k: Integer;
begin
  F := ClaimFileOf(Loc);
  if F = '' then
    Exit(False);
  for k := 0 to High(Diffs) do
    if BatchIdxAllowed(FileIdx, k) and (Diffs[k].Name = F) then
      Exit(True);
  Result := False;
end;

function BatchFilesForStage(const St: TStage; const Diffs: TFileDiffs; const All: TClaims;
  const FileIdx: TBatchFileIdxs): TBatchFileIdxs;
var
  k: Integer;
  NoClaim: TClaim;
begin
  NoClaim.Text := '';
  SetLength(Result, 0);
  for k := 0 to High(FileIdx) do
    if StageApplies(St, Diffs[FileIdx[k]].Name, CountClaimsFor(All, FileIdx[k]), NoClaim, False) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := FileIdx[k];
    end;
end;

function PlanStage2LlmJobs(const Stages: TStageList; const Diffs: TFileDiffs; const All: TClaims;
  const Batches: TBatches): TStage2LlmJobs;
var
  bx, sx, k: Integer;
  SubIdx: TBatchFileIdxs;
begin
  SetLength(Result, 0);
  for bx := 0 to High(Batches) do
    for sx := 0 to High(Stages) do
    begin
      if Stages[sx].Scope <> 'per_file' then
        Continue;
      if Stages[sx].BatchMaxFiles < 1 then
        Continue;
      SubIdx := BatchFilesForStage(Stages[sx], Diffs, All, Batches[bx].FileIdx);
      k := Length(Result);
      SetLength(Result, k + 1);
      Result[k].BatchIx := bx;
      Result[k].StageIx := sx;
      Result[k].BatchNo := bx + 1;
      Result[k].BatchCount := Length(Batches);
      Result[k].LoteIdx := Batches[bx].FileIdx;
      Result[k].SubIdx := SubIdx;
    end;
end;

function Stage2LlmJobReady(const Jobs: TStage2LlmJobs; JobIx: Integer; const Done: array of Boolean): Boolean;
var
  j: Integer;
begin
  if (JobIx < 0) or (JobIx > High(Jobs)) then
    Exit(False);
  for j := 0 to High(Jobs) do
  begin
    if j = JobIx then
      Continue;
    if (Jobs[j].BatchIx = Jobs[JobIx].BatchIx) and (Jobs[j].StageIx < Jobs[JobIx].StageIx) and
      ((j > High(Done)) or not Done[j]) then
      Exit(False);
  end;
  Result := True;
end;

function Stage2PickDispatchJob(const Jobs: TStage2LlmJobs; const Skip: array of Boolean;
  const PriorComplete: array of Boolean; BatchCount: Integer; const BatchInFlight: array of Boolean): Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to High(Jobs) do
  begin
    if (i <= High(Skip)) and Skip[i] then
      Continue;
    if not Stage2LlmJobReady(Jobs, i, PriorComplete) then
      Continue;
    if (Jobs[i].BatchIx < BatchCount) and (Jobs[i].BatchIx <= High(BatchInFlight)) and
      BatchInFlight[Jobs[i].BatchIx] then
      Continue;
    Result := i;
    Exit;
  end;
end;

function Stage2SimulateJobDispatchPeak(const Jobs: TStage2LlmJobs; Limit: Integer): Integer;
var
  Done: array of Boolean;
  BatchInFlight: array of Boolean;
  InFlightJob: array of Integer;
  BatchCount, Running, Peak, Pick, i, j, MinIx, Slot: Integer;
  AllDone: Boolean;
begin
  Result := 0;
  if Length(Jobs) = 0 then
    Exit;
  if Limit < 1 then
    Limit := 1;
  BatchCount := Jobs[0].BatchCount;
  for i := 0 to High(Jobs) do
    if Jobs[i].BatchCount > BatchCount then
      BatchCount := Jobs[i].BatchCount;
  if BatchCount < 1 then
    BatchCount := 1;
  SetLength(Done, Length(Jobs));
  SetLength(BatchInFlight, BatchCount);
  SetLength(InFlightJob, Limit);
  for i := 0 to High(InFlightJob) do
    InFlightJob[i] := -1;
  Peak := 0;
  repeat
    AllDone := True;
    for i := 0 to High(Jobs) do
      if not Done[i] then
      begin
        AllDone := False;
        Break;
      end;
    if AllDone then
      Break;
    Running := 0;
    for i := 0 to High(InFlightJob) do
      if InFlightJob[i] >= 0 then
        Inc(Running);
    Pick := Stage2PickDispatchJob(Jobs, Done, Done, BatchCount, BatchInFlight);
    if (Pick >= 0) and (Running < Limit) then
    begin
      for Slot := 0 to High(InFlightJob) do
        if InFlightJob[Slot] < 0 then
        begin
          InFlightJob[Slot] := Pick;
          if Jobs[Pick].BatchIx <= High(BatchInFlight) then
            BatchInFlight[Jobs[Pick].BatchIx] := True;
          Inc(Running);
          if Running > Peak then
            Peak := Running;
          Break;
        end;
    end
    else if Running > 0 then
    begin
      MinIx := Length(Jobs);
      Slot := -1;
      for j := 0 to High(InFlightJob) do
        if (InFlightJob[j] >= 0) and (InFlightJob[j] < MinIx) then
        begin
          MinIx := InFlightJob[j];
          Slot := j;
        end;
      if Slot >= 0 then
      begin
        Done[MinIx] := True;
        if Jobs[MinIx].BatchIx <= High(BatchInFlight) then
          BatchInFlight[Jobs[MinIx].BatchIx] := False;
        InFlightJob[Slot] := -1;
      end;
    end
    else
      Break;
  until False;
  Result := Peak;
end;

procedure BatchParseStage2Answer(const Answer: string; const Diffs: TFileDiffs; const FileIdx: TBatchFileIdxs;
  MaxClaims: Integer; out Kept, DroppedFora: TClaims; var Excess: TClaims; out DroppedEmptyLoc: Integer);
var
  Parsed, OutLote: TClaims;
  Drop, j: Integer;
  F: string;
  SL: TStringList;
  i: Integer;
  Tagged: string;
begin
  Kept := nil;
  DroppedFora := nil;
  DroppedEmptyLoc := 0;
  Parsed := ParseClaimsCapped(Answer, MaxClaims, Drop, Excess);
  { D5.45-6: a CLAIM| line without a valid Loc (file:line) is dropped like one outside the batch }
  DroppedEmptyLoc := Drop;
  for j := 0 to High(Parsed) do
  begin
    F := ClaimFileOf(Parsed[j].Loc);
    if F = '' then
      Inc(DroppedEmptyLoc)
    else if BatchClaimInLote(Parsed[j].Loc, Diffs, FileIdx) then
    begin
      SetLength(Kept, Length(Kept) + 1);
      Kept[High(Kept)] := Parsed[j];
    end
    else
    begin
      SetLength(DroppedFora, Length(DroppedFora) + 1);
      DroppedFora[High(DroppedFora)] := Parsed[j];
    end;
  end;
  SL := TStringList.Create;
  try
    SL.Text := Answer;
    for i := 0 to SL.Count - 1 do
      if ParseNoClaimsFileLine(SL[i], Tagged) and (not BatchNameInLote(Tagged, Diffs, FileIdx)) then
      begin
        SetLength(OutLote, 1);
        OutLote[0].Loc := '';
        OutLote[0].Text := SL[i];
        SetLength(DroppedFora, Length(DroppedFora) + 1);
        DroppedFora[High(DroppedFora)] := OutLote[0];
      end;
  finally
    SL.Free;
  end;
end;

procedure BatchLadderFailureUnanswered(var U: TUnansweredList; const StageId: string;
  const Diffs: TFileDiffs; const FileIdx: TBatchFileIdxs; const Reason: string);
var
  fx: Integer;
begin
  for fx := 0 to High(FileIdx) do
    ApplyAddUnanswered(U, StageId, Diffs[FileIdx[fx]].Name, Reason);
end;

end.