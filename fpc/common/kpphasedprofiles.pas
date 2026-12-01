unit kpphasedprofiles;

{$mode objfpc}{$H+}

{ Provider profiles, egress, model family, the installed family table and the second opinion.
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, kpphasedclaims, kpphasedargs;

type
  TProfileInfo = record
    Name: string;
    BaseUrl: string;
    Model: string;
    Active: Boolean;
  end;
  TProfileList = array of TProfileInfo;


var
  { the model-family table of the INSTALLED KP, never of the reviewed checkout (keen-platypus#465) }
  GFamilyTable: string = '';
  GFamilyTablePath: string = '';
  GFamilyTableWhy: string = '';
  { 5.12, contract 4: on only while RunPhased runs the command line; with it on, RunLadder makes no
    call without a loaded family table }
  GPhasedCliRun: Boolean = False;

function BaseUrlHost(const BaseUrl: string): string;
function HostIsLocal(const Host: string): Boolean;
function ParseProviderProfiles(const JsonText: string): TProfileList;
function ProfileIsExternal(const Name: string; const Profiles: TProfileList): Boolean;
function LadderProfileNames(const Opt: TPhasedOptions; const Profiles: TProfileList;
  out Names: TStrArr; out Err: string): Boolean;
function ModelFamily(const Model, FamilyTable: string): string;
function ActiveProfileName(const Profiles: TProfileList): string;
function SelectDifferentFamily(const Confirmer, FamilyTable: string; const Profiles: TProfileList;
  AllowExternal: Boolean; out Chosen, Err: string): Boolean;
function SecondOpinionDecision(const PriorKind, Confirmer, FamilyTable: string;
  const Profiles: TProfileList; AllowExternal: Boolean;
  out Chosen, Kind, Note: string): Boolean;
procedure SetPhasedFamilyTable(const Table: string);
procedure SetPhasedCliRun(On: Boolean);
function ValidateFamilyTable(const Table: string; out Reason: string): Boolean;
function LoadInstalledFamilyTable(const RepoDir, Argv0: string; out Path, Reason: string): string;
function SelectSecondOpinion(const StageProfile, Confirmer, FamilyTable: string;
  const Profiles: TProfileList; AllowExternal: Boolean; out Chosen, Err: string): Boolean;
function FindProfile(const Name: string; const Profiles: TProfileList): Integer;
function SecondOpinionDecisionAt(const StageProfile, PriorKind, Confirmer, FamilyTable: string;
  const Profiles: TProfileList; AllowExternal: Boolean;
  out Chosen, Kind, Note: string): Boolean;
function RequireFamilyTable(const RepoDir, Argv0: string; var TextErr: string;
  out ExitCode: Integer): Boolean;

implementation

uses
  fpjson, jsonparser, DateUtils, kpcommon, kpreviewtier0, kpsecuretemp, kpjsonutf8, kpsqlitero, kpphasedlog,
  kpphasedrefusal;

function BaseUrlHost(const BaseUrl: string): string;
var
  S: string;
  P: Integer;
begin
  S := Trim(BaseUrl);
  P := Pos('://', S);
  if P > 0 then
    S := Copy(S, P + 3, MaxInt);
  P := Pos('/', S);
  if P > 0 then
    S := Copy(S, 1, P - 1);
  P := Pos('@', S);
  if P > 0 then
    S := Copy(S, P + 1, MaxInt);
  if (S <> '') and (S[1] = '[') then
  begin
    P := Pos(']', S);
    if P > 0 then
      Exit(Copy(S, 2, P - 2));
  end;
  P := Pos(':', S);
  if P > 0 then
    S := Copy(S, 1, P - 1);
  Result := LowerCase(S);
end;

function HostIsLocal(const Host: string): Boolean;
var
  H, Extra: string;
  Parts: TStringList;
  A, B, i: Integer;
begin
  H := LowerCase(Trim(Host));
  Result := False;
  if H = '' then
    Exit;
  if (H = 'localhost') or (H = '::1') then
    Exit(True);
  if (Length(H) > 6) and (Copy(H, Length(H) - 5, 6) = '.local') then
    Exit(True);
  if (Length(H) > 4) and (Copy(H, Length(H) - 3, 4) = '.lan') then
    Exit(True);
  if (Length(H) > 8) and (Copy(H, Length(H) - 7, 8) = '.homelan') then
    Exit(True);
  Extra := ',' + LowerCase(KpGetenv('KP_REVIEW_LOCAL_HOSTS')) + ',';
  if Pos(',' + H + ',', StringReplace(Extra, ' ', '', [rfReplaceAll])) > 0 then
    Exit(True);
  Parts := TStringList.Create;
  try
    Parts.Delimiter := '.';
    Parts.StrictDelimiter := True;
    Parts.DelimitedText := H;
    if Parts.Count <> 4 then
      Exit;
    for i := 0 to 3 do
      if (Parts[i] = '') or (StrToIntDef(Parts[i], -1) < 0) or (StrToIntDef(Parts[i], 256) > 255) then
        Exit;
    A := StrToInt(Parts[0]);
    B := StrToInt(Parts[1]);
    Result := (A = 127) or (A = 10) or ((A = 192) and (B = 168)) or
      ((A = 172) and (B >= 16) and (B <= 31));
  finally
    Parts.Free;
  end;
end;

function ParseProviderProfiles(const JsonText: string): TProfileList;
var
  Start: Integer;
  Data: TJSONData;
  Arr: TJSONArray;
  Item: TJSONObject;
  i: Integer;
begin
  SetLength(Result, 0);
  Start := Pos('{', JsonText);
  if Start = 0 then
    Exit;
  Data := nil;
  try
    try
      Data := GetJSON(Copy(JsonText, Start, MaxInt));
    except
      Exit;
    end;
    if not (Data is TJSONObject) then
      Exit;
    Arr := TJSONObject(Data).Find('providers', jtArray) as TJSONArray;
    if Arr = nil then
      Exit;
    for i := 0 to Arr.Count - 1 do
    begin
      if not (Arr.Items[i] is TJSONObject) then
        Continue;
      Item := TJSONObject(Arr.Items[i]);
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)].Name := Item.Get('name', '');
      Result[High(Result)].BaseUrl := Item.Get('baseUrl', '');
      Result[High(Result)].Model := Item.Get('model', '');
      Result[High(Result)].Active := Item.Get('active', False);
    end;
  finally
    Data.Free;
  end;
end;

function FindProfile(const Name: string; const Profiles: TProfileList): Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to High(Profiles) do
    if (Name = '') and Profiles[i].Active then
      Exit(i)
    else if (Name <> '') and (Profiles[i].Name = Name) then
      Exit(i);
end;

function ActiveProfileName(const Profiles: TProfileList): string;
var
  Idx: Integer;
begin
  Idx := FindProfile('', Profiles);
  if Idx < 0 then
    Result := ''
  else
    Result := Profiles[Idx].Name;
end;

function FamilyEgress(const Model, FamilyTable: string): string; forward;

function ProfileIsExternal(const Name: string; const Profiles: TProfileList): Boolean;
var
  Idx: Integer;
begin
  { fail closed: a profile the harness did not report is treated as external }
  Idx := FindProfile(Name, Profiles);
  if Idx < 0 then
    Exit(True);
  Result := not HostIsLocal(BaseUrlHost(Profiles[Idx].BaseUrl));
  { a router family ("egress": "external", the auto) sends the request out whatever its host:
    consent and redaction always (ADR-0019, exception to ADR-0014 Decision 1) }
  if (not Result) and (GFamilyTable <> '') and
    (FamilyEgress(Profiles[Idx].Model, GFamilyTable) = 'external') then
    Result := True;
end;

function LadderProfileNames(const Opt: TPhasedOptions; const Profiles: TProfileList;
  out Names: TStrArr; out Err: string): Boolean;
var
  Env, Tok: string;
  SL: TStringList;
  i: Integer;
begin
  SetLength(Names, 0);
  Err := '';
  Result := False;
  if Opt.Provider <> 'ladder' then
  begin
    if (Length(Profiles) > 0) and (FindProfile(Opt.Provider, Profiles) < 0) then
    begin
      Err := 'kp-review-phased: provider desconhecido: ' + Opt.Provider +
        ' (use ladder ou um perfil de "providers list" do harness)';
      Exit;
    end;
    SetLength(Names, 1);
    Names[0] := Opt.Provider;
    Exit(True);
  end;
  Env := Trim(KpGetenv('KP_REVIEW_LADDER_PROFILES'));
  if Env = '' then
  begin
    SetLength(Names, 1);
    Names[0] := '';
    Exit(True);
  end;
  SL := TStringList.Create;
  try
    SL.Delimiter := ',';
    SL.StrictDelimiter := True;
    SL.DelimitedText := StringReplace(Env, ' ', ',', [rfReplaceAll]);
    for i := 0 to SL.Count - 1 do
    begin
      Tok := Trim(SL[i]);
      if Tok = '' then
        Continue;
      if (Length(Profiles) > 0) and (FindProfile(Tok, Profiles) < 0) then
      begin
        Err := 'kp-review-phased: perfil da escada desconhecido: ' + Tok;
        Exit;
      end;
      SetLength(Names, Length(Names) + 1);
      Names[High(Names)] := Tok;
    end;
  finally
    SL.Free;
  end;
  if Length(Names) = 0 then
  begin
    SetLength(Names, 1);
    Names[0] := '';
  end;
  Result := True;
end;

function NormalizeModelTag(const Model: string): string;
var
  S: string;
  P: Integer;
begin
  S := LowerCase(Trim(Model));
  P := Pos('/', S);
  while P > 0 do
  begin
    Delete(S, 1, P);
    P := Pos('/', S);
  end;
  P := Pos(':', S);
  if P > 0 then
    S := Copy(S, 1, P - 1);
  Result := S;
end;

function AliasAtTokenStart(const Model, Alias: string): Boolean;
var
  i, n, a: Integer;

  function Boundary(C: Char): Boolean;
  begin
    Result := C in ['-', '_', ':', '/', '.'];
  end;

begin
  Result := False;
  n := Length(Model);
  a := Length(Alias);
  if (a = 0) or (a > n) then
    Exit;
  for i := 1 to n - a + 1 do
  begin
    if Copy(Model, i, a) <> Alias then
      Continue;
    if (i > 1) and not Boundary(Model[i - 1]) then
      Continue;
    Exit(True);
  end;
end;

{ FamilyTable is the versioned JSON. No match is an empty family: unknown is
  not a different family. The longest alias that starts a token wins. }
function ModelFamily(const Model, FamilyTable: string): string;
var
  Data: TJSONData;
  Root, Fam: TJSONObject;
  Fams, Match: TJSONArray;
  S, Alias, BestId: string;
  i, j, BestLen: Integer;
begin
  Result := '';
  BestId := '';
  BestLen := 0;
  S := NormalizeModelTag(Model);
  if (S = '') or (Trim(FamilyTable) = '') then
    Exit;
  Data := nil;
  try
    try
      Data := GetJSON(FamilyTable);
    except
      Exit;
    end;
    if not (Data is TJSONObject) then
      Exit;
    Root := TJSONObject(Data);
    Fams := Root.Find('families', jtArray) as TJSONArray;
    if Fams = nil then
      Exit;
    { an exact name wins any alias, compared whole, without NormalizeModelTag (the auto router) }
    for i := 0 to Fams.Count - 1 do
    begin
      if not (Fams.Items[i] is TJSONObject) then
        Continue;
      Fam := TJSONObject(Fams.Items[i]);
      Match := Fam.Find('exact', jtArray) as TJSONArray;
      if Match = nil then
        Continue;
      for j := 0 to Match.Count - 1 do
        if (Match.Items[j].JSONType = jtString) and (Trim(Match.Items[j].AsString) <> '') and
          (LowerCase(Trim(Match.Items[j].AsString)) = LowerCase(Trim(Model))) then
          Exit(Fam.Get('id', ''));
    end;
    for i := 0 to Fams.Count - 1 do
    begin
      if not (Fams.Items[i] is TJSONObject) then
        Continue;
      Fam := TJSONObject(Fams.Items[i]);
      Match := Fam.Find('match', jtArray) as TJSONArray;
      if Match = nil then
        Continue;
      for j := 0 to Match.Count - 1 do
      begin
        Alias := LowerCase(Trim(Match.Items[j].AsString));
        if (Alias <> '') and AliasAtTokenStart(S, Alias) and (Length(Alias) > BestLen) then
        begin
          BestLen := Length(Alias);
          BestId := Fam.Get('id', '');
        end;
      end;
    end;
    Result := BestId;
  finally
    Data.Free;
  end;
end;

{ "external" when the family of Model declares "egress": "external" in the table; '' otherwise }
function FamilyEgress(const Model, FamilyTable: string): string;
var
  Fam: string;
  Data: TJSONData;
  Fams: TJSONArray;
  i: Integer;
begin
  Result := '';
  Fam := ModelFamily(Model, FamilyTable);
  if Fam = '' then
    Exit;
  Data := nil;
  try
    try
      Data := GetJSON(FamilyTable);
    except
      Exit;
    end;
    if not (Data is TJSONObject) then
      Exit;
    Fams := TJSONObject(Data).Find('families', jtArray) as TJSONArray;
    if Fams = nil then
      Exit;
    for i := 0 to Fams.Count - 1 do
      if (Fams.Items[i] is TJSONObject) and (TJSONObject(Fams.Items[i]).Get('id', '') = Fam) then
        Exit(LowerCase(TJSONObject(Fams.Items[i]).Get('egress', '')));
  finally
    Data.Free;
  end;
end;

function SelectDifferentFamily(const Confirmer, FamilyTable: string; const Profiles: TProfileList;
  AllowExternal: Boolean; out Chosen, Err: string): Boolean;
var
  CIdx, i: Integer;
  CFam, Fam: string;
  SawExternal: Boolean;
begin
  Chosen := '';
  Err := '';
  Result := False;
  SawExternal := False;
  CIdx := FindProfile(Confirmer, Profiles);
  if (CIdx < 0) or (ModelFamily(Profiles[CIdx].Model, FamilyTable) = '') then
  begin
    Err := 'família do confirmador desconhecida';
    Exit;
  end;
  CFam := ModelFamily(Profiles[CIdx].Model, FamilyTable);
  if AllowExternal then
    for i := 0 to High(Profiles) do
    begin
      if Profiles[i].Name = Confirmer then
        Continue;
      if not ProfileIsExternal(Profiles[i].Name, Profiles) then
        Continue;
      Fam := ModelFamily(Profiles[i].Model, FamilyTable);
      if (Fam <> '') and (Fam <> CFam) then
      begin
        Chosen := Profiles[i].Name;
        Exit(True);
      end;
    end;
  for i := 0 to High(Profiles) do
  begin
    if Profiles[i].Name = Confirmer then
      Continue;
    Fam := ModelFamily(Profiles[i].Model, FamilyTable);
    if (Fam = '') or (Fam = CFam) then
      Continue;
    if ProfileIsExternal(Profiles[i].Name, Profiles) then
    begin
      SawExternal := True;
      Continue;
    end;
    Chosen := Profiles[i].Name;
    Exit(True);
  end;
  if SawExternal then
    Err := 'egress externo não autorizado'
  else
    Err := 'mesma família';
end;

{ Run is true only when a different known family was chosen. A claim that was
  not CONFIRMED is skipped and keeps its kind. A CONFIRMED claim with no valid
  second opinion becomes UNVERIFIABLE and names the reason. }
function SecondOpinionDecisionAt(const StageProfile, PriorKind, Confirmer, FamilyTable: string;
  const Profiles: TProfileList; AllowExternal: Boolean;
  out Chosen, Kind, Note: string): Boolean;
var
  Err: string;
begin
  Chosen := '';
  Kind := PriorKind;
  Note := '';
  Result := False;
  if PriorKind <> 'CONFIRMED' then
    Exit;
  if SelectSecondOpinion(StageProfile, Confirmer, FamilyTable, Profiles, AllowExternal, Chosen, Err) then
    Exit(True);
  Kind := 'UNVERIFIABLE';
  Note := Err;
end;

function SecondOpinionDecision(const PriorKind, Confirmer, FamilyTable: string;
  const Profiles: TProfileList; AllowExternal: Boolean;
  out Chosen, Kind, Note: string): Boolean;
begin
  Result := SecondOpinionDecisionAt('', PriorKind, Confirmer, FamilyTable, Profiles, AllowExternal,
    Chosen, Kind, Note);
end;

procedure SetPhasedFamilyTable(const Table: string);
begin
  GFamilyTable := Table;
end;

procedure SetPhasedCliRun(On: Boolean);
begin
  GPhasedCliRun := On;
end;

{ docs/desenho/5.12.md, contract 1: the table decides egress, so a table that cannot be trusted
  whole is no table. The first reason found, in the order of the design. }
function ValidateFamilyTable(const Table: string; out Reason: string): Boolean;
var
  Data, Sch, Item, Names: TJSONData;
  Fams: TJSONArray;
  Fam: TJSONObject;
  Seen: TStringList;
  i, k, Count: Integer;
  Id, Key, Shown: string;
  Bad: Boolean;

  function NamesOk(const Field: string; out N: Integer): Boolean;
  var
    j: Integer;
    L: TJSONData;
  begin
    N := 0;
    L := Fam.Find(Field);
    if L = nil then
      Exit(True);
    if not (L is TJSONArray) then
      Exit(False);
    for j := 0 to TJSONArray(L).Count - 1 do
    begin
      if (TJSONArray(L).Items[j].JSONType <> jtString) or (KpJsonValueUtf8(TJSONArray(L).Items[j]) = '') then
        Exit(False);
      Inc(N);
    end;
    Result := True;
  end;

begin
  Result := False;
  Reason := '';
  if Trim(Table) = '' then
  begin
    Reason := 'vazia';
    Exit;
  end;
  Data := nil;
  try
    try
      Data := KpJsonParseUtf8(Table);
    except
      Data := nil;
    end;
    if Data = nil then
    begin
      Reason := 'JSON inválido';
      Exit;
    end;
    if not (Data is TJSONObject) then
    begin
      Reason := 'raiz não é objeto';
      Exit;
    end;
    Sch := TJSONObject(Data).Find('schema');
    if (Sch = nil) or (Sch.JSONType <> jtNumber) or (TJSONNumber(Sch).NumberType <> ntInteger) or
      (Sch.AsInteger <> 1) then
    begin
      Reason := 'schema diferente de 1';
      Exit;
    end;
    Item := TJSONObject(Data).Find('families');
    if not (Item is TJSONArray) then
    begin
      Reason := 'families ausente ou não é lista';
      Exit;
    end;
    Fams := TJSONArray(Item);
    if Fams.Count = 0 then
    begin
      Reason := 'families vazia';
      Exit;
    end;
    Seen := TStringList.Create;
    try
      for i := 0 to Fams.Count - 1 do
      begin
        if not (Fams.Items[i] is TJSONObject) then
        begin
          Reason := 'família ' + IntToStr(i) + ' não é objeto';
          Exit;
        end;
        Fam := TJSONObject(Fams.Items[i]);
        Item := Fam.Find('id');
        Id := '';
        if (Item <> nil) and (Item.JSONType = jtString) then
          Id := Trim(KpJsonValueUtf8(Item));
        if Id = '' then
        begin
          Reason := 'família ' + IntToStr(i) + ' sem id';
          Exit;
        end;
        Shown := SanitizeOneLine(Id, 64);
        Key := LowerCase(Id);
        if Seen.IndexOf(Key) >= 0 then
        begin
          Reason := 'id repetido: ' + SanitizeOneLine(Key, 64);
          Exit;
        end;
        Seen.Add(Key);
        Bad := not NamesOk('match', k);
        Count := k;
        if not Bad then
        begin
          Bad := not NamesOk('exact', k);
          Count := Count + k;
        end;
        if Bad then
        begin
          Reason := 'família ' + Shown + ': match/exact inválido';
          Exit;
        end;
        if Count = 0 then
        begin
          Reason := 'família ' + Shown + ' sem nomes';
          Exit;
        end;
        Names := Fam.Find('egress');
        if (Names <> nil) and ((Names.JSONType <> jtString) or (KpJsonValueUtf8(Names) <> 'external')) then
        begin
          Reason := 'família ' + Shown + ': egress inválido';
          Exit;
        end;
      end;
    finally
      Seen.Free;
    end;
    Result := True;
  finally
    Data.Free;
  end;
end;

{ The table decides family and egress, so it comes from the KP that runs, the same root as the
  default matrix: the binary's RepoDir, else the repo of Argv0. Never from the reviewed checkout,
  whose PR could otherwise rewrite the table it is reviewed with. No variable overrides it. }
function LoadInstalledFamilyTable(const RepoDir, Argv0: string; out Path, Reason: string): string;
var
  Rel, Why: string;
  SL: TStringList;

  function Exists(const P: string): Boolean;
  begin
    Result := FileExists(P) or DirectoryExists(P);
  end;

begin
  Result := '';
  Reason := '';
  Rel := 'templates' + DirectorySeparator + 'kp-review-phased' + DirectorySeparator + 'model-families.json';
  Path := IncludeTrailingPathDelimiter(RepoDir) + Rel;
  { only an absent file falls back: an invalid one is never replaced by another that passes (5.12) }
  if not Exists(Path) and (Argv0 <> '') then
    Path := IncludeTrailingPathDelimiter(ResolveRepoRoot(Argv0)) + Rel;
  if not Exists(Path) then
  begin
    Reason := 'ausente';
    Exit;
  end;
  SL := TStringList.Create;
  try
    try
      if DirectoryExists(Path) then
        raise Exception.Create('directory');
      SL.LoadFromFile(Path);
      Result := SL.Text;
    except
      Reason := 'ilegível';
      Exit('');
    end;
  finally
    SL.Free;
  end;
  if not ValidateFamilyTable(Result, Why) then
  begin
    Reason := 'inválida (' + Why + ')';
    Result := '';
  end;
end;

{ docs/desenho/5.12.md, contract 3: every entry that may call a model loads the installed table first
  and refuses without it, before any process (harness, kp-acp, gh, kp-diff-prep, kp-recon) runs. }
function RequireFamilyTable(const RepoDir, Argv0: string; var TextErr: string;
  out ExitCode: Integer): Boolean;
begin
  ExitCode := 0;
  SetPhasedFamilyTable(LoadInstalledFamilyTable(RepoDir, Argv0, GFamilyTablePath, GFamilyTableWhy));
  Result := GFamilyTable <> '';
  if not Result then
  begin
    TextErr := TextErr + 'kp-review-phased: tabela de famílias ' + GFamilyTableWhy + ' na instalação do KP: ' +
      GFamilyTablePath + '; nenhuma chamada ao modelo foi feita (ADR-0019)' + LineEnding;
    SetPhasedRefusal(RefFamilyTable);
    ExitCode := ExitPhasedFail;
  end;
end;

{ docs/desenho/5.5.md, contract 6: a second opinion pointed at one profile by the matrix uses only
  that profile, under the same family and egress rules; without it, the selection of before. }
function SelectSecondOpinion(const StageProfile, Confirmer, FamilyTable: string;
  const Profiles: TProfileList; AllowExternal: Boolean; out Chosen, Err: string): Boolean;
var
  Idx, CIdx: Integer;
  Fam, CFam: string;
begin
  if StageProfile = '' then
    Exit(SelectDifferentFamily(Confirmer, FamilyTable, Profiles, AllowExternal, Chosen, Err));
  Chosen := '';
  Err := '';
  Result := False;
  Idx := FindProfile(StageProfile, Profiles);
  if Idx < 0 then
  begin
    Err := 'perfil da segunda opinião desconhecido';
    Exit;
  end;
  Fam := ModelFamily(Profiles[Idx].Model, FamilyTable);
  if Fam = '' then
  begin
    Err := 'família da segunda opinião desconhecida';
    Exit;
  end;
  CIdx := FindProfile(Confirmer, Profiles);
  if CIdx < 0 then
    CFam := ''
  else
    CFam := ModelFamily(Profiles[CIdx].Model, FamilyTable);
  if CFam = '' then
  begin
    Err := 'família do confirmador desconhecida';
    Exit;
  end;
  if Fam = CFam then
  begin
    Err := 'mesma família';
    Exit;
  end;
  if ProfileIsExternal(StageProfile, Profiles) and not AllowExternal then
  begin
    Err := 'egress externo não autorizado';
    Exit;
  end;
  Chosen := Profiles[Idx].Name;
  Result := True;
end;

end.
