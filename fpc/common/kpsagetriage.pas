unit kpsagetriage;

{$mode objfpc}{$H+}
{$codepage utf8}

{ kp-sage-triage — opt-in Sage Remora (external repo) with silent embedded fallback (#149 / #169). }

interface

uses
  Classes, SysUtils;

const
  ExitSageUsage = 2;

function RunSageTriage(const Argv: array of string; const StdInText, BinPath: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;

implementation

uses
  DateUtils, fpjson, jsonparser, kpcommon, kpremoraclient;

function CompactSorted(Data: TJSONData): string; forward;

function CompactSortedObj(Obj: TJSONObject): string;
var
  Names: TStringList;
  i: Integer;
  Key: string;
begin
  Names := TStringList.Create;
  try
    Names.Sorted := True;
    for i := 0 to Obj.Count - 1 do
      Names.Add(Obj.Names[i]);
    Result := '{';
    for i := 0 to Names.Count - 1 do
    begin
      if i > 0 then
        Result := Result + ',';
      Key := Names[i];
      Result := Result + '"' + JsonEscape(Key) + '":' + CompactSorted(Obj.Find(Key));
    end;
    Result := Result + '}';
  finally
    Names.Free;
  end;
end;

function CompactSortedArr(Arr: TJSONArray): string;
var
  i: Integer;
begin
  Result := '[';
  for i := 0 to Arr.Count - 1 do
  begin
    if i > 0 then
      Result := Result + ',';
    Result := Result + CompactSorted(Arr.Items[i]);
  end;
  Result := Result + ']';
end;

function CompactSorted(Data: TJSONData): string;
begin
  if Data = nil then
    Exit('null');
  if Data is TJSONObject then
    Exit(CompactSortedObj(TJSONObject(Data)));
  if Data is TJSONArray then
    Exit(CompactSortedArr(TJSONArray(Data)));
  Result := Data.AsJSON;
end;

function JsonStr(Obj: TJSONObject; const Name: string): string;
var
  D: TJSONData;
begin
  Result := '';
  if Obj = nil then
    Exit;
  D := Obj.Find(Name);
  if Assigned(D) and not (D is TJSONNull) then
    Result := D.AsString;
end;

function EmbeddedTriage(Finding: TJSONObject; const LabelText: string): TJSONObject;
var
  Level, Message, Summary, Action: string;
  HasCve, Recommend: Boolean;
  Cve: TJSONData;
begin
  Level := LowerCase(JsonStr(Finding, 'level'));
  Cve := Finding.Find('cve_id');
  HasCve := Assigned(Cve) and not (Cve is TJSONNull) and (Cve.AsString <> '');
  Recommend := (Level = 'error') or (Level = 'critical') or (Level = 'high') or HasCve;
  Message := JsonStr(Finding, 'message');
  if Message = '' then
    Message := JsonStr(Finding, 'evidence_verbatim');
  if Recommend then
    Action := 'escalar deep-test'
  else
    Action := 'monitorar';
  if Trim(Message) = '' then
    Summary := 'julgamento embarcado: ' + Action
  else
    Summary := 'julgamento embarcado: ' + Action + ' - ' + Message;
  Result := TJSONObject.Create;
  Result.Add('triage_source', 'embedded');
  Result.Add('triage_label', LabelText);
  Result.Add('finding', Finding.Clone);
  Result.Add('recommend_deep_test', Recommend);
  Result.Add('summary', Summary);
  Result.Add('sage_response', TJSONNull.Create);
end;

function MapFindingToL1(Finding: TJSONObject): TJSONObject;
var
  Level, CveId, Loc, Pattern, Sensitivity: string;
begin
  Level := LowerCase(JsonStr(Finding, 'level'));
  CveId := Trim(JsonStr(Finding, 'cve_id'));
  Loc := JsonStr(Finding, 'location');
  if Loc = '' then
    Loc := JsonStr(Finding, 'port');
  if CveId <> '' then
    Pattern := 'cve-match'
  else
    Pattern := 'unrecognized';
  if (Level = 'critical') or (Level = 'high') or (Level = 'error') then
    Sensitivity := 'high'
  else if Level = 'medium' then
    Sensitivity := 'medium'
  else
    Sensitivity := 'low';
  Result := TJSONObject.Create;
  Result.Add('finding_id', JsonStr(Finding, 'finding_id'));
  Result.Add('pattern', Pattern);
  Result.Add('sensitivity', Sensitivity);
  if CveId <> '' then
    Result.Add('norm_tag', CveId);
  if Loc <> '' then
    Result.Add('location', Loc);
end;

function SageConfigured: Boolean;
begin
  Result := RemoraLicenseConfigured;
end;

function TrySage(const BinPath: string; Finding: TJSONObject): TJSONObject;
var
  Persona, Combined, RequestBody, Verdict, Reason: string;
  L1Finding, Manifest: TJSONObject;
  FindingsArr: TJSONArray;
  SageResp: TJSONObject;
  Recommend: Boolean;
  Code: Integer;
  Parsed: Boolean;
begin
  Result := nil;
  L1Finding := MapFindingToL1(Finding);
  FindingsArr := TJSONArray.Create;
  FindingsArr.Add(L1Finding);
  Manifest := TJSONObject.Create;
  try
    Manifest.Add('kind', 'metadata_manifest');
    Manifest.Add('plane', 'L1');
    Manifest.Add('findings', FindingsArr);
    RequestBody := Manifest.AsJSON;
  finally
    Manifest.Free;
  end;

  Persona := Trim(KpGetenv('KP_SAGE_PERSONA'));
  if Persona = '' then
    Persona := 'security-recon';

  if not InvokeRemora(BinPath, RequestBody, Persona, Combined, Code) then
    Exit;
  Combined := Trim(Combined);
  if (Code <> 0) or (Combined = '') then
    Exit;
  try
    SageResp := GetJSON(Combined) as TJSONObject;
  except
    Exit;
  end;
  if SageResp = nil then
    Exit;
  try
    Parsed := ParseRemoraFirstDecision(SageResp, Verdict, Reason, Recommend);
    if not Parsed then
      Exit;
    if Reason = '' then
      Reason := 'triagem Sage (' + Verdict + ')';
    Result := TJSONObject.Create;
    Result.Add('triage_source', 'sage-real');
    Result.Add('triage_label', 'triagem Sage (bestiário, security-recon)');
    Result.Add('finding', Finding.Clone);
    Result.Add('recommend_deep_test', Recommend);
    Result.Add('summary', Reason);
    Result.Add('sage_response', SageResp);
  except
    SageResp.Free;
    Result := nil;
    raise;
  end;
end;

function RunSageTriage(const Argv: array of string; const StdInText, BinPath: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  i: Integer;
  Data: TJSONData;
  Finding, OutObj: TJSONObject;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  for i := 0 to High(Argv) do
    if (Argv[i] = '-h') or (Argv[i] = '--help') then
    begin
      TextErr := 'uso: kp-sage-triage < achado.json' + LineEnding +
        'Saída: JSON de triagem no stdout (embedded ou sage-real).' + LineEnding +
        'Configure KP_SAGE_LICENSE_JWT_FILE (ou license.jwt canônico) para opt-in Sage Remora.' +
        LineEnding;
      Exit;
    end;

  if Trim(StdInText) = '' then
  begin
    TextErr := 'kp-sage-triage: stdin vazio — esperado JSON do achado' + LineEnding;
    ExitCode := ExitSageUsage;
    Exit(False);
  end;
  try
    Data := GetJSON(StdInText);
  except
    on E: Exception do
    begin
      TextErr := Format('kp-sage-triage: JSON inválido no stdin: %s', [E.Message]) + LineEnding;
      ExitCode := ExitSageUsage;
      Exit(False);
    end;
  end;
  if not (Data is TJSONObject) then
  begin
    Data.Free;
    TextErr := 'kp-sage-triage: stdin deve ser um objeto JSON' + LineEnding;
    ExitCode := ExitSageUsage;
    Exit(False);
  end;
  Finding := TJSONObject(Data);
  try
    if not SageConfigured then
      OutObj := EmbeddedTriage(Finding, 'julgamento embarcado (Sage não configurado)')
    else
    begin
      OutObj := TrySage(BinPath, Finding);
      if OutObj = nil then
        OutObj := EmbeddedTriage(Finding, 'julgamento embarcado (Sage indisponível)');
    end;
    try
      TextOut := OutObj.FormatJSON;
      if (Length(TextOut) > 0) and (TextOut[Length(TextOut)] <> #10) then
        TextOut := TextOut + LineEnding;
    finally
      OutObj.Free;
    end;
  finally
    Finding.Free;
  end;
end;

end.
