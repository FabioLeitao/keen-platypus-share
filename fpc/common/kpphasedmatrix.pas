unit kpphasedmatrix;

{$mode objfpc}{$H+}

{ The stage matrix, the prompts, the embedded skill and the session plan.
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, kpphasedclaims;

type
  { one row of the question matrix: WHAT is asked, with WHICH skill / model / profile }
  TStage = record
    Id: string;
    Scope: string;      { per_file | per_claim }
    Skill: string;      { slash-skill loaded by the harness ("/code-review"); '' = none }
    Profile: string;    { harness profile for this row; '' = the ladder }
    Model: string;      { -m for this row; '' = --model / harness default }
    Answer: string;     { claims | verdict }
    Effort: string;     { -r for this row (low|medium|high...); '' = harness default }
    ExecProfile: string; { exec transport only: balanced|fast|thorough; '' = omit }
    Session: string;    { new | continue | fork (see PlanSession) }
    MaxTurns: Integer;  { 0 = KP_REVIEW_PHASED_MAX_TURNS }
    TimeoutS: Integer;  { 0 = KP_REVIEW_PHASED_TIMEOUT }
    Prompt: string;     { template with {placeholders}; the skill line is added by code }
    { deterministic conditions ("when"): the row runs only if ALL that are set hold }
    WhenExts: string;      { file extensions, lowercase, comma list (".py,.go") }
    WhenPaths: string;     { substrings of the file path, any of, comma list }
    WhenMinSev: string;    { per_claim: minimum severity of the claim }
    WhenMinPrior: Integer; { per_file: claims already raised on this file by earlier rows }
    WhenClaimHas: string;  { per_claim: substrings of the claim text, any of, comma list }
    RequireDifferentFamily: Boolean; { second opinion: another model family, never the confirmer }
    { 5.45: tools none|read (default read); batch only on per_file rows }
    Tools: string;
    BatchMaxBytes: Integer; { 0 = per-file singles, as today }
    BatchMaxFiles: Integer;
  end;
  TStageList = array of TStage;

  TSessionPlan = record
    Init: string;
    Resume: string;
    Fork: string;
    Tag: string;
    Title: string;
    ExecProfile: string;
  end;
  TPhasedMatrixMode = (pmmPr, pmmBase);


var
  { Non-empty when a required skill file could not be embedded. }
  GSkillAbort: string;

function IsSafeSkillName(const S: string): Boolean;
function IsSafeSessionId(const S: string): Boolean;
function PlanSession(const Mode, LastOwn, ParentFile, NewId: string): TSessionPlan;
procedure ResolveStage(const St: TStage; const LadderNames: TStrArr; const GlobalModel: string;
  GlobalTimeoutS, GlobalTurns: Integer; out Names: TStrArr; out Model: string;
  out TimeoutS, Turns: Integer);
function StageApplies(const St: TStage; const FileName: string; PriorClaims: Integer;
  const Claim: TClaim; PerClaim: Boolean): Boolean;
function ItemStageApplies(const St: TStage; const Paths: TStrArr): Boolean;
function ExpandTemplate(const Tpl: string; const Names, Values: array of string): string;
function LoadSkillBody(const RepoRoot, Skill: string; out Body, Err: string): Boolean;
function BuildStagePrompt(const St: TStage; const Target, SkillBody: string;
  const Names, Values: array of string): string;
function ParseStageMatrix(const JsonText: string; out Stages: TStageList;
  out Err: string): Boolean;
function LoadStageMatrix(const Path: string; out Stages: TStageList;
  out Err: string): Boolean;
function CheckMatrixSubject(const Stages: TStageList; const Subject: string; out Err: string): Boolean;
function PromptForStage(const St: TStage; const Target: string;
  const Names, Values: array of string; out Prompt, Err: string): Boolean;
function DefaultMatrixPath(const RepoDir, Argv0, Subject: string): string;

implementation

uses
  fpjson, jsonparser, DateUtils, kpcommon, kpreviewtier0, kpsecuretemp, kpsqlitero, kpphasedlog,
  kpphasedrefusal;

function IsSafeSkillName(const S: string): Boolean;
var
  i: Integer;
begin
  Result := S <> '';
  for i := 1 to Length(S) do
    if not (S[i] in ['a'..'z', '0'..'9', '-', '_']) then
      Exit(False);
end;

{ single pass: a value is never re-scanned, so text inside a diff or a claim that looks
  like {claim_text} cannot inject or expand anything }
function ExpandTemplate(const Tpl: string; const Names, Values: array of string): string;
var
  i, j, k: Integer;
  Key: string;
  Found: Boolean;
begin
  Result := '';
  i := 1;
  while i <= Length(Tpl) do
  begin
    if Tpl[i] = '{' then
    begin
      j := i + 1;
      while (j <= Length(Tpl)) and (Tpl[j] in ['a'..'z', '_']) do
        Inc(j);
      if (j <= Length(Tpl)) and (Tpl[j] = '}') and (j > i + 1) then
      begin
        Key := Copy(Tpl, i + 1, j - i - 1);
        Found := False;
        for k := 0 to High(Names) do
          if Names[k] = Key then
          begin
            Result := Result + Values[k];
            Found := True;
            Break;
          end;
        if Found then
        begin
          i := j + 1;
          Continue;
        end;
      end;
    end;
    Result := Result + Tpl[i];
    Inc(i);
  end;
end;

function LoadSkillBody(const RepoRoot, Skill: string; out Body, Err: string): Boolean;
const
  MaxSkillBytes = 65536;
var
  Path: string;
  SL: TStringList;
begin
  Body := '';
  Err := '';
  if not IsSafeSkillName(Skill) then
  begin
    Err := 'skill exigida ausente ou com nome inseguro';
    Exit(False);
  end;
  Path := IncludeTrailingPathDelimiter(RepoRoot) + 'skills' + DirectorySeparator + Skill +
    DirectorySeparator + 'SKILL.md';
  if not FileExists(Path) then
  begin
    Err := 'skill exigida ausente: ' + Skill;
    Exit(False);
  end;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Body := SL.Text;
  finally
    SL.Free;
  end;
  if Length(Body) > MaxSkillBytes then
  begin
    Body := '';
    Err := 'skill exigida grande demais: ' + Skill;
    Exit(False);
  end;
  if Trim(Body) = '' then
  begin
    Err := 'skill exigida vazia: ' + Skill;
    Exit(False);
  end;
  Body := StringReplace(Body, '</skill-body>', '</skill-body-escaped>', [rfReplaceAll]);
  Result := True;
end;

function BuildStagePrompt(const St: TStage; const Target, SkillBody: string;
  const Names, Values: array of string): string;
begin
  { ACP and exec do not expand /<skill>. The body is the activation, and it is
    not optional (keen-platypus#389). }
  Result := '/' + St.Skill + ' ' + Target + LineEnding + LineEnding +
    '<skill-body>' + LineEnding + SkillBody + LineEnding + '</skill-body>' + LineEnding + LineEnding;
  { {fence} is replaced BEFORE the untrusted values are expanded, so the single-pass rule of ExpandTemplate holds }
  Result := Result + ExpandTemplate(StringReplace(St.Prompt, '{fence}', TildeFence(Values), [rfReplaceAll]), Names, Values);
end;

function PromptForStage(const St: TStage; const Target: string;
  const Names, Values: array of string; out Prompt, Err: string): Boolean;
var
  Body: string;
begin
  Prompt := '';
  if GSkillAbort <> '' then
  begin
    Err := GSkillAbort;
    Exit(False);
  end;
  if not LoadSkillBody(ResolveRepoRoot(ParamStr(0)), St.Skill, Body, Err) then
  begin
    GSkillAbort := Err;
    Exit(False);
  end;
  Prompt := BuildStagePrompt(St, Target, Body, Names, Values);
  Result := True;
end;

function WhenList(Obj: TJSONObject; const Key: string): string;
var
  D: TJSONData;
  A: TJSONArray;
  i: Integer;
begin
  Result := '';
  D := Obj.Find(Key);
  if D = nil then
    Exit;
  if D.JSONType = jtString then
    Exit(D.AsString);
  if D.JSONType = jtArray then
  begin
    A := TJSONArray(D);
    for i := 0 to A.Count - 1 do
    begin
      if i > 0 then
        Result := Result + ',';
      Result := Result + A.Items[i].AsString;
    end;
  end;
end;

function ListHasSubstr(const List, Hay: string): Boolean;
var
  SL: TStringList;
  i: Integer;
  T: string;
begin
  Result := False;
  SL := TStringList.Create;
  try
    SL.Delimiter := ',';
    SL.StrictDelimiter := True;
    SL.DelimitedText := List;
    for i := 0 to SL.Count - 1 do
    begin
      T := Trim(SL[i]);
      if (T <> '') and (Pos(T, LowerCase(Hay)) > 0) then
        Exit(True);
    end;
  finally
    SL.Free;
  end;
end;

function ListHasExact(const List, Item: string): Boolean;
var
  SL: TStringList;
  i: Integer;
begin
  Result := False;
  SL := TStringList.Create;
  try
    SL.Delimiter := ',';
    SL.StrictDelimiter := True;
    SL.DelimitedText := List;
    for i := 0 to SL.Count - 1 do
      if (Trim(SL[i]) <> '') and (Trim(SL[i]) = Item) then
        Exit(True);
  finally
    SL.Free;
  end;
end;

{ Per-row settings win over the run-wide ones: profile, model, timeout, turns. }
procedure ResolveStage(const St: TStage; const LadderNames: TStrArr; const GlobalModel: string;
  GlobalTimeoutS, GlobalTurns: Integer; out Names: TStrArr; out Model: string;
  out TimeoutS, Turns: Integer);
begin
  if St.Profile <> '' then
  begin
    SetLength(Names, 1);
    Names[0] := St.Profile;
  end
  else
    Names := LadderNames;
  Model := St.Model;
  if Model = '' then
    Model := GlobalModel;
  TimeoutS := St.TimeoutS;
  if TimeoutS <= 0 then
    TimeoutS := GlobalTimeoutS;
  Turns := St.MaxTurns;
  if Turns <= 0 then
    Turns := GlobalTurns;
end;

{ Deterministic gate of a matrix row: no model decides whether a question is asked. }
function StageApplies(const St: TStage; const FileName: string; PriorClaims: Integer;
  const Claim: TClaim; PerClaim: Boolean): Boolean;
begin
  Result := False;
  if (St.WhenExts <> '') and
    not ListHasExact(St.WhenExts, LowerCase(ExtractFileExt(StringReplace(FileName, '/', DirectorySeparator, [rfReplaceAll])))) then
    Exit;
  if (St.WhenPaths <> '') and not ListHasSubstr(St.WhenPaths, FileName) then
    Exit;
  if PerClaim then
  begin
    if (St.WhenMinSev <> '') and (SeverityRank(Claim.Severity) < SeverityRank(St.WhenMinSev)) then
      Exit;
    if (St.WhenClaimHas <> '') and not ListHasSubstr(St.WhenClaimHas, Claim.Text) then
      Exit;
  end
  else if (St.WhenMinPrior > 0) and (PriorClaims < St.WhenMinPrior) then
    Exit;
  Result := True;
end;

function ParseStageMatrix(const JsonText: string; out Stages: TStageList;
  out Err: string): Boolean;
var
  Data: TJSONData;
  Arr: TJSONArray;
  Item, WhenObj: TJSONObject;
  i: Integer;
  St: TStage;
begin
  SetLength(Stages, 0);
  Err := '';
  Result := False;
  Data := nil;
  try
    try
      Data := GetJSON(JsonText);
    except
      on E: Exception do
      begin
        Err := 'matriz de perguntas: JSON inválido: ' + E.Message;
        Exit;
      end;
    end;
    if not (Data is TJSONObject) then
    begin
      Err := 'matriz de perguntas: esperado um objeto JSON';
      Exit;
    end;
    Arr := TJSONObject(Data).Find('stages', jtArray) as TJSONArray;
    if (Arr = nil) or (Arr.Count = 0) then
    begin
      Err := 'matriz de perguntas: "stages" ausente ou vazio';
      Exit;
    end;
    for i := 0 to Arr.Count - 1 do
    begin
      if not (Arr.Items[i] is TJSONObject) then
      begin
        Err := 'matriz de perguntas: stages[' + IntToStr(i) + '] não é objeto';
        Exit;
      end;
      Item := TJSONObject(Arr.Items[i]);
      St.Id := Item.Get('id', '');
      St.Scope := Item.Get('scope', '');
      St.Skill := Item.Get('skill', '');
      St.Profile := Item.Get('profile', '');
      St.Model := Item.Get('model', '');
      St.Answer := Item.Get('answer', '');
      St.Effort := Item.Get('effort', '');
      St.ExecProfile := Item.Get('exec_profile', '');
      St.Session := Item.Get('session', 'new');
      St.MaxTurns := Item.Get('max_turns', 0);
      St.TimeoutS := Item.Get('timeout_s', 0);
      St.Prompt := Item.Get('prompt', '');
      St.WhenExts := '';
      St.WhenPaths := '';
      St.WhenMinSev := '';
      St.WhenMinPrior := 0;
      St.WhenClaimHas := '';
      St.RequireDifferentFamily := Item.Get('require_different_family', False);
      St.Tools := LowerCase(Trim(Item.Get('tools', 'read')));
      St.BatchMaxBytes := 0;
      St.BatchMaxFiles := 0;
      if Item.Find('batch', jtObject) <> nil then
      begin
        if St.Scope <> 'per_file' then
        begin
          Err := 'matriz de perguntas: "' + St.Id + '": batch só vale em per_file';
          Exit;
        end;
        if not (Item.Find('batch', jtObject) is TJSONObject) then
        begin
          Err := 'matriz de perguntas: "' + St.Id + '": batch deve ser objeto';
          Exit;
        end;
        with TJSONObject(Item.Find('batch', jtObject)) do
        begin
          St.BatchMaxBytes := Get('max_bytes', 0);
          St.BatchMaxFiles := Get('max_files', 0);
        end;
        if St.BatchMaxFiles = 0 then
        begin
          Err := 'matriz de perguntas: "' + St.Id + '": batch.max_files deve ser ≥ 1';
          Exit;
        end;
        if (St.BatchMaxBytes < 1000) or (St.BatchMaxBytes > 200000) then
        begin
          Err := 'matriz de perguntas: "' + St.Id + '": batch.max_bytes fora de 1000..200000';
          Exit;
        end;
        if (St.BatchMaxFiles < 1) or (St.BatchMaxFiles > 16) then
        begin
          Err := 'matriz de perguntas: "' + St.Id + '": batch.max_files fora de 1..16';
          Exit;
        end;
      end;
      if (St.Tools <> 'none') and (St.Tools <> 'read') then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": tools deve ser none ou read';
        Exit;
      end;
      WhenObj := Item.Find('when', jtObject) as TJSONObject;
      if WhenObj <> nil then
      begin
        St.WhenExts := LowerCase(WhenList(WhenObj, 'file_ext'));
        St.WhenPaths := LowerCase(WhenList(WhenObj, 'path_contains'));
        St.WhenMinSev := UpperCase(WhenObj.Get('min_severity', ''));
        St.WhenMinPrior := WhenObj.Get('min_prior_claims', 0);
        St.WhenClaimHas := LowerCase(WhenList(WhenObj, 'claim_text_contains'));
      end;
      if (St.ExecProfile <> '') and (St.ExecProfile <> 'balanced') and
        (St.ExecProfile <> 'fast') and (St.ExecProfile <> 'thorough') then
      begin
        Err := 'matriz de perguntas: stages[' + IntToStr(i) + '] exec_profile inválido';
        Exit;
      end;
      if St.Id = '' then
      begin
        Err := 'matriz de perguntas: stages[' + IntToStr(i) + '] sem "id"';
        Exit;
      end;
      if (St.Scope <> 'per_file') and (St.Scope <> 'per_claim') and (St.Scope <> 'per_item') and
        (St.Scope <> 'per_finding') then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": scope deve ser per_file, per_claim, per_item ou per_finding';
        Exit;
      end;
      if ((St.Scope = 'per_file') and (St.Answer <> 'claims')) or
        ((St.Scope = 'per_claim') and (St.Answer <> 'verdict')) or
        ((St.Scope = 'per_item') and (St.Answer <> 'report')) or
        ((St.Scope = 'per_finding') and (St.Answer <> 'report')) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": per_file responde "claims", per_claim "verdict", per_item e per_finding "report"';
        Exit;
      end;
      if (St.WhenMinSev <> '') and (SeverityRank(St.WhenMinSev) = 0) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": when.min_severity inválido';
        Exit;
      end;
      if St.WhenMinPrior < 0 then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": when.min_prior_claims negativo';
        Exit;
      end;
      if (St.Scope = 'per_file') and ((St.WhenMinSev <> '') or (St.WhenClaimHas <> '')) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": min_severity e claim_text_contains só valem em per_claim';
        Exit;
      end;
      if (St.Scope = 'per_item') and ((St.WhenMinSev <> '') or (St.WhenClaimHas <> '') or (St.WhenMinPrior > 0)) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": per_item só aceita file_ext e path_contains no when';
        Exit;
      end;
      if (St.Scope = 'per_finding') and ((St.WhenMinSev <> '') or (St.WhenMinPrior > 0) or
        (St.WhenExts <> '') or (St.WhenPaths <> '')) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": per_finding só aceita claim_text_contains no when (o texto do achado)';
        Exit;
      end;
      if (St.Scope = 'per_claim') and (St.WhenMinPrior > 0) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": min_prior_claims só vale em per_file';
        Exit;
      end;
      if (St.Session <> 'new') and (St.Session <> 'continue') and (St.Session <> 'fork') then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": session deve ser new, continue ou fork';
        Exit;
      end;
      if (St.Effort <> '') and not IsSafeSkillName(St.Effort) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": effort inválido';
        Exit;
      end;
      if Trim(St.Skill) = '' then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": skill exigida ausente';
        Exit;
      end;
      if not IsSafeSkillName(St.Skill) then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": nome de skill inválido';
        Exit;
      end;
      if Trim(St.Prompt) = '' then
      begin
        Err := 'matriz de perguntas: "' + St.Id + '": prompt vazio';
        Exit;
      end;
      SetLength(Stages, Length(Stages) + 1);
      Stages[High(Stages)] := St;
    end;
    Result := True;
  finally
    Data.Free;
  end;
end;

{ a matrix belongs to one subject: pr rows are per_file and per_claim, issue rows are per_item }
function CheckMatrixSubject(const Stages: TStageList; const Subject: string; out Err: string): Boolean;
var
  i: Integer;
  Want: string;
begin
  Err := '';
  Result := True;
  for i := 0 to High(Stages) do
  begin
    if Subject = 'issue' then
      Want := 'per_item'
    else if Subject = 'ports' then
      Want := 'per_finding'
    else
      Want := '';
    if ((Want <> '') and (Stages[i].Scope <> Want)) or
      (((Subject = 'pr') or (Subject = 'base')) and
      ((Stages[i].Scope = 'per_item') or (Stages[i].Scope = 'per_finding'))) then
    begin
      Err := 'matriz de perguntas: a linha "' + Stages[i].Id + '" (scope ' + Stages[i].Scope +
        ') não pertence ao assunto ' + Subject + ' (KP_REVIEW_MATRIX aponta para a matriz de outro assunto?)';
      Exit(False);
    end;
  end;
end;

function LoadStageMatrix(const Path: string; out Stages: TStageList;
  out Err: string): Boolean;
var
  SL: TStringList;
begin
  SetLength(Stages, 0);
  if not FileExists(Path) then
  begin
    Err := 'matriz de perguntas não encontrada: ' + Path + ' (KP_REVIEW_MATRIX ou templates/kp-review-phased/pr.json)';
    Exit(False);
  end;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Result := ParseStageMatrix(SL.Text, Stages, Err);
  finally
    SL.Free;
  end;
end;

function IsSafeSessionId(const S: string): Boolean;
var
  i: Integer;
begin
  Result := (S <> '') and (Length(S) <= 80);
  for i := 1 to Length(S) do
    if not (S[i] in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_']) then
      Exit(False);
end;

{ Session policy of one question (harness flags --init-session-id / --resume / --fork):
    new      fresh session
    continue resume this unit's own previous session (prefix stays warm on the server);
             with none yet, branch from the parent when there is one, else start fresh
    fork     branch from the parent session: inherits its context, isolated from it }
function PlanSession(const Mode, LastOwn, ParentFile, NewId: string): TSessionPlan;
begin
  Result.Init := '';
  Result.Resume := '';
  Result.Fork := '';
  Result.Tag := '';
  Result.Title := '';
  Result.ExecProfile := '';
  if (Mode = 'continue') and (LastOwn <> '') then
    Result.Resume := LastOwn
  else if ((Mode = 'fork') or (Mode = 'continue')) and (ParentFile <> '') then
  begin
    Result.Fork := ParentFile;
    Result.Init := NewId;
  end
  else
    Result.Init := NewId;
end;

{ ---- git / gh helpers ---- }

function DefaultMatrixPath(const RepoDir, Argv0, Subject: string): string;
var
  Rel, Cand: string;
begin
  Result := Trim(KpGetenv('KP_REVIEW_MATRIX'));
  if Result <> '' then
    Exit;
  Rel := 'templates' + DirectorySeparator + 'kp-review-phased' + DirectorySeparator + Subject + '.json';
  Result := IncludeTrailingPathDelimiter(RepoDir) + Rel;
  if FileExists(Result) then
    Exit;
  { a review checkout / stub root has no templates/: fall back to the repo this binary lives in }
  Cand := IncludeTrailingPathDelimiter(ResolveRepoRoot(Argv0)) + Rel;
  if FileExists(Cand) then
    Result := Cand;
end;

{ An item row (issue triage) applies when its path conditions hold for ANY cited path;
  with no cited path a row that has path conditions does not apply. }
function ItemStageApplies(const St: TStage; const Paths: TStrArr): Boolean;
var
  k: Integer;
  NoC: TClaim;
begin
  NoC.Loc := '';
  NoC.Severity := '';
  NoC.Text := '';
  NoC.FileIdx := -1;
  if (St.WhenExts = '') and (St.WhenPaths = '') then
    Exit(True);
  Result := False;
  for k := 0 to High(Paths) do
    if StageApplies(St, Paths[k], 0, NoC, False) then
      Exit(True);
end;

end.
