unit kpinference;

{$mode objfpc}{$H+}

{ Inference substrate probe (#205, #247). Harness-agnostic: Ollama /api/ps, optional
  OpenAI-compatible /v1/models, or KP_INFERENCE_FIXTURE for hermetic tests.
  Auto probes only loopback/private hosts (#261 egress consent). }

interface

uses
  fpjson;

function ProbeInference: TJSONObject;
function OllamaProbeBase(const Raw: string): string;
function InferencePreflightBlock(const Inf: TJSONObject; out Reason, Warn: string): Boolean;
function IsLocalInferenceProbeHost(const Host: string): Boolean;
function ProbeHostFromURL(const URL: string): string;

implementation

uses
  Classes, SysUtils, jsonparser, kpcommon;

const
  NonLocalNote =
    'non-local endpoint not probed (external egress needs consent)';

function TrimTrailingSlash(const S: string): string;
begin
  Result := S;
  while (Length(Result) > 0) and (Result[Length(Result)] = '/') do
    Delete(Result, Length(Result), 1);
end;

function HasSuffix(const S, Suffix: string): Boolean;
begin
  Result := (Length(S) >= Length(Suffix)) and
    (Copy(S, Length(S) - Length(Suffix) + 1, Length(Suffix)) = Suffix);
end;

function OllamaProbeBase(const Raw: string): string;
const
  ChatSuffix = '/v1/chat/completions';
  V1Suffix = '/v1';
begin
  Result := TrimTrailingSlash(Trim(Raw));
  if HasSuffix(Result, ChatSuffix) then
  begin
    Delete(Result, Length(Result) - Length(ChatSuffix) + 1, Length(ChatSuffix));
    Result := TrimTrailingSlash(Result);
  end
  else if HasSuffix(Result, V1Suffix) then
  begin
    Delete(Result, Length(Result) - Length(V1Suffix) + 1, Length(V1Suffix));
    Result := TrimTrailingSlash(Result);
  end;
end;

function ProbeHostFromURL(const URL: string): string;
var
  U, Rest, P, BracketEnd: Integer;
  L: string;
begin
  Result := '';
  L := LowerCase(Trim(URL));
  U := Pos('://', L);
  if U = 0 then
    Exit;
  Rest := U + 3;
  if (Rest <= Length(L)) and (L[Rest] = '[') then
  begin
    BracketEnd := Rest + 1;
    while (BracketEnd <= Length(L)) and (L[BracketEnd] <> ']') do
      Inc(BracketEnd);
    if (BracketEnd <= Length(L)) and (L[BracketEnd] = ']') then
    begin
      Result := Copy(L, Rest + 1, BracketEnd - Rest - 1);
      Exit;
    end;
  end;
  P := Rest;
  while (P <= Length(L)) and (L[P] <> '/') and (L[P] <> ':') and (L[P] <> '?') do
    Inc(P);
  Result := Copy(L, Rest, P - Rest);
end;

function ParseIPv4Octets(const Host: string; out A, B, C, D: Integer): Boolean;
var
  Parts: TStringList;
begin
  A := 0;
  B := 0;
  C := 0;
  D := 0;
  Parts := TStringList.Create;
  try
    Parts.Delimiter := '.';
    Parts.StrictDelimiter := True;
    Parts.DelimitedText := Host;
    if Parts.Count <> 4 then
      Exit(False);
    A := StrToIntDef(Parts[0], -1);
    B := StrToIntDef(Parts[1], -1);
    C := StrToIntDef(Parts[2], -1);
    D := StrToIntDef(Parts[3], -1);
    Result := (A >= 0) and (A <= 255) and (B >= 0) and (B <= 255) and
      (C >= 0) and (C <= 255) and (D >= 0) and (D <= 255);
  finally
    Parts.Free;
  end;
end;

function IsLocalInferenceProbeHost(const Host: string): Boolean;
var
  H: string;
  A, B, C, D: Integer;
begin
  H := LowerCase(Trim(Host));
  if H = '' then
    Exit(False);
  if (H = 'localhost') or HasSuffix(H, '.local') then
    Exit(True);
  if (H = '::1') or (Pos('fe80:', H) = 1) then
    Exit(True);
  if ParseIPv4Octets(H, A, B, C, D) then
  begin
    if A = 127 then
      Exit(True);
    if A = 10 then
      Exit(True);
    if (A = 172) and (B >= 16) and (B <= 31) then
      Exit(True);
    if (A = 192) and (B = 168) then
      Exit(True);
    Exit(False);
  end;
  Exit(False);
end;

function IsLocalInferenceURL(const URL: string): Boolean;
var
  Host: string;
begin
  Host := ProbeHostFromURL(URL);
  if Host = '' then
    Exit(False);
  Result := IsLocalInferenceProbeHost(Host);
end;

procedure LogHttpAttempt(const URL: string);
var
  LogPath: string;
  SL: TStringList;
begin
  LogPath := Trim(KpGetenv('KP_INFERENCE_HTTP_LOG'));
  if LogPath = '' then
    Exit;
  SL := TStringList.Create;
  try
    if FileExists(LogPath) then
      SL.LoadFromFile(LogPath);
    SL.Add(URL);
    SL.SaveToFile(LogPath);
  finally
    SL.Free;
  end;
end;

function HttpGet(const URL: string; out Body: string): Boolean;
var
  Code: Integer;
begin
  Body := '';
  if not IsLocalInferenceURL(URL) then
    Exit(False);
  LogHttpAttempt(URL);
  if Which('curl') = '' then
    Exit(False);
  Result := RunCaptureWhich('curl', ['-fsS', '--max-time', '3', URL], 5000, Body, Code)
    and (Code = 0);
end;

function LoadFixture(const Path: string): TJSONObject;
var
  SL: TStringList;
  Data: TJSONData;
begin
  Result := nil;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Data := GetJSON(SL.Text);
    if Data is TJSONObject then
      Result := TJSONObject(Data)
    else
      Data.Free;
  finally
    SL.Free;
  end;
end;

procedure AddNulls(Obj: TJSONObject);
begin
  Obj.Add('slots_total', TJSONNull.Create);
  Obj.Add('slots_busy', TJSONNull.Create);
  Obj.Add('queue_depth', TJSONNull.Create);
end;

procedure AddReachableField(Obj: TJSONObject; const State: Integer);
begin
  { 0 = false, 1 = true, 2 = null (not probed) }
  if State = 2 then
    Obj.Add('reachable', TJSONNull.Create)
  else
    Obj.Add('reachable', State = 1);
end;

function FirstModelName(Obj: TJSONObject): string;
var
  D: TJSONData;
begin
  Result := '';
  D := Obj.Find('name');
  if (D <> nil) and not (D is TJSONNull) then
    Result := D.AsString;
  if Result <> '' then
    Exit;
  D := Obj.Find('model');
  if (D <> nil) and not (D is TJSONNull) then
    Result := D.AsString;
  if Result <> '' then
    Exit;
  D := Obj.Find('id');
  if (D <> nil) and not (D is TJSONNull) then
    Result := D.AsString;
end;

function ReadCtx(Obj: TJSONObject; out Ctx: Integer): Boolean;
var
  D: TJSONData;
begin
  Result := False;
  Ctx := 0;
  D := Obj.Find('context_length');
  if (D = nil) or (D is TJSONNull) then
    D := Obj.Find('num_ctx');
  if (D = nil) or (D is TJSONNull) then
    Exit;
  Ctx := D.AsInteger;
  Result := True;
end;

function ProbeOllamaHTTP(const Base: string; out Model: string; out HasCtx: Boolean;
  out Ctx: Integer; out Notes: string; out HttpOk: Boolean): Boolean;
var
  Body: string;
  Data, Models: TJSONData;
  Obj: TJSONObject;
  URL: string;
begin
  Model := '';
  HasCtx := False;
  Ctx := 0;
  Notes := '';
  HttpOk := False;
  URL := TrimTrailingSlash(Base) + '/api/ps';
  if not IsLocalInferenceURL(URL) then
  begin
    Notes := NonLocalNote;
    Exit(False);
  end;
  Result := HttpGet(URL, Body);
  if not Result then
    Exit;
  HttpOk := True;
  try
    Data := GetJSON(Body);
  except
    Notes := 'ollama /api/ps was not JSON';
    Exit;
  end;
  try
    if not (Data is TJSONObject) then
    begin
      Notes := 'ollama /api/ps was not an object';
      Exit;
    end;
    Models := TJSONObject(Data).Find('models');
    if (Models is TJSONArray) and (TJSONArray(Models).Count > 0) and
      (TJSONArray(Models).Items[0] is TJSONObject) then
    begin
      Obj := TJSONObject(TJSONArray(Models).Items[0]);
      Model := FirstModelName(Obj);
      HasCtx := ReadCtx(Obj, Ctx);
    end;
  finally
    Data.Free;
  end;
  Result := True;
  if Model = '' then
    Notes := 'no model loaded';
  if not HasCtx then
  begin
    if Notes <> '' then
      Notes := Notes + '; ';
    Notes := Notes + 'num_ctx_loaded not exposed by this adapter';
  end;
  if Notes <> '' then
    Notes := Notes + '; ';
  Notes := Notes + 'slots unknown for this backend adapter';
end;

function ProbeOpenAIHTTP(const Base: string; out Model, Notes: string;
  out HttpOk: Boolean): Boolean;
var
  Body, URL: string;
  Data, Arr: TJSONData;
begin
  Model := '';
  Notes := 'num_ctx_loaded not exposed by this adapter; slots unknown for this backend adapter';
  HttpOk := False;
  URL := TrimTrailingSlash(Base) + '/v1/models';
  if not IsLocalInferenceURL(URL) then
  begin
    Notes := NonLocalNote;
    Exit(False);
  end;
  Result := HttpGet(URL, Body);
  if not Result then
    Exit;
  HttpOk := True;
  try
    Data := GetJSON(Body);
  except
    Result := False;
    Notes := 'openai-compat /v1/models was not JSON';
    Exit;
  end;
  try
    if Data is TJSONObject then
      Arr := TJSONObject(Data).Find('data')
    else
      Arr := nil;
    if (Arr is TJSONArray) and (TJSONArray(Arr).Count > 0) and
      (TJSONArray(Arr).Items[0] is TJSONObject) then
      Model := FirstModelName(TJSONObject(TJSONArray(Arr).Items[0]));
  finally
    Data.Free;
  end;
  Result := True;
end;

function OpenAICompatBaseFromEnv: string;
begin
  Result := Trim(KpGetenv('KP_OPENAI_BASE_URL'));
  if Result <> '' then
    Exit;
  Result := OllamaProbeBase(Trim(KpGetenv('KP_OLLAMA_URL')));
  if Result = '' then
    Result := OllamaProbeBase(Trim(KpGetenv('OLLAMA_URL')));
end;

function OllamaBaseFromEnv: string;
begin
  Result := Trim(KpGetenv('KP_OLLAMA_URL'));
  if Result = '' then
    Result := Trim(KpGetenv('OLLAMA_URL'));
  if Result = '' then
    Result := 'http://127.0.0.1:11434';
  Result := OllamaProbeBase(Result);
end;

function BackendModeFromEnv: string;
begin
  Result := LowerCase(Trim(KpGetenv('KP_INFERENCE_BACKEND')));
  if Result = '' then
    Result := 'auto';
end;

function BuildResult(const Backend, Endpoint: string; ReachState: Integer;
  const Model: string; HasCtx: Boolean; Ctx: Integer; const Notes: string): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('backend', Backend);
  Result.Add('endpoint', Endpoint);
  AddReachableField(Result, ReachState);
  if Model = '' then
    Result.Add('model', TJSONNull.Create)
  else
    Result.Add('model', Model);
  if HasCtx then
    Result.Add('num_ctx_loaded', Ctx)
  else
    Result.Add('num_ctx_loaded', TJSONNull.Create);
  AddNulls(Result);
  Result.Add('notes', Notes);
end;

function ProbeInference: TJSONObject;
var
  Fix, Mode, OllamaBase, OpenBase, Model, Notes, Backend: string;
  HasCtx: Boolean;
  Ctx: Integer;
  HttpOk: Boolean;
  OllamaLocal: Boolean;
  TriedNonLocal: Boolean;
begin
  Fix := Trim(KpGetenv('KP_INFERENCE_FIXTURE'));
  if (Fix <> '') and FileExists(Fix) then
  begin
    Result := LoadFixture(Fix);
    if Result <> nil then
      Exit;
  end;

  Mode := BackendModeFromEnv;
  OllamaBase := OllamaBaseFromEnv;
  OpenBase := OpenAICompatBaseFromEnv;
  TriedNonLocal := False;

  OllamaLocal := IsLocalInferenceURL(TrimTrailingSlash(OllamaBase) + '/api/ps');
  if (Mode = 'openai-compat') or (Mode = 'llama-server') then
  begin
    if OpenBase = '' then
      OpenBase := OllamaBase;
    if not IsLocalInferenceURL(TrimTrailingSlash(OpenBase) + '/v1/models') then
      Exit(BuildResult('unknown', TrimTrailingSlash(OpenBase), 2, '', False, 0, NonLocalNote));
    if ProbeOpenAIHTTP(OpenBase, Model, Notes, HttpOk) and HttpOk then
    begin
      if Mode = 'llama-server' then
        Backend := 'llama-server'
      else
        Backend := 'openai-compat';
      Exit(BuildResult(Backend, TrimTrailingSlash(OpenBase), 1, Model, False, 0, Notes));
    end;
    if Notes = '' then
      Notes := 'endpoint unreachable';
    Exit(BuildResult('unknown', TrimTrailingSlash(OpenBase), 0, '', False, 0, Notes));
  end;

  if Mode = 'ollama' then
  begin
    if not OllamaLocal then
      Exit(BuildResult('unknown', OllamaBase, 2, '', False, 0, NonLocalNote));
    if ProbeOllamaHTTP(OllamaBase, Model, HasCtx, Ctx, Notes, HttpOk) and HttpOk then
      Exit(BuildResult('ollama', OllamaBase, 1, Model, HasCtx, Ctx, Notes));
    if Notes = '' then
      Notes := 'endpoint unreachable';
    Exit(BuildResult('ollama', OllamaBase, 0, '', False, 0, Notes));
  end;

  { auto }
  if OllamaLocal then
  begin
    if ProbeOllamaHTTP(OllamaBase, Model, HasCtx, Ctx, Notes, HttpOk) and HttpOk then
      Exit(BuildResult('ollama', OllamaBase, 1, Model, HasCtx, Ctx, Notes));
  end
  else
    TriedNonLocal := True;

  if OpenBase = '' then
    OpenBase := OllamaBase;
  if IsLocalInferenceURL(TrimTrailingSlash(OpenBase) + '/v1/models') then
  begin
    if ProbeOpenAIHTTP(OpenBase, Model, Notes, HttpOk) and HttpOk then
      Exit(BuildResult('openai-compat', TrimTrailingSlash(OpenBase), 1, Model, False, 0, Notes));
  end
  else
    TriedNonLocal := True;

  if TriedNonLocal and (not OllamaLocal) and (OpenBase <> '') and
    (not IsLocalInferenceURL(TrimTrailingSlash(OpenBase) + '/v1/models')) then
    Exit(BuildResult('unknown', TrimTrailingSlash(OpenBase), 2, '', False, 0, NonLocalNote));

  Backend := 'unknown';
  if Notes = '' then
    Notes := 'endpoint unreachable';
  Exit(BuildResult(Backend, OllamaBase, 0, '', False, 0, Notes));
end;

function IsNullField(const Inf: TJSONObject; const Name: string): Boolean;
var
  D: TJSONData;
begin
  D := Inf.Find(Name);
  Result := (D = nil) or (D is TJSONNull);
end;

function InferencePreflightBlock(const Inf: TJSONObject; out Reason, Warn: string): Boolean;
var
  Busy, Total, Reach: TJSONData;
begin
  Reason := '';
  Warn := '';
  Result := True;
  if Inf = nil then
  begin
    Reason := 'inference probe missing';
    Exit;
  end;
  Reach := Inf.Find('reachable');
  if (Reach = nil) or (Reach is TJSONNull) then
  begin
    if not IsNullField(Inf, 'notes') then
      Reason := Inf.Find('notes').AsString
    else
      Reason := NonLocalNote;
    Exit;
  end;
  if not Reach.AsBoolean then
  begin
    if not IsNullField(Inf, 'notes') then
      Reason := Inf.Find('notes').AsString
    else
      Reason := 'endpoint unreachable';
    Exit;
  end;
  if not IsNullField(Inf, 'slots_busy') and not IsNullField(Inf, 'slots_total') then
  begin
    Busy := Inf.Find('slots_busy');
    Total := Inf.Find('slots_total');
    if (Total.AsInteger > 0) and (Busy.AsInteger >= Total.AsInteger) then
    begin
      Reason := 'inference slots full';
      Exit;
    end;
  end;
  Result := False;
  if IsNullField(Inf, 'num_ctx_loaded') then
    Warn := 'num_ctx_loaded is null; backend adapter did not report a resident context';
end;

end.
