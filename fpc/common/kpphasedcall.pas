unit kpphasedcall;

{$mode objfpc}{$H+}

{ One harness call, by exec or by ACP, and the redaction for egress.
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, kpharnessacp, kpphasedclaims, kpphasedmatrix, kpphasedusage;

type
  { what one harness call reported (from the -o json event stream) }
  TCallResult = record
    Ok: Boolean;
    Text: string;
    Code: Integer;
    Secs: Integer;
    PromptTok: Integer;
    CachedTok: Integer;
    CompTok: Integer;
    ErrMsg: string;
    SessionId: string;  { session the answer belongs to (the harness's own id) }
    Note: string;       { something the transport could not honor, said out loud }
    UsageKnown: Boolean;
    ToolCount: Integer;
    Denied: string;     { permission requests refused by the read-only policy }
    ConsentDenied: Boolean; { no call was made: every tier was external and not authorized }
    Failure: string;    { 5.24: the class of this call's failure (CallFailureClass), '' when it answered }
    Reason: string;     { 5.24/5.25: why the ladder gave no answer (unanswered[].reason), '' when it did }
  end;


var
{ One question through the ladder: tier by tier until one harness call answers.
  External tiers need explicit consent; the session policy is re-planned per attempt so a
  failed --init-session-id never collides with the next tier. }
  GRedactBin: string = '';
  { 5.45: matrix row tools (none|read); empty between questions = read, like today }
  GPhasedStageTools: string = '';

function PhasedEnabledToolsList: string;

function ParseHarnessEvents(const Raw: string; ExitCode: Integer): TCallResult;
{ 5.45 D5.45-17: with P > 1, fork/continue become a fresh session (argv matches serial new). }
function PlanSessionForCall(const Mode, LastOwn, ParentFile, NewId: string; out ParallelForcedNew: Boolean): TSessionPlan;
function PhasedExecArgs(const PromptFile, Cwd, Model, Effort: string;
  const Sess: TSessionPlan; MaxTurns: Integer; const Tools: string = ''): TStrArr;
{ session tokens replace the transport's, never add to them; returns usage_source }
function MergeCallUsage(const U: TSessionUsage; var Res: TCallResult): string;
function CallHarness(const Profile, Cwd, Prompt, Model, Effort: string;
  const Sess: TSessionPlan; TimeoutS, MaxTurns: Integer): TCallResult;
function SafeIdPart(const S: string; MaxLen: Integer): string;
function TokenNote(const R: TCallResult): string;
function CallAcp(H: TAcpHelper; const Profile, Cwd, Prompt, Model, Effort: string;
  const Sess: TSessionPlan; TimeoutS: Integer): TCallResult;
function RedactForExternal(const Text: string; out Redacted, Err: string): Boolean;

implementation

uses
  fpjson, jsonparser, DateUtils, kpcommon, kpharnessinvoke, kpreviewtier0, kpsecuretemp, kpjsonutf8,
  kpsqlitero, kpphasedlog, kpphasedrefusal, kpphasedrunstate;

function PlanSessionForCall(const Mode, LastOwn, ParentFile, NewId: string; out ParallelForcedNew: Boolean): TSessionPlan;
begin
  ParallelForcedNew := False;
  if (GPhasedParallel > 1) and ((Mode = 'fork') or (Mode = 'continue')) then
  begin
    ParallelForcedNew := True;
    Result := PlanSession('new', '', '', NewId);
    Exit;
  end;
  Result := PlanSession(Mode, LastOwn, ParentFile, NewId);
end;

{ The harness event stream is JSONL. -o json uses prompt_tokens and done.exit_code.
  -o stream-json (schema 2) uses promptTokens and run_end.exitCode. The answer is the
  final text, never the raw stream. Session events.jsonl uses type provider_usage
  and nests the same counters under payload. }
procedure AddHarnessUsage(const Line: TJSONObject; var R: TCallResult);
var
  Src: TJSONObject;
  Payload: TJSONData;
begin
  R.UsageKnown := True;
  Src := Line;
  Payload := Line.Find('payload');
  if (Line.Get('type', '') = 'provider_usage') and (Payload is TJSONObject) then
    Src := TJSONObject(Payload);
  if Src.IndexOfName('prompt_tokens') >= 0 then
    Inc(R.PromptTok, Src.Get('prompt_tokens', 0))
  else
    Inc(R.PromptTok, Src.Get('promptTokens', 0));
  if Src.IndexOfName('cached_input_tokens') >= 0 then
    Inc(R.CachedTok, Src.Get('cached_input_tokens', 0))
  else
    Inc(R.CachedTok, Src.Get('cachedInputTokens', 0));
  if Src.IndexOfName('completion_tokens') >= 0 then
    Inc(R.CompTok, Src.Get('completion_tokens', 0))
  else
    Inc(R.CompTok, Src.Get('completionTokens', 0));
end;

function ParseHarnessEvents(const Raw: string; ExitCode: Integer): TCallResult;
var
  SL: TStringList;
  i: Integer;
  Data: TJSONData;
  Obj: TJSONObject;
  T, Deltas: string;
  HaveFinal: Boolean;
begin
  Result.Ok := False;
  Result.Text := '';
  Result.Code := ExitCode;
  Result.Secs := 0;
  Result.PromptTok := 0;
  Result.CachedTok := 0;
  Result.CompTok := 0;
  Result.ErrMsg := '';
  Result.SessionId := '';
  Result.Note := '';
  Result.UsageKnown := False;
  Result.ToolCount := 0;
  Result.Denied := '';
  Result.ConsentDenied := False;
  Deltas := '';
  HaveFinal := False;
  SL := TStringList.Create;
  try
    SL.Text := Raw;
    for i := 0 to SL.Count - 1 do
    begin
      if (Trim(SL[i]) = '') or (Trim(SL[i])[1] <> '{') then
        Continue;
      Data := nil;
      try
        try
          { the answer is UTF-8; a plain GetJSON/Get loses every accent (keen-platypus#464) }
          Data := KpJsonParseUtf8(Trim(SL[i]));
        except
          Continue;
        end;
        if not (Data is TJSONObject) then
          Continue;
        Obj := TJSONObject(Data);
        T := Obj.Get('type', '');
        if T = 'final' then
        begin
          Result.Text := KpJsonGetUtf8(Obj, 'text');
          HaveFinal := True;
        end
        else if T = 'text' then
          Deltas := Deltas + KpJsonGetUtf8(Obj, 'delta')
        else if (T = 'usage') or (T = 'provider_usage') then
          AddHarnessUsage(Obj, Result)
        else if (T = 'error') and (Result.ErrMsg = '') then
          Result.ErrMsg := KpJsonGetUtf8(Obj, 'message')
        else if T = 'done' then
          Result.Code := Obj.Get('exit_code', ExitCode)
        else if T = 'run_end' then
          Result.Code := Obj.Get('exitCode', ExitCode);
      finally
        Data.Free;
      end;
    end;
  finally
    SL.Free;
  end;
  if not HaveFinal then
    Result.Text := Deltas;
  Result.Ok := (Result.Code = 0) and (Trim(Result.Text) <> '');
end;

function PhasedEnabledToolsList: string;
begin
  if LowerCase(Trim(GPhasedStageTools)) = 'none' then
    Result := 'skill'
  else
    Result := 'read_file,grep,glob,skill';
end;

function PhasedExecArgs(const PromptFile, Cwd, Model, Effort: string;
  const Sess: TSessionPlan; MaxTurns: Integer; const Tools: string): TStrArr;

  procedure Add(const S: string);
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := S;
  end;

begin
  SetLength(Result, 0);
  Add('-f');
  Add(PromptFile);
  Add('--plan');
  Add('--max-turns');
  Add(IntToStr(MaxTurns));
  Add('-o');
  Add('stream-json');
  { ACP cannot carry these. They apply only when this argv is the exec transport. }
  Add('--enabled-tools');
  if Tools <> '' then
  begin
    if LowerCase(Trim(Tools)) = 'none' then
      Add('skill')
    else
      Add('read_file,grep,glob,skill');
  end
  else
    Add(PhasedEnabledToolsList);
  Add('--no-completion-gate');
  if Sess.Tag <> '' then
  begin
    Add('--tag');
    Add(Sess.Tag);
  end;
  if Sess.Title <> '' then
  begin
    Add('--session-title');
    Add(Sess.Title);
  end;
  if Sess.ExecProfile <> '' then
  begin
    Add('--exec-profile');
    Add(Sess.ExecProfile);
  end;
  if Cwd <> '' then
  begin
    Add('-C');
    Add(Cwd);
  end;
  if Model <> '' then
  begin
    Add('-m');
    Add(Model);
  end;
  if Effort <> '' then
  begin
    Add('-r');
    Add(Effort);
  end;
  if Sess.Resume <> '' then
  begin
    Add('--resume');
    Add(Sess.Resume);
  end
  else
  begin
    if Sess.Fork <> '' then
    begin
      Add('--fork');
      Add(Sess.Fork);
    end;
    if Sess.Init <> '' then
    begin
      Add('--init-session-id');
      Add(Sess.Init);
    end;
  end;
end;

function CallHarness(const Profile, Cwd, Prompt, Model, Effort: string;
  const Sess: TSessionPlan; TimeoutS, MaxTurns: Integer): TCallResult;
var
  TempDir, PromptFile, Raw, ErrMsg: string;
  SL, ChildEnv: TStringList;
  Extra: TStrArr;
  Started: TDateTime;
  Code: Integer;
begin
  TempDir := '';
  if not MakePrivateTempDir('kp-phased-prompt', TempDir, ErrMsg) then
  begin
    Result.Ok := False;
    Result.Text := '';
    Result.Code := 1;
    Result.Secs := 0;
    Result.ErrMsg := 'private temp dir: ' + ErrMsg;
    Exit;
  end;
  try
    PromptFile := IncludeTrailingPathDelimiter(TempDir) + 'prompt.txt';
    SL := TStringList.Create;
    try
      SL.Text := Prompt;
      SL.SaveToFile(PromptFile);
    finally
      SL.Free;
    end;
    ChildEnv := TStringList.Create;
    try
      if Profile <> '' then
        ChildEnv.Values['ZERO_PROVIDER'] := Profile;
      Started := Now;
      Code := 1;
      Raw := '';
      Extra := PhasedExecArgs(PromptFile, Cwd, Model, Effort, Sess, MaxTurns, GPhasedStageTools);
      InvokeHarnessTimedEnv(Extra, TimeoutS * 1000, ChildEnv, Raw, Code);
    finally
      ChildEnv.Free;
    end;
    Result := ParseHarnessEvents(Raw, Code);
    Result.Secs := Round((Now - Started) * 86400);
    if (not Result.Ok) and (Result.ErrMsg = '') then
    begin
      if Code = 124 then
        Result.ErrMsg := 'timeout'
      else if Result.Code = 0 then
        Result.ErrMsg := 'resposta final vazia'
      else
        Result.ErrMsg := Copy(Trim(Raw), 1, 160);
    end;
  finally
    RemovePrivateTempDir(TempDir);
  end;
end;

function SafeIdPart(const S: string; MaxLen: Integer): string;
var
  i: Integer;
begin
  Result := '';
  for i := 1 to Length(S) do
    if S[i] in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_'] then
      Result := Result + S[i]
    else
      Result := Result + '_';
  Result := Copy(Result, 1, MaxLen);
end;

function TokenNote(const R: TCallResult): string;
begin
  if R.UsageKnown then
    Result := 'prompt=' + IntToStr(R.PromptTok) + ' cache=' + IntToStr(R.CachedTok) +
      ' saída=' + IntToStr(R.CompTok)
  else
    Result := 'tokens=n/d';
  if R.ToolCount > 0 then
    Result := Result + ' tools=' + IntToStr(R.ToolCount);
end;

{ One question over ACP: the persistent kp-acp helper keeps the agent process (and its warm
  prefix) between questions. What ACP cannot express is said out loud in Note, never dropped
  silently: fork (no session/fork in the agent), effort (no option exposed), token usage. }
function CallAcp(H: TAcpHelper; const Profile, Cwd, Prompt, Model, Effort: string;
  const Sess: TSessionPlan; TimeoutS: Integer): TCallResult;
var
  TempDir, PromptFile, SessId, Err, SessProfile, TempErr: string;
  SL: TStringList;
  R: TAcpPromptResult;
  Started: TDateTime;

  procedure AddNote(const N: string);
  begin
    if Result.Note <> '' then
      Result.Note := Result.Note + '; ';
    Result.Note := Result.Note + N;
  end;

begin
  Result.Ok := False;
  Result.Text := '';
  Result.Code := 1;
  Result.Secs := 0;
  Result.PromptTok := 0;
  Result.CachedTok := 0;
  Result.CompTok := 0;
  Result.ErrMsg := '';
  Result.SessionId := '';
  Result.Note := '';
  Result.UsageKnown := False;
  Result.ToolCount := 0;
  Result.Denied := '';
  Result.ConsentDenied := False;
  Started := Now;
  SessId := '';
  if Effort <> '' then
    AddNote('effort "' + Effort + '" ignorado (o ACP não expõe)');
  if Sess.Resume <> '' then
  begin
    if H.SessionProfile(Sess.Resume, SessProfile) and (SessProfile = Profile) then
      SessId := Sess.Resume
    else
      AddNote('sessão de outro perfil: nova');
  end
  else if Sess.Fork <> '' then
    AddNote('fork indisponível no ACP: sessão nova');
  if SessId = '' then
    { 'plan' explícito (corrigido 2026-10-01): preserva o comportamento real de sempre do
      code-review (read-only) — antes vinha do default implícito do kp-acp, que mudou pra
      'auto' como baseline agnóstico; aqui a gente CONTINUA querendo read-only, de verdade. }
    if not H.OpenSessionMode(Profile, Cwd, Model, 'plan', SessId, Err) then
    begin
      Result.ErrMsg := Err;
      Result.Secs := Round((Now - Started) * 86400);
      Exit;
    end;
  Result.SessionId := SessId;
  TempDir := '';
  if not MakePrivateTempDir('kp-phased-prompt', TempDir, TempErr) then
  begin
    Result.ErrMsg := 'private temp dir: ' + TempErr;
    Result.Secs := Round((Now - Started) * 86400);
    Exit;
  end;
  try
    PromptFile := IncludeTrailingPathDelimiter(TempDir) + 'prompt.txt';
    SL := TStringList.Create;
    try
      SL.Text := Prompt;
      SL.SaveToFile(PromptFile);
    finally
      SL.Free;
    end;
    H.Prompt(Profile, SessId, PromptFile, Model, TimeoutS, R);
  finally
    RemovePrivateTempDir(TempDir);
  end;
  Result.Secs := Round((Now - Started) * 86400);
  Result.Text := R.Text;
  Result.Ok := R.Ok and (Trim(R.Text) <> '');
  Result.Code := 0;
  if not Result.Ok then
  begin
    Result.Code := 1;
    Result.ErrMsg := R.Err;
    if Result.ErrMsg = '' then
      Result.ErrMsg := 'resposta final vazia';
    if Pos('timeout', Result.ErrMsg) = 1 then
      Result.Code := 124;
  end;
  Result.UsageKnown := R.HaveUsage;
  Result.PromptTok := R.Input;
  Result.CachedTok := R.Cached;
  Result.CompTok := R.Output;
  Result.ToolCount := R.ToolCount;
  Result.Denied := R.Denied;
end;

function RedactForExternal(const Text: string; out Redacted, Err: string): Boolean;
var
  Code: Integer;
begin
  Redacted := '';
  Err := '';
  Result := False;
  if GRedactBin = '' then
  begin
    Err := 'kp-redact não encontrado (compile go/kp-redact ou defina KP_REDACT_BIN)';
    Exit;
  end;
  if not RunCaptureEx(GRedactBin, [], 60000, Text, Redacted, Code) or (Code <> 0) then
  begin
    Err := 'kp-redact falhou (rc=' + IntToStr(Code) + ')';
    Redacted := '';
    Exit;
  end;
  Result := True;
end;

{ One source of tokens per call: the session's provider_usage replaces the transport's (in exec
  both describe the same provider calls), never adds to it. }
function MergeCallUsage(const U: TSessionUsage; var Res: TCallResult): string;
begin
  if U.HaveUsage then
  begin
    Res.UsageKnown := True;
    Res.PromptTok := U.PromptTok;
    Res.CompTok := U.CompTok;
    Res.CachedTok := U.CachedTok;
    Exit('session_events');
  end;
  if Res.UsageKnown then
    Result := 'transport'
  else
    Result := 'none';
end;

end.
