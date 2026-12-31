unit kpphasedstage2job;

{$mode objfpc}{$H+}

{ 5.45 (keen-platypus#533): one stage-2 batch LLM job (ladder + parse + apply). }

interface

uses
  Classes, SysUtils, kpharnessacp, kpphasedargs, kpphasedprofiles, kpphasedclaims, kpphaseddiff, kpphasedmatrix,
  kpphasedbatch, kpphasedreport, kpphasedladder, kpphasedladderstep, kpphasedapply, kpphasedcall, kpphasedrunstate,
  kpphasedladderasync;

function RunStage2BatchLlmJob(JobLogIx: Integer; const MxRun: TPhasedMatrixRun; const Opt: TPhasedOptions;
  const RootDir, SessPrefix: string; const Profiles: TProfileList; const Names: TStrArr;
  const St: TStage; const Job: TStage2LlmJob; const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  MaxClaims, TimeoutS, MaxTurns: Integer; var Acp: TAcpHelper; var Log: TStringList; var TextErr, Status: string;
  var RunFailed: Boolean; var FileSess: TStrArr; var All: TClaims; var Extras: TPhasedReportExtras;
  var Unanswered: TUnansweredList; var OkCalls, FailCalls, ConsentDenied, FormatErrors, SessSeq: Integer;
  var LogShown, TextFlushed, UsageCalls, SumPrompt, SumCached, SumComp: Integer; DeniedAll: TStringList;
  out PromptFailed: Boolean): Boolean;
function RunStage2BatchLadder(JobLogIx: Integer; const MxRun: TPhasedMatrixRun; const Opt: TPhasedOptions;
  const RootDir, SessPrefix: string; const Profiles: TProfileList; const Names: TStrArr;
  const St: TStage; const Job: TStage2LlmJob; const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  MaxClaims, TimeoutS, MaxTurns: Integer; var Acp: TAcpHelper; var Log: TStringList; var TextErr, Status: string;
  var RunFailed: Boolean; var FileSess: TStrArr; var All: TClaims; var SessSeq, FormatErrors: Integer;
  var LogShown, TextFlushed: Integer; out BatchLabel, FileList, Used, Own, Prompt: string; out Res: TCallResult;
  out LadderOk, PromptFailed: Boolean): Boolean;
function PrepareStage2BatchLadder(JobLogIx: Integer; const MxRun: TPhasedMatrixRun; const Opt: TPhasedOptions;
  const RootDir, SessPrefix: string; const Profiles: TProfileList; const Names: TStrArr;
  const St: TStage; const Job: TStage2LlmJob; const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  MaxClaims, TimeoutS, MaxTurns: Integer; var FileSess: TStrArr; const All: TClaims; var Log: TStringList;
  var TextErr, Status: string; var RunFailed: Boolean; var TextFlushed, LogShown: Integer;
  out BatchLabel, FileList, Own, Prompt, StageModel, SessId: string; out StageNames: TStrArr; out StTimeout, StTurns: Integer;
  out PromptFailed: Boolean): Boolean;
procedure StartStage2BatchLadderAsync(var A: TLadderAsync; JobLogIx, SlotIx: Integer; const St: TStage;
  const Job: TStage2LlmJob; const BatchLabel, Prompt, StageModel, SessId, SessPrefix: string;
  const StageNames: TStrArr; const Profiles: TProfileList; AllowExternal: Boolean; const RootDir: string;
  StTimeout, MaxTurns: Integer; var SessSeq: Integer; Log: TStringList);
procedure FinishStage2BatchLadderAsync(const A: TLadderAsync; out Res: TCallResult; out Used, Own: string;
  out LadderOk: Boolean; var FormatErrors: Integer);
procedure ApplyStage2BatchLadderOutcome(const St: TStage; const Job: TStage2LlmJob; const Diffs: TFileDiffs;
  MaxClaims: Integer; const BatchLabel, FileList, Used: string; LadderOk: Boolean; const Res: TCallResult;
  var FileSess: TStrArr; var All: TClaims; var Extras: TPhasedReportExtras; var Unanswered: TUnansweredList;
  var OkCalls, FailCalls, ConsentDenied: Integer; var Log: TStringList; var LogShown: Integer;
  var UsageCalls, SumPrompt, SumCached, SumComp: Integer; DeniedAll: TStringList; const Own: string);

implementation

procedure Stage2FlushLog(var LogShown: Integer; Log: TStringList);
begin
  if Log = nil then
    Exit;
  while LogShown < Log.Count do
  begin
    Write(StdErr, Log[LogShown] + LineEnding);
    Flush(StdErr);
    Inc(LogShown);
  end;
end;

procedure Stage2Ask(var TextFlushed: Integer; const TextErr: string; var LogShown: Integer; Log: TStringList;
  const What: string);
begin
  if Length(TextErr) > TextFlushed then
  begin
    Write(StdErr, Copy(TextErr, TextFlushed + 1, MaxInt));
    Flush(StdErr);
    TextFlushed := Length(TextErr);
  end;
  Stage2FlushLog(LogShown, Log);
  Write(StdErr, '  … ' + What + LineEnding);
  Flush(StdErr);
end;

procedure Stage2AddTokens(var UsageCalls, SumPrompt, SumCached, SumComp: Integer; DeniedAll: TStringList;
  const R: TCallResult);
begin
  if R.UsageKnown then
  begin
    Inc(UsageCalls);
    Inc(SumPrompt, R.PromptTok);
    Inc(SumCached, R.CachedTok);
    Inc(SumComp, R.CompTok);
  end;
  if (R.Denied <> '') and (DeniedAll <> nil) then
    DeniedAll.Add(R.Denied);
end;

procedure ApplyStage2BatchLadderOutcome(const St: TStage; const Job: TStage2LlmJob; const Diffs: TFileDiffs;
  MaxClaims: Integer; const BatchLabel, FileList, Used: string; LadderOk: Boolean; const Res: TCallResult;
  var FileSess: TStrArr; var All: TClaims; var Extras: TPhasedReportExtras; var Unanswered: TUnansweredList;
  var OkCalls, FailCalls, ConsentDenied: Integer; var Log: TStringList; var LogShown: Integer;
  var UsageCalls, SumPrompt, SumCached, SumComp: Integer; DeniedAll: TStringList; const Own: string);
var
  SubIdx: TBatchFileIdxs;
  Kept, DropFora, BatchClaims, FileExcess: TClaims;
  BatchExcess: TClaims;
  Miss: TStrArr;
  EmptyLoc, fx, kj: Integer;
begin
  SubIdx := Job.SubIdx;
  if LadderOk then
  begin
    Stage2FlushLog(LogShown, Log);
    Stage2AddTokens(UsageCalls, SumPrompt, SumCached, SumComp, DeniedAll, Res);
    if Length(SubIdx) = 1 then
      FileSess[SubIdx[0]] := Own;
    BatchExcess := nil;
    BatchParseStage2Answer(Res.Text, Diffs, SubIdx, MaxClaims, Kept, DropFora, BatchExcess, EmptyLoc);
    Inc(OkCalls);
    { D5.45-6: a claim for a file outside the batch, a claim without Loc and a NO_CLAIMS|<file outside> are
      dropped and counted here; none of them is applied to any file of the batch }
    if Length(DropFora) + EmptyLoc > 0 then
      Log.Add('  - ' + BatchLabel + ': ' + IntToStr(Length(DropFora) + EmptyLoc) +
        ' linha(s) descartada(s) (fora do lote)');
    if Length(BatchExcess) > 0 then
      Log.Add(PerAnswerCapLine(St.Id, FileList, Length(BatchExcess), MaxClaims));
    for fx := 0 to High(SubIdx) do
    begin
      SetLength(BatchClaims, 0);
      for kj := 0 to High(Kept) do
        if ClaimFileOf(Kept[kj].Loc) = Diffs[SubIdx[fx]].Name then
        begin
          SetLength(BatchClaims, Length(BatchClaims) + 1);
          BatchClaims[High(BatchClaims)] := Kept[kj];
        end;
      FileExcess := nil;
      for kj := 0 to High(BatchExcess) do
        if ClaimFileOf(BatchExcess[kj].Loc) = Diffs[SubIdx[fx]].Name then
        begin
          SetLength(FileExcess, Length(FileExcess) + 1);
          FileExcess[High(FileExcess)] := BatchExcess[kj];
        end;
      ApplyStage2Claims(All, Extras, BatchClaims, FileExcess, SubIdx[fx], St.Id, Diffs[SubIdx[fx]].Name, Used);
    end;
    Miss := BatchUnansweredInBatch(Res.Text, Diffs, SubIdx);
    for fx := 0 to High(Miss) do
    begin
      Log.Add('  - ' + BatchLabel + ': ' + Miss[fx] + ' omitido na resposta do lote');
      ApplyAddUnanswered(Unanswered, St.Id, Miss[fx], 'format_error');
      Inc(Extras.Stage2Omitted);  { contract 12: never a failed call; the status reads it (D5.45-33) }
    end;
  end
  else
  begin
    Inc(FailCalls);
    if Res.ConsentDenied then
      Inc(ConsentDenied);
    BatchLadderFailureUnanswered(Unanswered, St.Id, Diffs, SubIdx, Res.Reason);
    Stage2FlushLog(LogShown, Log);
    Stage2AddTokens(UsageCalls, SumPrompt, SumCached, SumComp, DeniedAll, Res);
  end;
end;

function PrepareStage2BatchLadder(JobLogIx: Integer; const MxRun: TPhasedMatrixRun; const Opt: TPhasedOptions;
  const RootDir, SessPrefix: string; const Profiles: TProfileList; const Names: TStrArr;
  const St: TStage; const Job: TStage2LlmJob; const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  MaxClaims, TimeoutS, MaxTurns: Integer; var FileSess: TStrArr; const All: TClaims; var Log: TStringList;
  var TextErr, Status: string; var RunFailed: Boolean; var TextFlushed, LogShown: Integer;
  out BatchLabel, FileList, Own, Prompt, StageModel, SessId: string; out StageNames: TStrArr; out StTimeout, StTurns: Integer;
  out PromptFailed: Boolean): Boolean;
var
  MxNames, MxValues: TStrArr;
  DiffBlock, ScanBlock, PriorBlock, SkillErr: string;
  SubIdx: TBatchFileIdxs;
begin
  Result := True;
  PromptFailed := False;
  Prompt := '';
  FileList := '';
  Own := '';
  SubIdx := Job.SubIdx;
  if JobLogIx > 0 then
    GPhasedLlmJob := JobLogIx;
  ResolveStage(St, Names, Opt.Model, TimeoutS, MaxTurns, StageNames, StageModel, StTimeout, StTurns);
  BatchPromptFields(Job.BatchNo, Diffs, ScanNames, ScanTexts, SubIdx, All, FileList, DiffBlock, ScanBlock, PriorBlock);
  BatchLabel := BatchCallLabel(St.Id, Job.BatchNo, Job.BatchCount, Diffs, SubIdx);
  Stage2Ask(TextFlushed, TextErr, LogShown, Log, BatchLabel);
  MatrixBatchPerFilePromptKeys(MxRun, FileList, DiffBlock, ScanBlock, PriorBlock, MaxClaims, MxNames, MxValues);
  if not PromptForStage(St, FileList, MxNames, MxValues, Prompt, SkillErr) then
  begin
    TextErr := TextErr + 'kp-review-phased: ' + SkillErr + LineEnding;
    Log.Add('  - ' + BatchLabel + ': ' + SkillErr);
    Status := 'error';
    RunFailed := True;
    PromptFailed := True;
    Exit(False);
  end;
  SessId := '';
  if Length(SubIdx) = 1 then
    SessId := FileSess[SubIdx[0]];
end;

procedure StartStage2BatchLadderAsync(var A: TLadderAsync; JobLogIx, SlotIx: Integer; const St: TStage;
  const Job: TStage2LlmJob; const BatchLabel, Prompt, StageModel, SessId, SessPrefix: string;
  const StageNames: TStrArr; const Profiles: TProfileList; AllowExternal: Boolean; const RootDir: string;
  StTimeout, MaxTurns: Integer; var SessSeq: Integer; Log: TStringList);
begin
  GPhasedStageTools := St.Tools;
  GCallFileCount := Length(Job.SubIdx);
  LadderAsyncStart(A, JobLogIx, SlotIx, BatchLabel, StageNames, Profiles, nil, AllowExternal, RootDir, Prompt,
    StageModel, St.Effort, St.ExecProfile, St.Session, SessId, '', SessPrefix, StTimeout, MaxTurns, Log,
    lakClaims, SessSeq);
end;

procedure FinishStage2BatchLadderAsync(const A: TLadderAsync; out Res: TCallResult; out Used, Own: string;
  out LadderOk: Boolean; var FormatErrors: Integer);
begin
  LadderOk := A.Succeeded;
  Res := A.Res;
  Used := A.UsedProfile;
  Own := A.OwnSess;
  Inc(FormatErrors, A.FormatErrors);
end;

function RunStage2BatchLadder(JobLogIx: Integer; const MxRun: TPhasedMatrixRun; const Opt: TPhasedOptions;
  const RootDir, SessPrefix: string; const Profiles: TProfileList; const Names: TStrArr;
  const St: TStage; const Job: TStage2LlmJob; const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  MaxClaims, TimeoutS, MaxTurns: Integer; var Acp: TAcpHelper; var Log: TStringList; var TextErr, Status: string;
  var RunFailed: Boolean; var FileSess: TStrArr; var All: TClaims; var SessSeq, FormatErrors: Integer;
  var LogShown, TextFlushed: Integer; out BatchLabel, FileList, Used, Own, Prompt: string; out Res: TCallResult;
  out LadderOk, PromptFailed: Boolean): Boolean;
var
  StageNames: TStrArr;
  StageModel, SessId: string;
  StTimeout, StTurns: Integer;
begin
  Result := True;
  LadderOk := False;
  if not PrepareStage2BatchLadder(JobLogIx, MxRun, Opt, RootDir, SessPrefix, Profiles, Names, St, Job, Diffs,
    ScanNames, ScanTexts, MaxClaims, TimeoutS, MaxTurns, FileSess, All, Log, TextErr, Status, RunFailed,
    TextFlushed, LogShown, BatchLabel, FileList, Own, Prompt, StageModel, SessId, StageNames, StTimeout,
    StTurns, PromptFailed) then
    Exit(False);
  GPhasedStageTools := St.Tools;
  GCallFileCount := Length(Job.SubIdx);
  Used := '';
  LadderOk := RunLadder(BatchLabel, StageNames, Profiles, Acp, Opt.AllowExternal, RootDir, Prompt, StageModel,
    St.Effort, St.ExecProfile, St.Session, SessId, '', SessPrefix, StTimeout, StTurns, SessSeq, Log, Res, Used,
    Own, laClaims, FormatErrors);
end;

function RunStage2BatchLlmJob(JobLogIx: Integer; const MxRun: TPhasedMatrixRun; const Opt: TPhasedOptions;
  const RootDir, SessPrefix: string; const Profiles: TProfileList; const Names: TStrArr;
  const St: TStage; const Job: TStage2LlmJob; const Diffs: TFileDiffs; const ScanNames, ScanTexts: TStrArr;
  MaxClaims, TimeoutS, MaxTurns: Integer; var Acp: TAcpHelper; var Log: TStringList; var TextErr, Status: string;
  var RunFailed: Boolean; var FileSess: TStrArr; var All: TClaims; var Extras: TPhasedReportExtras;
  var Unanswered: TUnansweredList; var OkCalls, FailCalls, ConsentDenied, FormatErrors, SessSeq: Integer;
  var LogShown, TextFlushed, UsageCalls, SumPrompt, SumCached, SumComp: Integer; DeniedAll: TStringList;
  out PromptFailed: Boolean): Boolean;
var
  BatchLabel, FileList, Used, Own, Prompt: string;
  Res: TCallResult;
  LadderOk: Boolean;
begin
  if not RunStage2BatchLadder(JobLogIx, MxRun, Opt, RootDir, SessPrefix, Profiles, Names, St, Job, Diffs,
    ScanNames, ScanTexts, MaxClaims, TimeoutS, MaxTurns, Acp, Log, TextErr, Status, RunFailed, FileSess, All,
    SessSeq, FormatErrors, LogShown, TextFlushed, BatchLabel, FileList, Used, Own, Prompt, Res, LadderOk,
    PromptFailed) then
    Exit(False);
  ApplyStage2BatchLadderOutcome(St, Job, Diffs, MaxClaims, BatchLabel, FileList, Used, LadderOk, Res, FileSess, All,
    Extras, Unanswered, OkCalls, FailCalls, ConsentDenied, Log, LogShown, UsageCalls, SumPrompt, SumCached, SumComp,
    DeniedAll, Own);
  Result := not RunFailed;
end;

end.