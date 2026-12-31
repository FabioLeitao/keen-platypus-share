unit kpharnessacp;

{$mode objfpc}{$H+}

{ Client of go/kp-acp, the persistent ACP session helper (keen-platypus#164, #247).

  The harness (`zero acp` today) is driven over the Agent Client Protocol, the open
  JSON-RPC-over-stdio standard the KP TUI already speaks. kp-acp owns the protocol (the
  shared Go package go/kpacp); this unit only keeps ONE kp-acp process alive for a whole
  run and exchanges one JSON line per request, so the agent and its warm prefix are not
  closed between questions.

  The helper's own stderr (agent diagnostics) is forwarded to this process's stderr, so
  progress stays visible in the terminal. }

interface

uses
  Classes, SysUtils, Process, fpjson;

type
  TAcpPromptResult = record
    Ok: Boolean;
    Text: string;
    Stop: string;
    Err: string;
    Secs: Double;
    HaveUsage: Boolean;
    Input: Integer;
    Output: Integer;
    Cached: Integer;
    ToolCount: Integer;
    Denied: string;
  end;

  TAcpHelper = class
  private
    FProc: TProcess;
    FBuf: string;
    FNextId: Integer;
    FOverflow: Boolean;
    FSessions: TStringList;
    procedure PumpStderr;
    function ReadLine(TimeoutMs: Integer; out Line: string): Boolean;
  public
    AgentArgv: string;
    destructor Destroy; override;
    function Start(const Exe: string; out Err: string): Boolean;
    function Call(Req: TJSONObject; TimeoutMs: Integer; out Resp: TJSONObject;
      out Err: string): Boolean;
    function OpenSession(const Profile, Cwd, Model: string; out SessionId, Err: string): Boolean;
    function OpenSessionMode(const Profile, Cwd, Model, Mode: string; out SessionId, Err: string): Boolean;
    function Prompt(const Profile, SessionId, PromptFile, Model: string; TimeoutS: Integer;
      out R: TAcpPromptResult): Boolean;
    function SessionProfile(const SessionId: string; out Profile: string): Boolean;
    procedure Stop;
  end;

function LocateAcpHelper(const RepoDir, Argv0: string): string;
procedure ParsePromptResponse(Resp: TJSONObject; out R: TAcpPromptResult);
{ One kp-acp response line to a JSON object, with its texts kept as UTF-8 bytes (keen-platypus#464). }
function ParseAcpResponseLine(const Line: string; out Resp: TJSONObject; out Err: string): Boolean;

implementation

uses
  kpcommon, kpjsonutf8, kpsigpipe;

const
  HelperName = 'kp-acp';

function LocateAcpHelper(const RepoDir, Argv0: string): string;
begin
  Result := LocateGoBinary(HelperName, 'KP_ACP_BIN', RepoDir, Argv0);
end;

destructor TAcpHelper.Destroy;
begin
  Stop;
  FSessions.Free;
  inherited Destroy;
end;

procedure TAcpHelper.PumpStderr;
var
  Chunk: string;
  n: Integer;
begin
  if (FProc = nil) or (FProc.Stderr = nil) then
    Exit;
  while FProc.Stderr.NumBytesAvailable > 0 do
  begin
    SetLength(Chunk, FProc.Stderr.NumBytesAvailable);
    n := FProc.Stderr.Read(Chunk[1], Length(Chunk));
    if n > 0 then
    begin
      Write(StdErr, Copy(Chunk, 1, n));
      Flush(StdErr);
    end;
  end;
end;

const
  { one response line: a helper that never sends a newline must not grow the buffer until the timeout }
  MaxHelperLine = 16 * 1024 * 1024;

function TAcpHelper.ReadLine(TimeoutMs: Integer; out Line: string): Boolean;
var
  P, n: Integer;
  Chunk: string;
  Started: QWord;
begin
  Line := '';
  FOverflow := False;
  Started := GetTickCount64;
  repeat
    P := Pos(#10, FBuf);
    if P > 0 then
    begin
      Line := Copy(FBuf, 1, P - 1);
      Delete(FBuf, 1, P);
      Exit(True);
    end;
    PumpStderr;
    if FProc.Output.NumBytesAvailable > 0 then
    begin
      SetLength(Chunk, FProc.Output.NumBytesAvailable);
      n := FProc.Output.Read(Chunk[1], Length(Chunk));
      if n > 0 then
        FBuf := FBuf + Copy(Chunk, 1, n);
      if (Length(FBuf) > MaxHelperLine) and (Pos(#10, FBuf) = 0) then
      begin
        FOverflow := True;
        FBuf := '';
        Exit(False);
      end;
      Continue;
    end;
    if not FProc.Running then
    begin
      PumpStderr;
      Exit(False);
    end;
    if (TimeoutMs > 0) and (GetTickCount64 - Started > QWord(TimeoutMs)) then
      Exit(False);
    Sleep(5);
  until False;
end;

function TAcpHelper.Start(const Exe: string; out Err: string): Boolean;
var
  Req, Resp: TJSONObject;
  Agent: TJSONArray;
  i: Integer;
begin
  Err := '';
  Result := False;
  FSessions := TStringList.Create;
  FNextId := 0;
  FBuf := '';
  FProc := TProcess.Create(nil);
  FProc.Executable := Exe;
  FProc.Options := [poUsePipes];
  FProc.ShowWindow := swoHIDE;
  ApplyEnvOverrides(FProc);
  try
    FProc.Execute;
  except
    on E: Exception do
    begin
      Err := 'kp-acp: não iniciou (' + Exe + '): ' + E.Message;
      FreeAndNil(FProc);
      Exit;
    end;
  end;
  Req := TJSONObject.Create;
  Req.Add('op', 'hello');
  if not Call(Req, 15000, Resp, Err) then
  begin
    FreeAndNil(FProc);
    Exit;
  end;
  try
    if not Resp.Get('ok', False) then
    begin
      Err := 'kp-acp hello: ' + Resp.Get('error', 'sem resposta');
      Exit;
    end;
    AgentArgv := '';
    Agent := Resp.Find('agent', jtArray) as TJSONArray;
    if Agent <> nil then
      for i := 0 to Agent.Count - 1 do
      begin
        if i > 0 then
          AgentArgv := AgentArgv + ' ';
        AgentArgv := AgentArgv + Agent.Strings[i];
      end;
    Result := True;
  finally
    Resp.Free;
  end;
end;

{ Req is consumed. One line out, exactly one line back. }
function TAcpHelper.Call(Req: TJSONObject; TimeoutMs: Integer; out Resp: TJSONObject;
  out Err: string): Boolean;
var
  Line, Text: string;
  Guard: TKpSigPipeGuard;
begin
  Resp := nil;
  Err := '';
  Result := False;
  if (FProc = nil) or not FProc.Running then
  begin
    Req.Free;
    Err := 'kp-acp não está rodando';
    Exit;
  end;
  Inc(FNextId);
  Req.Add('id', FNextId);
  Text := Req.AsJSON + #10;
  Req.Free;
  try
    { #548: a helper that closed its stdin makes this write an EPIPE error, never the death of the run }
    KpSigPipeGuardBegin(Guard);
    try
      FProc.Input.WriteBuffer(Text[1], Length(Text));
    finally
      KpSigPipeGuardEnd(Guard);
    end;
  except
    on E: Exception do
    begin
      Err := 'kp-acp: falha ao escrever: ' + E.Message;
      Exit;
    end;
  end;
  if not ReadLine(TimeoutMs, Line) then
  begin
    if FOverflow then
      Err := 'kp-acp: linha de resposta maior que 16 MiB (protocolo quebrado)'
    else if FProc.Running then
      Err := 'kp-acp: sem resposta em ' + IntToStr(TimeoutMs div 1000) + 's'
    else
      Err := 'kp-acp terminou sem responder (rc=' + IntToStr(FProc.ExitCode) + ')';
    Exit;
  end;
  if not ParseAcpResponseLine(Line, Resp, Err) then
    Exit;
  { every request carries an id and the helper echoes it: a line that answers another request would pair a
    prompt with somebody else's verdict, so anything else is a broken protocol, never skipped }
  if Resp.Get('id', 0) <> FNextId then
  begin
    Err := 'kp-acp: resposta fora de ordem (id ' + IntToStr(Resp.Get('id', 0)) + ', esperado ' + IntToStr(FNextId) + ')';
    FreeAndNil(Resp);
    Exit;
  end;
  Result := True;
end;

function TAcpHelper.OpenSession(const Profile, Cwd, Model: string; out SessionId, Err: string): Boolean;
begin
  { Compatibilidade — mantém o comportamento de sempre (Mode vazio = default do kp-acp,
    agora 'auto', corrigido 2026-10-01). Quem precisa de read-only pede via OpenSessionMode. }
  Result := OpenSessionMode(Profile, Cwd, Model, '', SessionId, Err);
end;

function TAcpHelper.OpenSessionMode(const Profile, Cwd, Model, Mode: string;
  out SessionId, Err: string): Boolean;
var
  Req, Resp: TJSONObject;
begin
  SessionId := '';
  Result := False;
  Req := TJSONObject.Create;
  Req.Add('op', 'session');
  Req.Add('profile', Profile);
  Req.Add('cwd', Cwd);
  if Model <> '' then
    Req.Add('model', Model);
  if Mode <> '' then
    Req.Add('mode', Mode);
  if not Call(Req, 90000, Resp, Err) then
    Exit;
  try
    if not Resp.Get('ok', False) then
    begin
      Err := Resp.Get('error', 'sessão recusada');
      Exit;
    end;
    SessionId := Resp.Get('session', '');
    if SessionId = '' then
    begin
      Err := 'kp-acp devolveu sessão vazia';
      Exit;
    end;
    FSessions.Values[SessionId] := 'p:' + Profile;
    Result := True;
  finally
    Resp.Free;
  end;
end;

function TAcpHelper.SessionProfile(const SessionId: string; out Profile: string): Boolean;
var
  V: string;
begin
  Profile := '';
  Result := FSessions.IndexOfName(SessionId) >= 0;
  if Result then
  begin
    V := FSessions.Values[SessionId];
    Profile := Copy(V, 3, MaxInt);
  end;
end;

function ParseAcpResponseLine(const Line: string; out Resp: TJSONObject; out Err: string): Boolean;
var
  Data: TJSONData;
begin
  Resp := nil;
  Err := '';
  Result := False;
  try
    Data := KpJsonParseUtf8(Line);
  except
    on E: Exception do
    begin
      Err := 'kp-acp: resposta inválida: ' + E.Message;
      Exit;
    end;
  end;
  if not (Data is TJSONObject) then
  begin
    Data.Free;
    Err := 'kp-acp: resposta não é um objeto JSON';
    Exit;
  end;
  Resp := TJSONObject(Data);
  Result := True;
end;

procedure ParsePromptResponse(Resp: TJSONObject; out R: TAcpPromptResult);
var
  U: TJSONObject;
  Tools, Den: TJSONArray;
  i: Integer;
  D: TJSONObject;
begin
  R.Ok := Resp.Get('ok', False);
  R.Text := KpJsonGetUtf8(Resp, 'text');
  R.Stop := KpJsonGetUtf8(Resp, 'stop');
  R.Err := KpJsonGetUtf8(Resp, 'error');
  R.Secs := Resp.Get('secs', 0.0);
  R.HaveUsage := False;
  R.Input := 0;
  R.Output := 0;
  R.Cached := 0;
  R.ToolCount := 0;
  R.Denied := '';
  U := Resp.Find('usage', jtObject) as TJSONObject;
  if U <> nil then
  begin
    R.HaveUsage := True;
    R.Input := U.Get('input', 0);
    R.Output := U.Get('output', 0);
    R.Cached := U.Get('cached', 0);
  end;
  Tools := Resp.Find('tools', jtArray) as TJSONArray;
  if Tools <> nil then
    R.ToolCount := Tools.Count;
  Den := Resp.Find('denied', jtArray) as TJSONArray;
  if Den <> nil then
    for i := 0 to Den.Count - 1 do
      if Den.Items[i] is TJSONObject then
      begin
        D := TJSONObject(Den.Items[i]);
        if R.Denied <> '' then
          R.Denied := R.Denied + '; ';
        R.Denied := R.Denied + KpJsonGetUtf8(D, 'kind', '?') + ' "' + KpJsonGetUtf8(D, 'title') + '" (' +
          KpJsonGetUtf8(D, 'reason') + ')';
      end;
end;

function TAcpHelper.Prompt(const Profile, SessionId, PromptFile, Model: string; TimeoutS: Integer;
  out R: TAcpPromptResult): Boolean;
var
  Req, Resp: TJSONObject;
  Err: string;
begin
  R.Ok := False;
  R.Text := '';
  R.Stop := '';
  R.Err := '';
  R.Secs := 0;
  R.HaveUsage := False;
  R.Input := 0;
  R.Output := 0;
  R.Cached := 0;
  R.ToolCount := 0;
  R.Denied := '';
  Result := False;
  Req := TJSONObject.Create;
  Req.Add('op', 'prompt');
  Req.Add('profile', Profile);
  Req.Add('session', SessionId);
  Req.Add('text_file', PromptFile);
  if Model <> '' then
    Req.Add('model', Model);
  Req.Add('timeout_s', TimeoutS);
  { the helper enforces TimeoutS itself and cancels the turn; wait a little longer than that }
  if not Call(Req, (TimeoutS + 60) * 1000, Resp, Err) then
  begin
    R.Err := Err;
    Exit;
  end;
  try
    ParsePromptResponse(Resp, R);
  finally
    Resp.Free;
  end;
  Result := R.Ok;
end;

procedure TAcpHelper.Stop;
var
  Req, Resp: TJSONObject;
  Err: string;
  Started: QWord;
begin
  if FProc = nil then
    Exit;
  try
    if FProc.Running then
    begin
      Req := TJSONObject.Create;
      Req.Add('op', 'quit');
      if Call(Req, 5000, Resp, Err) then
        Resp.Free;
      FProc.CloseInput;
      Started := GetTickCount64;
      while FProc.Running and (GetTickCount64 - Started < 4000) do
      begin
        PumpStderr;
        Sleep(20);
      end;
      if FProc.Running then
        FProc.Terminate(1);
    end;
    PumpStderr;
  finally
    FreeAndNil(FProc);
  end;
end;

end.
