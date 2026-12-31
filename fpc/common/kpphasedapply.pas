unit kpphasedapply;

{$mode objfpc}{$H+}

{ 5.45 (keen-platypus#533): apply stage-2/stage-3 results into All, Verdicts, Extras, Unanswered.
  Serial path (P=1) and the future pool coordinator share these functions. }

interface

uses
  Classes, SysUtils, kpphasedclaims, kpphasedprofiles, kpphaseddiff, kpphasedreport, kpphasedoutcome,
  kpphasedrunstate, kpphasedusage;

const
  PhasedVerdictNoAnswer = 'sem veredito';

procedure ApplyAddUnanswered(var U: TUnansweredList; const Stage, Target, Reason: string);
procedure ApplyAddOpinion(var Extras: TPhasedReportExtras; const Profiles: TProfileList;
  Idx: Integer; const Stage, Prof, Kind, Note: string; const M: TCallModel);
procedure ApplyAddClaimQ(var Extras: TPhasedReportExtras; Idx: Integer; Answered: Boolean; const Why: string);
function ApplyOpinionHead(const O: TOpinion): string;
procedure ApplyStage2Claims(var All: TClaims; var Extras: TPhasedReportExtras; const Claims: TClaims;
  var Excess: TClaims; FileIdx: Integer; const StageId, FileName, UsedProfile: string);
procedure ApplySortClaimsBySeverity(var All: TClaims);
procedure ApplyMarkClaimsOutOfDiff(var All: TClaims; const Diffs: TFileDiffs; out InDiffCount, OutDiffCount: Integer);
procedure ApplyStage3VerdictOk(var Extras: TPhasedReportExtras; const Profiles: TProfileList;
  var Verdicts: array of TVerdict; var VerdictProf, VerdictStage, ClaimHist: TStrArr; ClaimIdx: Integer;
  const Claim: TClaim; const StageId, UsedProfile, Scanner, SentPrompt: string; const Diffs: TFileDiffs;
  DiffOnly: Boolean; const RawText: string; const CallModel: TCallModel);
procedure ApplyStage3VerdictFail(var Extras: TPhasedReportExtras; const Profiles: TProfileList;
  var Verdicts: array of TVerdict; var VerdictProf, VerdictStage, ClaimHist: TStrArr;
  var Unanswered: TUnansweredList; ClaimIdx: Integer; const StageId, ErrMsg, Reason: string;
  const CallProfile: string; const CallModel: TCallModel; CallMade: Boolean);

implementation

uses
  kpphasedsyntaxcheck, kpphasedcheck, kpphasedreportcomment;

procedure ApplyAddUnanswered(var U: TUnansweredList; const Stage, Target, Reason: string);
var
  k: Integer;
begin
  k := Length(U);
  SetLength(U, k + 1);
  U[k].Stage := Stage;
  U[k].Target := Target;
  U[k].Reason := Reason;
  if U[k].Reason = '' then
    U[k].Reason := 'harness_error';
end;

procedure ApplyAddOpinion(var Extras: TPhasedReportExtras; const Profiles: TProfileList;
  Idx: Integer; const Stage, Prof, Kind, Note: string; const M: TCallModel);
var
  k: Integer;
  P: string;
begin
  if Idx > High(Extras.Opinions) then
    SetLength(Extras.Opinions, Idx + 1);
  k := Length(Extras.Opinions[Idx]);
  SetLength(Extras.Opinions[Idx], k + 1);
  Extras.Opinions[Idx][k].Stage := Stage;
  P := Prof;
  if (P = '(ativo)') and (ActiveProfileName(Profiles) <> '') then
    P := ActiveProfileName(Profiles);
  Extras.Opinions[Idx][k].Profile := P;
  Extras.Opinions[Idx][k].Kind := Kind;
  Extras.Opinions[Idx][k].Note := Copy(Note, 1, 8192);
  Extras.Opinions[Idx][k].Model := M;
end;

procedure ApplyAddClaimQ(var Extras: TPhasedReportExtras; Idx: Integer; Answered: Boolean; const Why: string);
var
  k: Integer;
begin
  if Idx > High(Extras.ClaimQs) then
    SetLength(Extras.ClaimQs, Idx + 1);
  k := Length(Extras.ClaimQs[Idx]);
  SetLength(Extras.ClaimQs[Idx], k + 1);
  Extras.ClaimQs[Idx][k].Applied := True;
  Extras.ClaimQs[Idx][k].Answered := Answered;
  Extras.ClaimQs[Idx][k].Reason := Why;
end;

function ApplyOpinionHead(const O: TOpinion): string;
var
  P: string;
begin
  P := O.Profile;
  if P = '' then
    P := 'sem perfil';
  Result := O.Stage + ' (' + P + '; ' + PhasedModelText(O.Model.ModelSource, O.Model.ModelAlias,
    O.Model.ProxyJoin, O.Model.ModelsResponded) + ')';
end;

procedure ApplyStage2Claims(var All: TClaims; var Extras: TPhasedReportExtras; const Claims: TClaims;
  var Excess: TClaims; FileIdx: Integer; const StageId, FileName, UsedProfile: string);
var
  j: Integer;
begin
  for j := 0 to High(Excess) do
  begin
    Excess[j].FileIdx := FileIdx;
    Excess[j].Stage := StageId;
    Excess[j].Profile := UsedProfile;
  end;
  if Length(Excess) > 0 then
    AddPerAnswerCapped(Extras.Capped, Excess, StageId, FileName);
  for j := 0 to High(Claims) do
  begin
    Claims[j].FileIdx := FileIdx;
    Claims[j].Stage := StageId;
    Claims[j].Profile := UsedProfile;
    if not HasClaim(All, Claims[j]) then
    begin
      SetLength(All, Length(All) + 1);
      All[High(All)] := Claims[j];
    end;
  end;
end;

procedure ApplySortClaimsBySeverity(var All: TClaims);
var
  i, j: Integer;
  Swap: TClaim;
begin
  for i := 1 to High(All) do
  begin
    Swap := All[i];
    j := i - 1;
    while (j >= 0) and (SeverityRank(All[j].Severity) < SeverityRank(Swap.Severity)) do
    begin
      All[j + 1] := All[j];
      Dec(j);
    end;
    All[j + 1] := Swap;
  end;
end;

procedure ApplyMarkClaimsOutOfDiff(var All: TClaims; const Diffs: TFileDiffs; out InDiffCount, OutDiffCount: Integer);
var
  ci: Integer;
begin
  InDiffCount := 0;
  OutDiffCount := 0;
  for ci := 0 to High(All) do
  begin
    All[ci].OutOfDiff := ClaimIsOutOfDiff(All[ci].Loc, All[ci].FileIdx, Diffs);
    if All[ci].OutOfDiff then
      Inc(OutDiffCount)
    else
      Inc(InDiffCount);
  end;
end;

procedure ApplyStage3VerdictOk(var Extras: TPhasedReportExtras; const Profiles: TProfileList;
  var Verdicts: array of TVerdict; var VerdictProf, VerdictStage, ClaimHist: TStrArr; ClaimIdx: Integer;
  const Claim: TClaim; const StageId, UsedProfile, Scanner, SentPrompt: string; const Diffs: TFileDiffs;
  DiffOnly: Boolean; const RawText: string; const CallModel: TCallModel);
var
  Verdict, ModelVerdict: TVerdict;
begin
  Verdict := ParseVerdict(RawText);
  ModelVerdict := Verdict;
  ApplySyntaxClaimChecks(Claim, Diffs, SentPrompt, Verdict);
  if (Verdict.Kind = 'CONFIRMED') and
    DeterministicCheckOverturns(Claim, Diffs, DiffOnly, Scanner, Verdict.Note) then
  begin
    Verdict.Kind := 'REFUTED';
    Verdict.Note := 'evidência determinística contradiz o veredito';
  end;
  ApplyAddOpinion(Extras, Profiles, ClaimIdx, StageId, UsedProfile, OpinionKindOf(ModelVerdict.Kind, False),
    ModelVerdict.Note, CallModel);
  if Verdict.Kind = '' then
    ClaimHist[ClaimIdx] := ClaimHist[ClaimIdx] + StageId + ': (no parseable verdict)' + LineEnding
  else
    ClaimHist[ClaimIdx] := ClaimHist[ClaimIdx] + StageId + ': VERDICT|' + Verdict.Kind + '|' +
      Verdict.Loc + '|' + Verdict.Note + LineEnding;
  if Verdict.Kind = 'REFUTED' then
  begin
    Verdicts[ClaimIdx] := Verdict;
    VerdictProf[ClaimIdx] := UsedProfile;
    VerdictStage[ClaimIdx] := StageId;
    Exit;
  end;
  if Verdict.Kind = 'CONFIRMED' then
  begin
    if (Verdicts[ClaimIdx].Kind <> 'UNVERIFIABLE') and (Verdicts[ClaimIdx].Kind <> 'UNPARSEABLE') then
    begin
      Verdicts[ClaimIdx] := Verdict;
      VerdictProf[ClaimIdx] := UsedProfile;
      VerdictStage[ClaimIdx] := StageId;
    end;
    Exit;
  end;
  if Verdict.Kind = 'UNVERIFIABLE' then
    Verdicts[ClaimIdx].Kind := 'UNVERIFIABLE'
  else
    Verdicts[ClaimIdx].Kind := 'UNPARSEABLE';
  Verdicts[ClaimIdx].Note := Verdict.Note;
  VerdictProf[ClaimIdx] := UsedProfile;
  VerdictStage[ClaimIdx] := StageId;
end;

procedure ApplyStage3VerdictFail(var Extras: TPhasedReportExtras; const Profiles: TProfileList;
  var Verdicts: array of TVerdict; var VerdictProf, VerdictStage, ClaimHist: TStrArr;
  var Unanswered: TUnansweredList; ClaimIdx: Integer; const StageId, ErrMsg, Reason: string;
  const CallProfile: string; const CallModel: TCallModel; CallMade: Boolean);
begin
  ApplyAddUnanswered(Unanswered, StageId, 'claim-' + IntToStr(ClaimIdx + 1), Reason);
  ApplyAddClaimQ(Extras, ClaimIdx, False, Unanswered[High(Unanswered)].Reason);
  Verdicts[ClaimIdx].Kind := 'UNVERIFIABLE';
  Verdicts[ClaimIdx].Note := PhasedVerdictNoAnswer + ': ' + Copy(ErrMsg, 1, 100);
  ClaimHist[ClaimIdx] := ClaimHist[ClaimIdx] + StageId + ': (call failed)' + LineEnding;
  if CallMade then
    ApplyAddOpinion(Extras, Profiles, ClaimIdx, StageId, CallProfile, 'call_failed', Verdicts[ClaimIdx].Note,
      CallModel);
end;

end.