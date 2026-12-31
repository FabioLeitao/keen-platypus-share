unit kpphasedreportcomment;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

type
  { one answer to one claim, with the model text already made (keen-platypus#465) }
  TPhasedReportOpinion = record
    Stage, Profile, Kind, Note, ModelText: string;
  end;

  TPhasedReportClaim = record
    ID, Severity, FilePath, Line, Verdict, Claim, Evidence, Refutation, Tier, Profile: string;
    KpCheck, KpReason: string;  { claims[].kp_check (keen-platypus#533) }
    InDiff: Boolean;
    Opinions: array of TPhasedReportOpinion;
  end;

  TPhasedReportCall = record
    LabelText, Profile, ModelText: string;
    TotalTokens: Integer;  { -1 when the call has no token source }
  end;

  TPhasedReportDoc = record
    Repo, PR, HeadSHA, Status: string;
    FilesReviewed, ClaimCount, Confirmed, Refuted, Unverified, SkippedByCap: Integer;
    TiersUsed: string;
    ClaimRows: array of TPhasedReportClaim;
    Calls: array of TPhasedReportCall;
  end;

function LoadPhasedReportDoc(const Path: string; out Doc: TPhasedReportDoc; out Err: string): Boolean;
function FindPhasedClaim(const Doc: TPhasedReportDoc; const ID: string): Integer;
function BuildPhasedInlineComment(const Doc: TPhasedReportDoc; const ClaimIdx: Integer): string;
function BuildPhasedSummaryComment(const Doc: TPhasedReportDoc): string;
function PhasedSeverityPT(const S: string): string;
{ "modelo: X (fonte: sessão|proxy|alias…)" of one call or opinion (keen-platypus#465) }
function PhasedModelText(const Source, Alias, ProxyJoin: string; const Models: array of string): string;
implementation

uses
  fpjson, jsonparser, kpjsonutf8, kpphasedsyntaxcheck;

{ strings come back as the report's UTF-8 bytes; a plain AsString loses every accent (keen-platypus#464) }
function JsonStr(Obj: TJSONObject; const Key: string): string; forward;

{ the model text of a call or opinion object of the report }
function ModelTextOf(Obj: TJSONObject): string;
var
  Arr: TJSONArray;
  Models: array of string;
  i: Integer;
begin
  Models := nil;
  if Obj.Find('models_responded') is TJSONArray then
  begin
    Arr := TJSONArray(Obj.Find('models_responded'));
    SetLength(Models, Arr.Count);
    for i := 0 to Arr.Count - 1 do
      Models[i] := KpJsonValueUtf8(Arr.Items[i]);
  end;
  Result := PhasedModelText(JsonStr(Obj, 'model_source'), JsonStr(Obj, 'model_alias'), JsonStr(Obj, 'proxy_join'),
    Models);
end;

function JsonStr(Obj: TJSONObject; const Key: string): string;
var
  N: TJSONData;
begin
  N := Obj.Find(Key);
  if N = nil then
    Exit('');
  if N is TJSONNull then
    Exit('');
  if N.JSONType = jtString then
    Exit(KpJsonValueUtf8(N));
  Result := N.AsString;
end;

function LoadPhasedReportDoc(const Path: string; out Doc: TPhasedReportDoc; out Err: string): Boolean;
var
  SL: TStringList;
  Data: TJSONData;
  Root, Counters, Item, Op: TJSONObject;
  Arr, Ops: TJSONArray;
  Tiers: TJSONArray;
  i, j: Integer;
  TierList: TStringList;
begin
  Result := False;
  Err := '';
  FillChar(Doc, SizeOf(Doc), 0);
  if Trim(Path) = '' then
  begin
    Err := 'caminho do relatório vazio';
    Exit;
  end;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Data := KpJsonParseUtf8(SL.Text);
  finally
    SL.Free;
  end;
  if not (Data is TJSONObject) then
  begin
    Err := 'JSON inválido';
    Data.Free;
    Exit;
  end;
  Root := TJSONObject(Data);
  try
    if JsonStr(Root, 'schema_version') <> '1.0' then
    begin
      Err := 'schema_version inesperado';
      Exit;
    end;
    Doc.Repo := JsonStr(Root, 'repo');
    Doc.PR := JsonStr(Root, 'pr');
    Doc.HeadSHA := JsonStr(Root, 'head_sha');
    Doc.Status := JsonStr(Root, 'status');
    if Root.Find('counters') is TJSONObject then
    begin
      Counters := Root.Find('counters') as TJSONObject;
      Doc.FilesReviewed := Counters.Get('files_reviewed', 0);
      Doc.ClaimCount := Counters.Get('claims', 0);
      Doc.Confirmed := Counters.Get('confirmed', 0);
      Doc.Refuted := Counters.Get('refuted', 0);
      Doc.Unverified := Counters.Get('unverified', 0);
      Doc.SkippedByCap := Counters.Get('skipped_by_cap', 0);
    end;
    TierList := TStringList.Create;
    try
      if Root.Find('tiers_used') is TJSONArray then
      begin
        Tiers := Root.Find('tiers_used') as TJSONArray;
        for i := 0 to Tiers.Count - 1 do
          TierList.Add(KpJsonValueUtf8(Tiers.Items[i]));
      end;
      Doc.TiersUsed := '';
      for i := 0 to TierList.Count - 1 do
      begin
        if Doc.TiersUsed <> '' then
          Doc.TiersUsed := Doc.TiersUsed + ' · ';
        Doc.TiersUsed := Doc.TiersUsed + TierList[i];
      end;
    finally
      TierList.Free;
    end;
    if Root.Find('claims') is TJSONArray then
    begin
      Arr := Root.Find('claims') as TJSONArray;
      SetLength(Doc.ClaimRows, Arr.Count);
      for i := 0 to Arr.Count - 1 do
      begin
        Item := Arr.Items[i] as TJSONObject;
        Doc.ClaimRows[i].ID := JsonStr(Item, 'id');
        Doc.ClaimRows[i].Severity := JsonStr(Item, 'severity');
        Doc.ClaimRows[i].FilePath := JsonStr(Item, 'file');
        Doc.ClaimRows[i].Line := JsonStr(Item, 'line');
        Doc.ClaimRows[i].Verdict := JsonStr(Item, 'verdict');
        Doc.ClaimRows[i].Claim := JsonStr(Item, 'claim');
        Doc.ClaimRows[i].Evidence := JsonStr(Item, 'evidence');
        Doc.ClaimRows[i].Refutation := JsonStr(Item, 'refutation');
        Doc.ClaimRows[i].KpCheck := '';
        Doc.ClaimRows[i].KpReason := '';
        if Item.Find('kp_check') is TJSONObject then
        begin
          Doc.ClaimRows[i].KpCheck := JsonStr(TJSONObject(Item.Find('kp_check')), 'kind');
          Doc.ClaimRows[i].KpReason := JsonStr(TJSONObject(Item.Find('kp_check')), 'reason');
        end;
        Doc.ClaimRows[i].Tier := JsonStr(Item, 'tier');
        Doc.ClaimRows[i].Profile := JsonStr(Item, 'profile');
        Doc.ClaimRows[i].InDiff := Item.Get('in_diff', False);
        Doc.ClaimRows[i].Opinions := nil;
        if Item.Find('opinions') is TJSONArray then
        begin
          Ops := TJSONArray(Item.Find('opinions'));
          SetLength(Doc.ClaimRows[i].Opinions, Ops.Count);
          for j := 0 to Ops.Count - 1 do
            if Ops.Items[j] is TJSONObject then
            begin
              Op := TJSONObject(Ops.Items[j]);
              Doc.ClaimRows[i].Opinions[j].Stage := JsonStr(Op, 'stage');
              Doc.ClaimRows[i].Opinions[j].Profile := JsonStr(Op, 'profile');
              Doc.ClaimRows[i].Opinions[j].Kind := JsonStr(Op, 'kind');
              Doc.ClaimRows[i].Opinions[j].Note := JsonStr(Op, 'note');
              Doc.ClaimRows[i].Opinions[j].ModelText := ModelTextOf(Op);
            end;
        end;
      end;
    end;
    if Root.Find('calls') is TJSONArray then
    begin
      Arr := Root.Find('calls') as TJSONArray;
      SetLength(Doc.Calls, Arr.Count);
      for i := 0 to Arr.Count - 1 do
        if Arr.Items[i] is TJSONObject then
        begin
          Item := TJSONObject(Arr.Items[i]);
          Doc.Calls[i].LabelText := JsonStr(Item, 'label');
          Doc.Calls[i].Profile := JsonStr(Item, 'profile');
          Doc.Calls[i].ModelText := ModelTextOf(Item);
          Doc.Calls[i].TotalTokens := Item.Get('total_tokens', -1);
        end;
    end;
    Result := True;
  finally
    Root.Free;
  end;
end;

{ The same text in the log, the markdown and the comment (docs/desenho/5.5.md, contract 7). }
function PhasedModelText(const Source, Alias, ProxyJoin: string; const Models: array of string): string;
var
  i: Integer;
  Names, Shown: string;
begin
  Names := '';
  for i := 0 to High(Models) do
  begin
    if Names <> '' then
      Names := Names + ', ';
    Names := Names + Models[i];
  end;
  if (Source = 'session') and (Names <> '') then
    Exit('modelo: ' + Names + ' (fonte: sessão)');
  if (Source = 'proxy') and (Names <> '') then
    Exit('modelo: ' + Names + ' (fonte: proxy)');
  Shown := Alias;
  if Shown = '' then
    Shown := 'não informado';
  if ProxyJoin = 'ambiguous' then
    Result := 'modelo: ' + Shown + ' (fonte: alias, não resolvido; proxy ambíguo)'
  else
    Result := 'modelo: ' + Shown + ' (fonte: alias, não resolvido)';
end;

function FindPhasedClaim(const Doc: TPhasedReportDoc; const ID: string): Integer;
var
  i: Integer;
begin
  for i := 0 to High(Doc.ClaimRows) do
    if Doc.ClaimRows[i].ID = ID then
      Exit(i);
  Result := -1;
end;

function PhasedSeverityPT(const S: string): string;
begin
  case UpperCase(Trim(S)) of
    'HIGH': Result := 'ALTA';
    'MEDIUM': Result := 'MÉDIA';
    'LOW': Result := 'BAIXA';
  else
    Result := S;
  end;
end;

{ a refuted claim that some row confirmed: the two answers are shown, the KP does not resolve them }
function ClaimIsDivergent(const C: TPhasedReportClaim): Boolean;
var
  i: Integer;
begin
  Result := False;
  if C.Verdict <> 'refuted' then
    Exit;
  for i := 0 to High(C.Opinions) do
    if C.Opinions[i].Kind = 'confirmed' then
      Exit(True);
end;

function OpinionLines(const C: TPhasedReportClaim; const Indent: string): string;
var
  i: Integer;
  Prof, Verb: string;
begin
  Result := '';
  for i := 0 to High(C.Opinions) do
  begin
    if C.Opinions[i].Kind = 'confirmed' then
      Verb := 'confirmou'
    else if C.Opinions[i].Kind = 'refuted' then
      Verb := 'refutou'
    else
      Continue;
    Prof := C.Opinions[i].Profile;
    if Prof = '' then
      Prof := 'sem perfil';
    Result := Result + Indent + C.Opinions[i].Stage + ' (' + Prof + '; ' + C.Opinions[i].ModelText + ') ' + Verb +
      ': ' + C.Opinions[i].Note + LineEnding;
  end;
end;

function BuildPhasedInlineComment(const Doc: TPhasedReportDoc; const ClaimIdx: Integer): string;
var
  C: TPhasedReportClaim;
begin
  C := Doc.ClaimRows[ClaimIdx];
  Result :=
    '### KP revisão faseada — ' + PhasedSeverityPT(C.Severity) + LineEnding + LineEnding +
    C.Claim + LineEnding + LineEnding;
  if Trim(C.Evidence) <> '' then
    Result := Result + '**Evidência:** ' + C.Evidence + LineEnding + LineEnding;
  if ClaimIsDivergent(C) then
    Result := Result + '**Divergência** (o KP mantém refutada e não decide):' + LineEnding +
      OpinionLines(C, '- ') + LineEnding;
  Result := Result +
    'KP revisão faseada · commit `' + Doc.HeadSHA + '` · tiers `' + Doc.TiersUsed + '`' +
    LineEnding + LineEnding +
    'Este comentário não é status check e não decide merge; é revisão assistida local (KP).' +
    LineEnding;
end;

function BuildPhasedSummaryComment(const Doc: TPhasedReportDoc): string;
var
  i, NDiv: Integer;
  Badge, Div_: string;
  Refuted: TStringList;
  C: TPhasedReportClaim;
begin
  if Doc.Confirmed > 0 then
    Badge := 'ACHADOS ' + IntToStr(Doc.Confirmed)
  else if Doc.ClaimCount = 0 then
    Badge := 'LIMPO'
  else
    Badge := 'SEM VEREDITO';
  Result :=
    '### KP revisão faseada — ' + Badge + LineEnding + LineEnding +
    'arquivos ' + IntToStr(Doc.FilesReviewed) + ' · alegações ' + IntToStr(Doc.ClaimCount) +
    ' · confirmadas ' + IntToStr(Doc.Confirmed) + ' · refutadas ' + IntToStr(Doc.Refuted) +
    ' · sem veredito ' + IntToStr(Doc.Unverified) + LineEnding + LineEnding;
  for i := 0 to High(Doc.ClaimRows) do
  begin
    C := Doc.ClaimRows[i];
    if C.Verdict <> 'confirmed' then
      Continue;
    Result := Result + '- **' + PhasedSeverityPT(C.Severity) + '** `' + C.FilePath + ':' + C.Line +
      '` — ' + C.Claim + LineEnding;
  end;
  Refuted := TStringList.Create;
  try
    NDiv := 0;
    for i := 0 to High(Doc.ClaimRows) do
      if (Doc.ClaimRows[i].Verdict = 'refuted') and KpCheckDiscards(Doc.ClaimRows[i].KpCheck) then
        Inc(NDiv);
    if NDiv > 0 then
    begin
      Result := Result + '<details><summary>Descartadas pelo KP (' + IntToStr(NDiv) + ')</summary>' +
        LineEnding + LineEnding;
      for i := 0 to High(Doc.ClaimRows) do
        if (Doc.ClaimRows[i].Verdict = 'refuted') and KpCheckDiscards(Doc.ClaimRows[i].KpCheck) then
        begin
          Result := Result + '- `' + Doc.ClaimRows[i].FilePath + ':' + Doc.ClaimRows[i].Line + '` — ' +
            Doc.ClaimRows[i].Claim + LineEnding;
          if Trim(Doc.ClaimRows[i].KpReason) <> '' then
            Result := Result + '  ' + Doc.ClaimRows[i].KpReason + LineEnding;
        end;
      Result := Result + LineEnding + '</details>' + LineEnding + LineEnding;
    end;
    for i := 0 to High(Doc.ClaimRows) do
      if (Doc.ClaimRows[i].Verdict = 'refuted') and not KpCheckDiscards(Doc.ClaimRows[i].KpCheck) then
        Refuted.Add('- `' + Doc.ClaimRows[i].FilePath + ':' + Doc.ClaimRows[i].Line + '` — ' +
          Doc.ClaimRows[i].Claim);
    if Refuted.Count > 0 then
    begin
      Result := Result + LineEnding + '<details><summary>Refutadas (' + IntToStr(Refuted.Count) +
        ')</summary>' + LineEnding + LineEnding + Refuted.Text + LineEnding + '</details>' +
        LineEnding;
    end;
  finally
    Refuted.Free;
  end;
  Div_ := '';
  NDiv := 0;
  for i := 0 to High(Doc.ClaimRows) do
    if ClaimIsDivergent(Doc.ClaimRows[i]) and not KpCheckDiscards(Doc.ClaimRows[i].KpCheck) then
    begin
      Inc(NDiv);
      Div_ := Div_ + '- `' + Doc.ClaimRows[i].FilePath + ':' + Doc.ClaimRows[i].Line + '` — ' +
        Doc.ClaimRows[i].Claim + LineEnding + OpinionLines(Doc.ClaimRows[i], '  - ');
    end;
  if NDiv > 0 then
    Result := Result + LineEnding + '<details><summary>Divergências (' + IntToStr(NDiv) + ')</summary>' +
      LineEnding + LineEnding + Div_ + LineEnding + '</details>' + LineEnding;
  if Length(Doc.Calls) > 0 then
  begin
    Result := Result + LineEnding + '<details><summary>Modelos por chamada (' + IntToStr(Length(Doc.Calls)) +
      ')</summary>' + LineEnding + LineEnding;
    for i := 0 to High(Doc.Calls) do
    begin
      Result := Result + '- ' + Doc.Calls[i].LabelText + ' · ' + Doc.Calls[i].Profile + ' · ' +
        Doc.Calls[i].ModelText + ' · tokens ';
      if Doc.Calls[i].TotalTokens >= 0 then
        Result := Result + IntToStr(Doc.Calls[i].TotalTokens) + LineEnding
      else
        Result := Result + 'n/d' + LineEnding;
    end;
    Result := Result + LineEnding + '</details>' + LineEnding;
  end;
  Result := Result + LineEnding +
    'KP revisão faseada · commit `' + Doc.HeadSHA + '` · tiers `' + Doc.TiersUsed + '`' +
    LineEnding + LineEnding +
    'Este comentário não é status check e não decide merge; é revisão assistida local (KP).' +
    LineEnding;
end;

end.
