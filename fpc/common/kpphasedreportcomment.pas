unit kpphasedreportcomment;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

type
  TPhasedReportClaim = record
    ID, Severity, FilePath, Line, Verdict, Claim, Evidence, Refutation, Tier, Profile: string;
    InDiff: Boolean;
  end;

  TPhasedReportDoc = record
    Repo, PR, HeadSHA, Status: string;
    FilesReviewed, ClaimCount, Confirmed, Refuted, Unverified, SkippedByCap: Integer;
    TiersUsed: string;
    ClaimRows: array of TPhasedReportClaim;
  end;

function LoadPhasedReportDoc(const Path: string; out Doc: TPhasedReportDoc; out Err: string): Boolean;
function FindPhasedClaim(const Doc: TPhasedReportDoc; const ID: string): Integer;
function BuildPhasedInlineComment(const Doc: TPhasedReportDoc; const ClaimIdx: Integer): string;
function BuildPhasedSummaryComment(const Doc: TPhasedReportDoc): string;
function PhasedSeverityPT(const S: string): string;
implementation

uses
  fpjson, jsonparser;

function JsonStr(Obj: TJSONObject; const Key: string): string;
var
  N: TJSONData;
begin
  N := Obj.Find(Key);
  if N = nil then
    Exit('');
  if N is TJSONNull then
    Exit('');
  Result := N.AsString;
end;

function LoadPhasedReportDoc(const Path: string; out Doc: TPhasedReportDoc; out Err: string): Boolean;
var
  SL: TStringList;
  Data: TJSONData;
  Root, Counters, Item: TJSONObject;
  Arr: TJSONArray;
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
    Data := GetJSON(SL.Text);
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
          TierList.Add(Tiers.Items[i].AsString);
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
        Doc.ClaimRows[i].Tier := JsonStr(Item, 'tier');
        Doc.ClaimRows[i].Profile := JsonStr(Item, 'profile');
        Doc.ClaimRows[i].InDiff := Item.Get('in_diff', False);
      end;
    end;
    Result := True;
  finally
    Root.Free;
  end;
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
  Result := Result +
    'KP revisão faseada · commit `' + Doc.HeadSHA + '` · tiers `' + Doc.TiersUsed + '`' +
    LineEnding + LineEnding +
    'Este comentário não é status check e não decide merge; é revisão assistida local (KP).' +
    LineEnding;
end;

function BuildPhasedSummaryComment(const Doc: TPhasedReportDoc): string;
var
  i: Integer;
  Badge: string;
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
    for i := 0 to High(Doc.ClaimRows) do
      if Doc.ClaimRows[i].Verdict = 'refuted' then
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
  Result := Result + LineEnding +
    'KP revisão faseada · commit `' + Doc.HeadSHA + '` · tiers `' + Doc.TiersUsed + '`' +
    LineEnding + LineEnding +
    'Este comentário não é status check e não decide merge; é revisão assistida local (KP).' +
    LineEnding;
end;

end.
