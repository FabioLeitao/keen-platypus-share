unit kplynxquery;

{$mode objfpc}{$H+}

{ kp-lynx-query — Quati JSONL + Latent Lynx KNN (issue #151 / #169). Fail-graceful JSON. }

interface

uses
  Classes, SysUtils;

const
  ExitLynxUsage = 2;

type
  TLynxOptions = record
    Query: string;
    TopK: Integer;
    Reindex: Boolean;
    Help: Boolean;
    UsageError: Boolean;
    Unknown: string;
  end;

function ParseLynxArgs(const Args: array of string): TLynxOptions;
function RunLynxQuery(const Opt: TLynxOptions; const RepoRoot: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;

implementation

uses
  fpjson, kpcommon, kpjsonutf8, kpsecuretemp;

const
  UsageLine = 'uso: kp-lynx-query --query TEXTO [--top-k N] [--reindex]';

function ParseLynxArgs(const Args: array of string): TLynxOptions;
var
  i, Code, N: Integer;
begin
  Result.Query := '';
  Result.TopK := 5;
  Result.Reindex := False;
  Result.Help := False;
  Result.UsageError := False;
  Result.Unknown := '';
  i := 0;
  while i <= High(Args) do
  begin
    if (Args[i] = '-h') or (Args[i] = '--help') then
    begin
      Result.Help := True;
      Exit;
    end
    else if Args[i] = '--query' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.Unknown := '--query';
        Exit;
      end;
      Inc(i);
      Result.Query := Args[i];
    end
    else if Args[i] = '--top-k' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.Unknown := '--top-k';
        Exit;
      end;
      Inc(i);
      Val(Args[i], N, Code);
      if (Code <> 0) or (N < 1) then
      begin
        Result.UsageError := True;
        Result.Unknown := Args[i];
        Exit;
      end;
      Result.TopK := N;
    end
    else if Args[i] = '--reindex' then
      Result.Reindex := True
    else
    begin
      Result.UsageError := True;
      Result.Unknown := Args[i];
      Exit;
    end;
    Inc(i);
  end;
  if (not Result.Help) and (Trim(Result.Query) = '') then
    Result.UsageError := True;
end;

{ Appends --embedder, always explicit (the latent-lynx default is candle since 0.1.0), and
  --model-dir only for candle. kp-striker reads the same two variables (go/kp-striker/lynx_index.go,
  #545), so the index and the query do not diverge. False = invalid configuration, see Reason. }
function LynxEmbedderArgs(Args: TStrings; out Embedder, Reason: string): Boolean;
var
  ModelDir: string;
begin
  Reason := '';
  Embedder := Trim(KpGetenv('KP_LYNX_EMBEDDER'));
  if Embedder = '' then
    Embedder := 'mock';
  Args.Add('--embedder');
  Args.Add(Embedder);
  if Embedder = 'candle' then
  begin
    ModelDir := Trim(KpGetenv('KP_LYNX_MODEL_DIR'));
    if ModelDir = '' then
      Reason := 'KP_LYNX_EMBEDDER=candle exige KP_LYNX_MODEL_DIR (diretório local do modelo)'
    else if not DirectoryExists(ModelDir) then
      Reason := 'KP_LYNX_MODEL_DIR não é um diretório: ' + ModelDir;
    Args.Add('--model-dir');
    Args.Add(ModelDir);
  end
  else if Embedder <> 'mock' then
    Reason := 'KP_LYNX_EMBEDDER deve ser mock ou candle, recebido "' + Embedder + '"';
  Result := Reason = '';
end;

function EmitJson(Available: Boolean; const Reason, Embedder: string; Hits: TJSONArray): string;
var
  Root: TJSONObject;
begin
  Root := TJSONObject.Create;
  try
    Root.Add('available', Available);
    if Reason <> '' then
      Root.Add('reason', KpJsonStr(Reason));
    Root.Add('embedder', KpJsonStr(Embedder));
    Root.Add('semantic', Embedder = 'candle');
    if Hits <> nil then
      Root.Add('hits', Hits.Clone)
    else
      Root.Add('hits', TJSONArray.Create);
    Result := KpJsonAsciiText(Root);
  finally
    Root.Free;
  end;
end;

function DefaultReconDir: string;
begin
  Result := Trim(KpGetenv('ZERO_RECON_OUT_DIR'));
  if Result = '' then
    Result := ExpandTildePath('~/Projects/dev/recon-reports');
end;

procedure CollectSources(const RepoRoot: string; Paths: TStrings);
var
  Raw, Part, Lessons: string;
  i: Integer;
begin
  Raw := Trim(KpGetenv('KP_LYNX_SOURCE_DIR'));
  if Raw = '' then
    Raw := DefaultReconDir;
  i := 1;
  while i <= Length(Raw) do
  begin
    Part := '';
    while (i <= Length(Raw)) and (Raw[i] <> PathSeparator) do
    begin
      Part := Part + Raw[i];
      Inc(i);
    end;
    Part := Trim(Part);
    if Part <> '' then
      Paths.Add(ExpandTildePath(Part));
    if i <= Length(Raw) then
      Inc(i);
  end;
  Lessons := IncludeTrailingPathDelimiter(RepoRoot) + 'docs' + PathDelim + 'LESSONS_LEARNED.md';
  if FileExists(Lessons) and (Paths.IndexOf(Lessons) < 0) then
    Paths.Add(Lessons);
end;

procedure ResolveLynxCmd(Cmd: TStrings);
var
  Env, Crate, Release, DebugB, Toml: string;
begin
  Cmd.Clear;
  Env := Trim(KpGetenv('KP_LYNX_BIN'));
  if Env <> '' then
  begin
    Cmd.Add(Env);
    Exit;
  end;
  Crate := Trim(KpGetenv('KP_LYNX_CRATE_ROOT'));
  if Crate = '' then
    Crate := ExpandTildePath('~/Projects/dev/latent-lynx');
  Release := IncludeTrailingPathDelimiter(Crate) + 'target' + PathDelim + 'release' +
    PathDelim + 'latent-lynx';
  DebugB := IncludeTrailingPathDelimiter(Crate) + 'target' + PathDelim + 'debug' +
    PathDelim + 'latent-lynx';
  if FileExists(Release) then
    Cmd.Add(Release)
  else if FileExists(DebugB) then
    Cmd.Add(DebugB)
  else
  begin
    Toml := IncludeTrailingPathDelimiter(Crate) + 'Cargo.toml';
    if FileExists(Toml) then
    begin
      Cmd.Add('cargo');
      Cmd.Add('run');
      Cmd.Add('--quiet');
      Cmd.Add('--manifest-path');
      Cmd.Add(Toml);
      Cmd.Add('--locked');
      Cmd.Add('--');
    end;
  end;
end;

function RunCmdList(Cmd: TStrings; TimeoutMs: Integer; out Combined: string;
  out Code: Integer): Boolean;
var
  Exe: string;
  Argv: array of string;
  i: Integer;
begin
  Combined := '';
  Code := 127;
  Result := False;
  if Cmd.Count = 0 then
    Exit;
  Exe := Cmd[0];
  if Pos(PathDelim, Exe) = 0 then
  begin
    if Which(Exe) <> '' then
      Exe := Which(Exe)
    else if FileExists(Exe) then
      Exe := ExpandFileName(Exe);
  end;
  SetLength(Argv, Cmd.Count - 1);
  for i := 1 to Cmd.Count - 1 do
    Argv[i - 1] := Cmd[i];
  Result := RunCapture(Exe, Argv, TimeoutMs, Combined, Code);
end;

function DiagSuffix(const StdErr: string): string;
const
  MaxLen = 400;
var
  T: string;
begin
  T := Trim(StdErr);
  if T = '' then
    Result := ''
  else
  begin
    if Length(T) > MaxLen then
      T := Copy(T, 1, MaxLen) + '…';
    Result := ' stderr: ' + T;
  end;
end;

function RunCmdListStreams(Cmd: TStrings; TimeoutMs: Integer; out StdOut, StdErr: string;
  out Code: Integer): Boolean;
var
  Exe: string;
  Argv: array of string;
  i: Integer;
begin
  StdOut := '';
  StdErr := '';
  Code := 127;
  Result := False;
  if Cmd.Count = 0 then
    Exit;
  Exe := Cmd[0];
  if Pos(PathDelim, Exe) = 0 then
  begin
    if Which(Exe) <> '' then
      Exe := Which(Exe)
    else if FileExists(Exe) then
      Exe := ExpandFileName(Exe);
  end;
  SetLength(Argv, Cmd.Count - 1);
  for i := 1 to Cmd.Count - 1 do
    Argv[i - 1] := Cmd[i];
  Result := RunCaptureStreams(Exe, Argv, TimeoutMs, StdOut, StdErr, Code);
end;

function PwshExists(const Pwsh: string): Boolean;
begin
  Result := (Which(Pwsh) <> '') or FileExists(Pwsh);
end;

function AppendFileRaw(const Src, Dst: string): Boolean;
var
  InS, OutS: TFileStream;
begin
  Result := False;
  if not FileExists(Src) then
    Exit;
  InS := TFileStream.Create(Src, fmOpenRead or fmShareDenyNone);
  try
    if FileExists(Dst) then
      OutS := TFileStream.Create(Dst, fmOpenReadWrite or fmShareDenyWrite)
    else
      OutS := TFileStream.Create(Dst, fmCreate);
    try
      OutS.Seek(0, soEnd);
      OutS.CopyFrom(InS, InS.Size);
      Result := True;
    finally
      OutS.Free;
    end;
  finally
    InS.Free;
  end;
end;

function ReindexDb(const Db, RepoRoot: string; EmbedderArgs: TStrings; out Reason: string): Boolean;
var
  Quati, Pwsh, Tmp, Combined, OutBase, Candidate, Src, Capture, CrateHint: string;
  Sources, LynxCmd, PwshCmd, IndexCmd: TStringList;
  i, Code: Integer;
begin
  Result := False;
  Reason := '';
  Quati := Trim(KpGetenv('KP_QUATI_INV_PS1'));
  if Quati = '' then
    Quati := ExpandTildePath('~/Projects/dev/quirky-quati/inv.ps1');
  if not FileExists(Quati) then
  begin
    Reason := 'Quati inv.ps1 ausente: ' + Quati;
    Exit;
  end;
  Pwsh := Trim(KpGetenv('KP_PWSH_BIN'));
  if Pwsh = '' then
    Pwsh := 'pwsh';
  if not PwshExists(Pwsh) then
  begin
    Reason := 'pwsh não encontrado (' + Pwsh + ')';
    Exit;
  end;
  LynxCmd := TStringList.Create;
  Sources := TStringList.Create;
  PwshCmd := TStringList.Create;
  IndexCmd := TStringList.Create;
  try
    ResolveLynxCmd(LynxCmd);
    if LynxCmd.Count = 0 then
    begin
      CrateHint := Trim(KpGetenv('KP_LYNX_CRATE_ROOT'));
      if CrateHint = '' then
        CrateHint := ExpandTildePath('~/Projects/dev/latent-lynx');
      Reason := 'latent-lynx não encontrado (defina KP_LYNX_BIN ou build em ' + CrateHint + ')';
      Exit;
    end;
    CollectSources(RepoRoot, Sources);
    for i := Sources.Count - 1 downto 0 do
      if not (FileExists(Sources[i]) or DirectoryExists(Sources[i])) then
        Sources.Delete(i);
    if Sources.Count = 0 then
    begin
      Reason := 'nenhum diretório/fonte indexável encontrado (KP_LYNX_SOURCE_DIR / LESSONS)';
      Exit;
    end;
    ForceDirectories(ExtractFilePath(Db));
    if FileExists(Db) then
      DeleteFile(Db);
    if not MakePrivateTempDir('kp-lynx-query', Tmp, Reason) then
      Exit;
    try
      Combined := IncludeTrailingPathDelimiter(Tmp) + 'combined.jsonl';
      for i := 0 to Sources.Count - 1 do
      begin
        OutBase := IncludeTrailingPathDelimiter(Tmp) + 'quati-' + IntToStr(i);
        Src := Sources[i];
        PwshCmd.Clear;
        PwshCmd.Add(Pwsh);
        PwshCmd.Add('-NoProfile');
        PwshCmd.Add('-File');
        PwshCmd.Add(Quati);
        PwshCmd.Add('-Path');
        PwshCmd.Add(Src);
        PwshCmd.Add('-OutputBase');
        PwshCmd.Add(OutBase);
        PwshCmd.Add('-Formats');
        PwshCmd.Add('JSONL');
        PwshCmd.Add('-IncludeContent');
        if not RunCmdList(PwshCmd, 120000, Capture, Code) then
        begin
          Reason := 'inv.ps1 falhou para ' + Src + ': ';
          if Trim(Capture) <> '' then
            Reason := Reason + Trim(Capture)
          else
            Reason := Reason + IntToStr(Code);
          Exit;
        end;
        Candidate := OutBase + '.jsonl';
        if not FileExists(Candidate) then
        begin
          Reason := 'inv.ps1 não gerou ' + Candidate;
          Exit;
        end;
        if not AppendFileRaw(Candidate, Combined) then
        begin
          Reason := 'inv.ps1 não gerou ' + Candidate;
          Exit;
        end;
      end;
      IndexCmd.Assign(LynxCmd);
      IndexCmd.Add('--input');
      IndexCmd.Add(Combined);
      IndexCmd.Add('--db');
      IndexCmd.Add(Db);
      IndexCmd.AddStrings(EmbedderArgs);
      if not RunCmdList(IndexCmd, 300000, Capture, Code) then
      begin
        Reason := 'latent-lynx index falhou: ';
        if Trim(Capture) <> '' then
          Reason := Reason + Trim(Capture)
        else
          Reason := Reason + IntToStr(Code);
        Exit;
      end;
    finally
      RemovePrivateTempDir(Tmp);
    end;
    if not FileExists(Db) then
    begin
      Reason := 'latent-lynx index não criou o DB';
      Exit;
    end;
    Result := True;
  finally
    LynxCmd.Free;
    Sources.Free;
    PwshCmd.Free;
    IndexCmd.Free;
  end;
end;

function LynxJsonText(D: TJSONData): string;
begin
  if D = nil then
    Result := ''
  else if D.JSONType = jtString then
    Result := Trim(KpJsonValueUtf8(D))
  else
    Result := Trim(D.AsString);
end;

{ Path do hit: locator.path (contrato #22). id só quando o locator não traz path. }
function LynxHitPath(Item: TJSONObject): string;
var
  Loc: TJSONData;
begin
  Result := '';
  Loc := Item.Find('locator');
  if (Loc <> nil) and (Loc is TJSONObject) then
    Result := LynxJsonText(TJSONObject(Loc).Find('path'));
  if Result = '' then
    Result := LynxJsonText(Item.Find('id'));
end;

function QueryLynx(const Db, Query: string; TopK: Integer; EmbedderArgs: TStrings;
  out Reason: string; out Hits: TJSONArray): Boolean;
var
  LynxCmd, QCmd: TStringList;
  StdOut, StdErr, CrateHint, Ver, Kind, PathStr: string;
  j, Code: Integer;
  Data: TJSONData;
  Root, Item, Hit: TJSONObject;
  Arr: TJSONArray;
  HitsD, DistD, ExcerptD, ScoreD: TJSONData;
begin
  Result := False;
  Reason := '';
  Hits := TJSONArray.Create;
  LynxCmd := TStringList.Create;
  QCmd := TStringList.Create;
  try
    ResolveLynxCmd(LynxCmd);
    if LynxCmd.Count = 0 then
    begin
      CrateHint := Trim(KpGetenv('KP_LYNX_CRATE_ROOT'));
      if CrateHint = '' then
        CrateHint := ExpandTildePath('~/Projects/dev/latent-lynx');
      Reason := 'latent-lynx não encontrado (KP_LYNX_BIN / ' + CrateHint + ')';
      Exit;
    end;
    QCmd.Assign(LynxCmd);
    QCmd.Add('--query');
    QCmd.Add(Query);
    QCmd.Add('--db');
    QCmd.Add(Db);
    QCmd.Add('--top-k');
    QCmd.Add(IntToStr(TopK));
    QCmd.AddStrings(EmbedderArgs);
    if not RunCmdListStreams(QCmd, 120000, StdOut, StdErr, Code) then
    begin
      Reason := 'latent-lynx query falhou: ';
      if Trim(StdOut) <> '' then
        Reason := Reason + Trim(StdOut)
      else if Trim(StdErr) <> '' then
        Reason := Reason + Trim(StdErr)
      else
        Reason := Reason + IntToStr(Code);
      Reason := Reason + DiagSuffix(StdErr);
      Exit;
    end;
    StdOut := Trim(StdOut);
    if StdOut = '' then
    begin
      Result := True;
      Exit;
    end;
    try
      Data := KpJsonParseUtf8(StdOut);
    except
      on E: Exception do
      begin
        Reason := 'latent-lynx stdout JSON inválido: ' + E.Message + DiagSuffix(StdErr);
        Exit;
      end;
    end;
    try
      if not (Data is TJSONObject) then
      begin
        Reason := 'latent-lynx stdout deve ser envelope lynx_query_hits (objeto JSON)' +
          DiagSuffix(StdErr);
        Exit;
      end;
      Root := TJSONObject(Data);
      Ver := LynxJsonText(Root.Find('contract_version'));
      if Ver <> '1.0.0' then
      begin
        Reason := 'latent-lynx contract_version deve ser 1.0.0, recebido "' + Ver + '"' +
          DiagSuffix(StdErr);
        Exit;
      end;
      Kind := LynxJsonText(Root.Find('kind'));
      if Kind <> 'lynx_query_hits' then
      begin
        Reason := 'latent-lynx kind deve ser lynx_query_hits, recebido "' + Kind + '"' +
          DiagSuffix(StdErr);
        Exit;
      end;
      HitsD := Root.Find('hits');
      if not (HitsD is TJSONArray) then
      begin
        Reason := 'latent-lynx envelope sem array hits' + DiagSuffix(StdErr);
        Exit;
      end;
      Arr := TJSONArray(HitsD);
      for j := 0 to Arr.Count - 1 do
      begin
        if not (Arr.Items[j] is TJSONObject) then
          Continue;
        Item := TJSONObject(Arr.Items[j]);
        PathStr := LynxHitPath(Item);
        DistD := Item.Find('distance');
        if (PathStr = '') or (DistD = nil) then
          Continue;
        Hit := TJSONObject.Create;
        Hit.Add('path', KpJsonStr(PathStr));
        Hit.Add('distance', DistD.AsFloat);
        ExcerptD := Item.Find('excerpt');
        if ExcerptD <> nil then
          Hit.Add('excerpt', KpJsonStr(KpJsonValueUtf8(ExcerptD)));
        ScoreD := Item.Find('score');
        if ScoreD <> nil then
          Hit.Add('score', ScoreD.AsFloat);
        Hits.Add(Hit);
      end;
      Result := True;
    finally
      Data.Free;
    end;
  finally
    LynxCmd.Free;
    QCmd.Free;
  end;
end;

function RunLynxQuery(const Opt: TLynxOptions; const RepoRoot: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  Db, Embedder, Reason: string;
  EmbedderArgs: TStringList;
  Hits: TJSONArray;
  Ok: Boolean;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  if Opt.Help then
  begin
    TextErr := UsageLine + LineEnding + LineEnding +
      'Saída (stdout): JSON {"available":bool,"reason"?:str,"embedder":str,"semantic":bool,"hits":[{path,distance,excerpt?,score?},...]}' +
      LineEnding +
      'Embedder: KP_LYNX_EMBEDDER=mock (padrão, não semântico) ou candle, que exige KP_LYNX_MODEL_DIR.' +
      LineEnding +
      'Entrada do latent-lynx: envelope {"contract_version":"1.0.0","kind":"lynx_query_hits","hits":[...]}.' +
      LineEnding;
    Exit;
  end;
  if Opt.UsageError then
  begin
    if (Opt.Unknown = '') or (Opt.Unknown = '--query') then
      TextErr := 'kp-lynx-query: --query é obrigatório' + LineEnding
    else
    begin
      TextErr := 'kp-lynx-query: argumento desconhecido: ' + Opt.Unknown + LineEnding;
      TextErr := TextErr + UsageLine + LineEnding;
    end;
    ExitCode := ExitLynxUsage;
    Exit(False);
  end;

  Db := Trim(KpGetenv('KP_LYNX_DB'));
  if Db = '' then
    Db := ExpandTildePath('~/.cache/kp-lynx/kp.db')
  else
    Db := ExpandTildePath(Db);

  Hits := nil;
  EmbedderArgs := TStringList.Create;
  try
    { Before ReindexDb: a bad configuration must not delete the existing index. }
    if not LynxEmbedderArgs(EmbedderArgs, Embedder, Reason) then
    begin
      TextOut := EmitJson(False, Reason, Embedder, nil);
      Exit;
    end;
    if Embedder = 'mock' then
      TextErr := 'kp-lynx-query: aviso: embedder=mock não é semântico; para busca semântica use ' +
        'KP_LYNX_EMBEDDER=candle e KP_LYNX_MODEL_DIR' + LineEnding;
    if (Opt.Reindex or (not FileExists(Db))) and
      (not ReindexDb(Db, RepoRoot, EmbedderArgs, Reason)) then
    begin
      TextOut := EmitJson(False, Reason, Embedder, nil);
      Exit;
    end;
    Ok := QueryLynx(Db, Opt.Query, Opt.TopK, EmbedderArgs, Reason, Hits);
    if not Ok then
      TextOut := EmitJson(False, Reason, Embedder, Hits)
    else
      TextOut := EmitJson(True, '', Embedder, Hits);
  finally
    EmbedderArgs.Free;
    Hits.Free;
  end;
end;

end.
