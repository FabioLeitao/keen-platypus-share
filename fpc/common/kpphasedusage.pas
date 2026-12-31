unit kpphasedusage;

{$mode objfpc}{$H+}

{ Model and tokens of each call: the zero session store and the join with the proxy log (ADR-0019).
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, kpphasedclaims, kpphasedprofiles;

type
  { keen-platypus#465: what the provider_usage lines of the harness session say about one call }
  TSessionUsage = record
    Models: TStrArr;     { resolvedModel values, in order, without repeats }
    HaveUsage: Boolean;  { at least one valid provider_usage line }
    PromptTok, CompTok, CachedTok, TotalTok: Integer;
    LogLine: string;     { '' or one line for the call log; never a raw line of the file }
  end;

  { one row of the proxy log (FreeLLMAPI `requests`), safe columns only }
  TProxyRow = record
    Id: Int64;
    EndSec: Int64;     { created_at in Unix seconds, UTC: the END of the request }
    LatencyMs: Int64;
    Status, Platform, ModelId, ServedModel: string;
    InTok, OutTok: Int64;
  end;
  TProxyRows = array of TProxyRow;

  { the model of one call and where the value came from (session > proxy > alias) }
  TCallModel = record
    ModelRequested: string;
    ModelAlias: string;
    ModelSource: string;  { session | proxy | alias }
    ProxyJoin: string;    { not_consulted | off | matched | ambiguous | no_match | unavailable }
    ModelsResponded: TStrArr;
    ProvidersResponded: TStrArr;
  end;

  { one harness call of the run, for calls[] }
  TCallRecord = record
    LabelText: string;
    Secs: Integer;
    SkillLoaded: Boolean;
    Profile: string;
    SessionId: string;
    Model: TCallModel;
    UsageSource: string;  { session_events | transport | none }
    PromptTok, CompTok, CachedTok, TotalTok: Integer;
    Ok: Boolean;          { 5.24: answered within the contract }
    Failure: string;      { 5.24: with Ok = False, the class of the failure }
    FileCount: Integer;   { 5.45: files in this candidates call; 1 = default, omit in JSON }
  end;
  TCallRecords = array of TCallRecord;


{ ---- keen-platypus#465 ---- }
{ KP_HARNESS_SESSION_EVENTS with {session} replaced; False (Why says it, or '' when off) when no path }
function SessionEventsPathFor(const SessionId: string; out Path, Why: string): Boolean;
function SessionEventsSize(const Path: string): Int64;
{ keen-platypus#476 item 4: opens the session store without following a link (O_NOFOLLOW) and checks
  the open descriptor (fstat), so no swap between the check and the open is read }
function OpenRegularNoFollow(const Path: string; out Fd: Longint; out Size: Int64; out Why: string): Boolean;
function ReadSessionUsage(const Path: string; Offset: Int64): TSessionUsage;
function ResolveCallModel(const SessionModels: TStrArr; ProxyConfigured, ProxyMarkOk: Boolean;
  const ProxyResult: string; const ProxyModels, ProxyProviders: TStrArr;
  const StageModel, ProfileModel: string): TCallModel;
function ProxyJoinRows(const Rows: TProxyRows; TStart, TEnd: Double; HaveTokens: Boolean;
  PromptTok, CompTok: Int64; out Models, Providers: TStrArr): string;
function ProxyBaseUrlMatches(const ProfileUrl, ProxyUrl: string): Boolean;
function ProxyConfiguredFor(const ProfileName: string; const Profiles: TProfileList): Boolean;
function ProxyReadMark(const DbPath: string; out MaxId: Int64; out Err: string): Boolean;
function ProxyReadRows(const DbPath, UaPrefix: string; AfterId: Int64; out Rows: TProxyRows;
  out Err: string): Boolean;
function ProxyEnv(const Name: string): string;

implementation

uses
{$IFDEF UNIX}
  BaseUnix,
{$ENDIF}
  fpjson, jsonparser, DateUtils, kpcommon, kpreviewtier0, kpsecuretemp, kpjsonutf8, kpsqlitero, Math,
  kpphasedlog, kpphasedrefusal, kpphasedargs, kpphasedmatrix;

const
  SessionEventsCap = 4 * 1024 * 1024;  { bytes read per call from the session store (keen-platypus#465) }

{ The single configurable point of the harness session store (AGENTS.md, harness-agnostic):
  KP_HARNESS_SESSION_EVENTS, a path with {session}. The default names zero, the default harness. }
function SessionEventsPathFor(const SessionId: string; out Path, Why: string): Boolean;
var
  Tpl, Base: string;
begin
  Path := '';
  Why := '';
  Result := False;
  Tpl := KpGetenv('KP_HARNESS_SESSION_EVENTS');
  if EnvVarDefined('KP_HARNESS_SESSION_EVENTS') and
    ((Trim(Tpl) = '') or SameText(Trim(Tpl), 'off')) then
    Exit;
  if Trim(Tpl) = '' then
  begin
    Base := KpGetenv('XDG_DATA_HOME');
    if Trim(Base) = '' then
      Base := IncludeTrailingPathDelimiter(KpGetenv('HOME')) + '.local' + DirectorySeparator + 'share';
    Tpl := IncludeTrailingPathDelimiter(Base) + 'zero' + DirectorySeparator + 'sessions' + DirectorySeparator +
      '{session}' + DirectorySeparator + 'events.jsonl';
  end;
  Tpl := Trim(Tpl);
  if not IsSafeSessionId(SessionId) then
  begin
    Why := 'id de sessão inseguro: eventos da sessão não lidos';
    Exit;
  end;
  Path := StringReplace(Tpl, '{session}', SessionId, [rfReplaceAll]);
  if not PathIsAbsolute(Path) then
  begin
    Why := 'KP_HARNESS_SESSION_EVENTS não dá um caminho absoluto: eventos da sessão não lidos';
    Path := '';
    Exit;
  end;
  Result := True;
end;

{ lstat, not stat: the last component is never followed (D5.5-8) }
function RegularFileSize(const Path: string; out Size: Int64; out Why: string): Boolean;
var
{$IFDEF UNIX}
  St: TStat;
{$ELSE}
  SR: TSearchRec;
{$ENDIF}
begin
  Size := 0;
  Why := '';
  Result := False;
{$IFDEF UNIX}
  if fpLstat(PChar(Path), St) <> 0 then
  begin
    Why := 'eventos da sessão ausentes ou ilegíveis';
    Exit;
  end;
  if not fpS_ISREG(St.st_mode) then
  begin
    Why := 'eventos da sessão não são um arquivo regular (link simbólico ou outro): não lidos';
    Exit;
  end;
  Size := St.st_size;
{$ELSE}
  if FindFirst(Path, faAnyFile, SR) <> 0 then
  begin
    Why := 'eventos da sessão ausentes ou ilegíveis';
    Exit;
  end;
  try
    if (SR.Attr and (faSymLink or faDirectory)) <> 0 then
    begin
      Why := 'eventos da sessão não são um arquivo regular (link simbólico ou outro): não lidos';
      Exit;
    end;
    Size := SR.Size;
  finally
    FindClose(SR);
  end;
{$ENDIF}
  Result := True;
end;

function OpenRegularNoFollow(const Path: string; out Fd: Longint; out Size: Int64; out Why: string): Boolean;
{$IFDEF UNIX}
var
  St: TStat;
{$ENDIF}
begin
  Fd := -1;
  Size := 0;
  Why := '';
  Result := False;
{$IFDEF UNIX}
  { O_NONBLOCK: a FIFO in its place must not hang the open; the descriptor decides, not the name }
  Fd := FpOpen(PChar(Path), O_RDONLY or O_NOFOLLOW or O_NONBLOCK);
  if Fd < 0 then
  begin
    { FreeBSD answers EMLINK, not ELOOP, when O_NOFOLLOW meets a link: open(2) }
    if (fpgeterrno = ESysELOOP) {$IFDEF FREEBSD} or (fpgeterrno = ESysEMLINK) {$ENDIF} then
      Why := 'eventos da sessão não são um arquivo regular (link simbólico ou outro): não lidos'
    else
      Why := 'eventos da sessão ausentes ou ilegíveis';
    Exit;
  end;
  if (FpFStat(Fd, St) <> 0) or not fpS_ISREG(St.st_mode) then
  begin
    FpClose(Fd);
    Fd := -1;
    Why := 'eventos da sessão não são um arquivo regular (link simbólico ou outro): não lidos';
    Exit;
  end;
  Size := St.st_size;
  Result := True;
{$ELSE}
  if not RegularFileSize(Path, Size, Why) then
    Exit;
  Fd := FileOpen(Path, fmOpenRead or fmShareDenyNone);
  if Fd < 0 then
  begin
    Why := 'eventos da sessão ausentes ou ilegíveis';
    Exit;
  end;
  Result := True;
{$ENDIF}
end;

function SessionEventsSize(const Path: string): Int64;
var
  Why: string;
begin
  if not RegularFileSize(Path, Result, Why) then
    Result := 0;
end;

procedure AddUnique(var A: TStrArr; const V: string);
var
  i: Integer;
begin
  if V = '' then
    Exit;
  for i := 0 to High(A) do
    if A[i] = V then
      Exit;
  SetLength(A, Length(A) + 1);
  A[High(A)] := V;
end;

{ Reads, from Offset on, only the provider_usage lines of the session store. The other lines
  carry the prompt and the answer: they are never kept, logged nor printed, not even on a parse
  error. Presumes only this KP run writes to the session during the call (its own sessions). }
function ReadSessionUsage(const Path: string; Offset: Int64): TSessionUsage;
var
  Size: Int64;
  Why, Buf, Line, Model: string;
  F: THandleStream;
  Fd: Longint;
  P, Q, PT, CT, TT, KT, RT: Integer;
  Data: TJSONData;
  Obj, Pay: TJSONObject;
begin
  Result.Models := nil;
  Result.HaveUsage := False;
  Result.PromptTok := 0;
  Result.CompTok := 0;
  Result.CachedTok := 0;
  Result.TotalTok := 0;
  Result.LogLine := '';
  { keen-platypus#476: one open, without following a link; size and kind come from the descriptor }
  if not OpenRegularNoFollow(Path, Fd, Size, Why) then
  begin
    Result.LogLine := Why;
    Exit;
  end;
  Buf := '';
  F := THandleStream.Create(Fd);
  try
    if (Offset < 0) or (Offset > Size) then
    begin
      Result.LogLine := 'eventos da sessão encolheram durante a chamada: não lidos';
      Exit;
    end;
    if Size - Offset > SessionEventsCap then
    begin
      Result.LogLine := 'eventos da sessão grandes demais (mais de 4 MiB na chamada): não lidos';
      Exit;
    end;
    try
      F.Position := Offset;
      SetLength(Buf, Size - Offset);
      if Length(Buf) > 0 then
        SetLength(Buf, F.Read(Buf[1], Length(Buf)));
    except
      Result.LogLine := 'eventos da sessão ilegíveis';
      Exit;
    end;
  finally
    F.Free;
    FileClose(Fd);
  end;
  P := 1;
  while P <= Length(Buf) do
  begin
    Q := P;
    while (Q <= Length(Buf)) and (Buf[Q] <> #10) do
      Inc(Q);
    Line := Copy(Buf, P, Q - P);
    P := Q + 1;
    if Pos('"provider_usage"', Line) = 0 then
      Continue;
    Data := nil;
    try
      try
        Data := KpJsonParseUtf8(Line);
      except
        Continue;
      end;
      if not (Data is TJSONObject) then
        Continue;
      Obj := TJSONObject(Data);
      if KpJsonGetUtf8(Obj, 'type') <> 'provider_usage' then
        Continue;
      if not (Obj.Find('payload') is TJSONObject) then
        Continue;
      Pay := TJSONObject(Obj.Find('payload'));
      if not (NonNegInt(Pay, 'promptTokens', PT) and NonNegInt(Pay, 'completionTokens', CT) and
        NonNegInt(Pay, 'totalTokens', TT) and NonNegInt(Pay, 'cachedInputTokens', KT) and
        NonNegInt(Pay, 'reasoningTokens', RT)) then
        Continue;
      Result.HaveUsage := True;
      Inc(Result.PromptTok, PT);
      Inc(Result.CompTok, CT);
      Inc(Result.CachedTok, KT);
      if Pay.Find('totalTokens') <> nil then
        Inc(Result.TotalTok, TT)
      else
        Inc(Result.TotalTok, PT + CT);
      Model := SanitizeOneLine(KpJsonGetUtf8(Pay, 'resolvedModel'), ModelValueMax);
      AddUnique(Result.Models, Model);
    finally
      Data.Free;
    end;
  end;
end;

{ session > proxy > alias, one source per call; the alias never enters models_responded }
function ResolveCallModel(const SessionModels: TStrArr; ProxyConfigured, ProxyMarkOk: Boolean;
  const ProxyResult: string; const ProxyModels, ProxyProviders: TStrArr;
  const StageModel, ProfileModel: string): TCallModel;
begin
  Result.ModelRequested := StageModel;
  if StageModel <> '' then
    Result.ModelAlias := StageModel
  else
    Result.ModelAlias := ProfileModel;
  Result.ModelsResponded := nil;
  Result.ProvidersResponded := nil;
  if not ProxyConfigured then
    Result.ProxyJoin := 'off'
  else if not ProxyMarkOk then
    Result.ProxyJoin := 'unavailable'
  else if Length(SessionModels) > 0 then
    Result.ProxyJoin := 'not_consulted'
  else if ProxyResult <> '' then
    Result.ProxyJoin := ProxyResult
  else
    Result.ProxyJoin := 'no_match';
  if Length(SessionModels) > 0 then
  begin
    Result.ModelSource := 'session';
    Result.ModelsResponded := Copy(SessionModels);
  end
  else if ProxyConfigured and ProxyMarkOk and (ProxyResult = 'matched') and (Length(ProxyModels) > 0) then
  begin
    Result.ModelSource := 'proxy';
    Result.ModelsResponded := Copy(ProxyModels);
    Result.ProvidersResponded := Copy(ProxyProviders);
  end
  else
    Result.ModelSource := 'alias';
end;

{ ---- keen-platypus#465: the proxy log (FreeLLMAPI `requests`), second source of the model ---- }

const
  ProxyRowsCap = 201;  { the 201st row means a window too wide to trust: ambiguous }
  { fixed text, bound parameters, safe columns only: never `error`, `client_ip`, `caller` nor another
    table (api_keys, client_profiles, server_logs, request_attempts). substr, not LIKE: % and _ are
    wildcards in LIKE. }
  ProxyRowsSql = 'SELECT id, created_at, latency_ms, status, platform, model_id, served_model, ' +
    'input_tokens, output_tokens FROM requests WHERE id > ?1 AND ' +
    'substr(client_user_agent, 1, length(?2)) = ?2 ORDER BY id LIMIT 201';

{ The pure join (docs/desenho/5.5.md, contract 1b), in whole seconds. A row is the call's when it
  starts at or after I-1 and ends at or before F+1; one that is not but crosses [I, F] is someone
  else's. In doubt the answer is ambiguous and no model is written.
  Known limit: without tokens from another source, a concurrent call with the same user-agent
  that starts and ends inside the window is not seen; the pipeline runs one review at a time. }
function ProxyJoinRows(const Rows: TProxyRows; TStart, TEnd: Double; HaveTokens: Boolean;
  PromptTok, CompTok: Int64; out Models, Providers: TStrArr): string;
var
  I, F, Begin_, End_, BeginJ, EndJ: Int64;
  r, k, NSucc: Integer;
  Mine: array of Boolean;
  SumIn, SumOut: Int64;
  M: string;
begin
  Models := nil;
  Providers := nil;
  if Length(Rows) >= ProxyRowsCap then
    Exit('ambiguous');
  I := Trunc(TStart);
  if Frac(TStart) < 0 then
    Dec(I);
  F := Trunc(TEnd);
  if Frac(TEnd) > 0 then
    Inc(F);
  SetLength(Mine, Length(Rows));
  NSucc := 0;
  SumIn := 0;
  SumOut := 0;
  for r := 0 to High(Rows) do
  begin
    Mine[r] := False;
    if Rows[r].EndSec < 0 then
      Exit('ambiguous');
    End_ := Rows[r].EndSec;
    Begin_ := End_ - (Rows[r].LatencyMs + 999) div 1000;
    if (Begin_ >= I - 1) and (End_ <= F + 1) then
    begin
      Mine[r] := True;
      if Rows[r].Status = 'success' then
      begin
        Inc(NSucc);
        Inc(SumIn, Rows[r].InTok);
        Inc(SumOut, Rows[r].OutTok);
      end;
    end
    else if Begin_ > F + 1 then
      Continue
    else if (Begin_ <= F) and (End_ >= I) then
      Exit('ambiguous');
  end;
  { a session calls the provider one call after the other: two answers that overlap are two callers }
  for r := 0 to High(Rows) do
    if Mine[r] and (Rows[r].Status = 'success') then
      for k := r + 1 to High(Rows) do
        if Mine[k] and (Rows[k].Status = 'success') then
        begin
          Begin_ := Rows[r].EndSec - (Rows[r].LatencyMs + 999) div 1000;
          BeginJ := Rows[k].EndSec - (Rows[k].LatencyMs + 999) div 1000;
          End_ := Rows[r].EndSec;
          EndJ := Rows[k].EndSec;
          if Min(End_, EndJ) - Max(Begin_, BeginJ) > 1 then
            Exit('ambiguous');
        end;
  if NSucc = 0 then
    Exit('no_match');
  if HaveTokens and ((SumIn <> PromptTok) or (SumOut <> CompTok)) then
    Exit('ambiguous');
  for r := 0 to High(Rows) do
    if Mine[r] and (Rows[r].Status = 'success') then
    begin
      M := Rows[r].ServedModel;
      if M = '' then
        M := Rows[r].ModelId;
      AddUnique(Models, M);
      AddUnique(Providers, Rows[r].Platform);
    end;
  if Length(Models) = 0 then
    Exit('no_match');
  Result := 'matched';
end;

procedure SplitBaseUrl(const Url: string; out Scheme, Host, Port, Path: string);
var
  Rest, HostPort: string;
  P: Integer;
begin
  Scheme := '';
  Host := '';
  Port := '';
  Path := '';
  P := Pos('://', Url);
  if P = 0 then
    Exit;
  Scheme := LowerCase(Copy(Url, 1, P - 1));
  Rest := Copy(Url, P + 3, MaxInt);
  P := Pos('/', Rest);
  if P > 0 then
  begin
    HostPort := Copy(Rest, 1, P - 1);
    Path := Copy(Rest, P, MaxInt);
  end
  else
    HostPort := Rest;
  P := Pos(':', HostPort);
  if P > 0 then
  begin
    Host := LowerCase(Copy(HostPort, 1, P - 1));
    Port := Copy(HostPort, P + 1, MaxInt);
  end
  else
    Host := LowerCase(HostPort);
  if Port = '' then
    if Scheme = 'https' then
      Port := '443'
    else if Scheme = 'http' then
      Port := '80';
  while (Length(Path) > 0) and (Path[Length(Path)] = '/') do
    SetLength(Path, Length(Path) - 1);
end;

{ same scheme, host and port (lowercase), and the proxy path a prefix of the profile path }
function ProxyBaseUrlMatches(const ProfileUrl, ProxyUrl: string): Boolean;
var
  S1, H1, P1, Pa1, S2, H2, P2, Pa2: string;
begin
  SplitBaseUrl(Trim(ProfileUrl), S1, H1, P1, Pa1);
  SplitBaseUrl(Trim(ProxyUrl), S2, H2, P2, Pa2);
  Result := (S1 <> '') and (H1 <> '') and (S1 = S2) and (H1 = H2) and (P1 = P2) and
    ((Pa1 = Pa2) or (Copy(Pa1, 1, Length(Pa2) + 1) = Pa2 + '/'));
end;

function ProxyEnv(const Name: string): string;
begin
  Result := Trim(KpGetenv(Name));
  if SameText(Result, 'off') then
    Result := '';
end;

{ the three KP_PROXY_* points are set and the profile's baseUrl is the proxy's; otherwise off,
  without opening the database }
function ProxyConfiguredFor(const ProfileName: string; const Profiles: TProfileList): Boolean;
var
  N: string;
  Idx: Integer;
begin
  Result := False;
  if (ProxyEnv('KP_PROXY_REQUESTS_DB') = '') or (ProxyEnv('KP_PROXY_BASE_URL') = '') or
    (ProxyEnv('KP_PROXY_CLIENT_UA') = '') then
    Exit;
  N := ProfileName;
  if (N = '') or (N = '(ativo)') then
    N := ActiveProfileName(Profiles);
  Idx := FindProfile(N, Profiles);
  if Idx < 0 then
    Exit;
  Result := ProxyBaseUrlMatches(Profiles[Idx].BaseUrl, ProxyEnv('KP_PROXY_BASE_URL'));
end;

function ProxyReadMark(const DbPath: string; out MaxId: Int64; out Err: string): Boolean;
var
  Rows: TKpSqlRows;
  Code: Integer;
begin
  MaxId := 0;
  Result := KpSqliteQueryRO(DbPath, 'SELECT max(id) FROM requests', [], 1, Rows, Code, Err);
  if not Result then
  begin
    Err := 'log do proxy indisponível: ' + Err;
    Exit;
  end;
  if (Length(Rows) > 0) and (Length(Rows[0]) > 0) then
    MaxId := StrToInt64Def(Rows[0][0], 0);
end;

{ "YYYY-MM-DD HH:MM:SS" (UTC, datetime('now')) to Unix seconds; -1 when it is not that }
function ProxyTimeToUnix(const S: string): Int64;
var
  Y, Mo, D, H, Mi, Se: Integer;
begin
  Result := -1;
  if (Length(S) < 19) or (S[5] <> '-') or (S[8] <> '-') or (S[11] <> ' ') or (S[14] <> ':') or (S[17] <> ':') then
    Exit;
  Y := StrToIntDef(Copy(S, 1, 4), -1);
  Mo := StrToIntDef(Copy(S, 6, 2), -1);
  D := StrToIntDef(Copy(S, 9, 2), -1);
  H := StrToIntDef(Copy(S, 12, 2), -1);
  Mi := StrToIntDef(Copy(S, 15, 2), -1);
  Se := StrToIntDef(Copy(S, 18, 2), -1);
  if (Y < 1970) or (Mo < 1) or (Mo > 12) or (D < 1) or (D > 31) or (H < 0) or (H > 23) or (Mi < 0) or
    (Mi > 59) or (Se < 0) or (Se > 60) then
    Exit;
  try
    Result := DateTimeToUnix(EncodeDateTime(Y, Mo, D, H, Mi, Se, 0));
  except
    Result := -1;
  end;
end;

function ProxyReadRows(const DbPath, UaPrefix: string; AfterId: Int64; out Rows: TProxyRows;
  out Err: string): Boolean;
var
  Raw: TKpSqlRows;
  Code, i: Integer;
begin
  Rows := nil;
  Result := KpSqliteQueryRO(DbPath, ProxyRowsSql, ['i:' + IntToStr(AfterId), 't:' + UaPrefix], ProxyRowsCap,
    Raw, Code, Err);
  if not Result then
  begin
    Err := 'log do proxy indisponível: ' + Err;
    Exit;
  end;
  SetLength(Rows, Length(Raw));
  for i := 0 to High(Raw) do
  begin
    if Length(Raw[i]) < 9 then
    begin
      Rows := nil;
      Err := 'log do proxy indisponível: colunas inesperadas';
      Exit(False);
    end;
    Rows[i].Id := StrToInt64Def(Raw[i][0], 0);
    Rows[i].EndSec := ProxyTimeToUnix(Raw[i][1]);
    Rows[i].LatencyMs := StrToInt64Def(Raw[i][2], 0);
    Rows[i].Status := SanitizeOneLine(Raw[i][3], 32);
    Rows[i].Platform := SanitizeOneLine(Raw[i][4], ModelValueMax);
    Rows[i].ModelId := SanitizeOneLine(Raw[i][5], ModelValueMax);
    Rows[i].ServedModel := SanitizeOneLine(Raw[i][6], ModelValueMax);
    Rows[i].InTok := StrToInt64Def(Raw[i][7], 0);
    Rows[i].OutTok := StrToInt64Def(Raw[i][8], 0);
  end;
end;

end.
