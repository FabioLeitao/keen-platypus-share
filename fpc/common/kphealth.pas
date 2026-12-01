unit kphealth;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, kprecords;

const
  ExitHealthFail = 1;
  ExitHealthUsage = 2;

type
  THealthOptions = record
    JsonOut: Boolean;
    Target: string;
    Port: string;
    Scheme: string;
    Mark: Boolean;
    Help: Boolean;
    UsageError: Boolean;
    UsageMsg: string;
    InstallMissing: Boolean;
    YesConfirm: Boolean;
    DryRun: Boolean;
  end;

function ParseHealthArgs(const Args: array of string): THealthOptions;
function SkillHashFromLock(const LockJson, SkillName: string): string;
function SelectTcpPorts(const Port, Scheme: string): string;
function HttpPortFor(const Port, Scheme: string): Integer;
function TcpConnect(const Host: string; Port, TimeoutSec: Integer): Boolean;
function RunHealth(const RepoRoot: string; const Opt: THealthOptions;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;

type
  TKpBuildStampBinary = record
    Name, Path, Sha256: string;
    Sources: TStringArray;
  end;

  TKpBuildStamp = record
    Commit: string;
    Dirty: Boolean;
    HasBinaries: Boolean;
    Binaries: array of TKpBuildStampBinary;
  end;

function ParseKpBuildStamp(const Json: string; out Stamp: TKpBuildStamp;
  out ErrMsg: string): Boolean;
function KpBuildStampPath(const RepoRoot: string): string;
function RepoLooksLikeKpTree(const RepoRoot: string): Boolean;
function TryGitHead(const RepoRoot: string; out Head: string): Boolean;
function GitShortRef(const Ref: string): string;
function ExpandSourcePathspecsForStaleDiff(const Paths: TStringArray): TStringArray;
function GitCommitExists(const RepoRoot, Commit: string): Boolean;
function GitDiffNameOnly(const RepoRoot, FromCommit, ToRef: string;
  const Paths: TStringArray): string;
function GitDiffWorkingNameOnly(const RepoRoot: string;
  const Paths: TStringArray): string;
function NativeBuildStampBinaryWarnDetail(const RepoRoot, StampCommit, Head: string;
  const B: TKpBuildStampBinary): string;

type
  THarnessProviderRow = record
    Name, ProviderKind, Model, BaseUrl: string;
    Active, ApiKeySet: Boolean;
  end;
  THarnessProviderRows = array of THarnessProviderRow;

function ParseHarnessProviderRows(const JsonText: string;
  out Rows: THarnessProviderRows): Boolean;
function FormatHarnessProviderDetail(const Row: THarnessProviderRow): string;
procedure ProbeHarnessAndProviders(const RepoRoot: string; var Sub: TKpCheckList);
procedure ProbeNativeBuildStamp(const RepoRoot: string; var Sub: TKpCheckList);
procedure ProbeSkills(const RepoRoot: string; var Sub: TKpCheckList);

implementation

uses
  {$IFDEF UNIX}BaseUnix, {$ENDIF}Sockets, DateUtils, fpjson, jsonparser, kpcommon, kpinstall,
  kpinference, kpharnessinvoke, kpreviewphased, kpremoraclient, kpversion
  {$IFNDEF UNIX}, ssockets{$ENDIF};

procedure SLWrite(const Path, S: string);
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    SL.Text := S;
    SL.SaveToFile(Path);
  finally
    SL.Free;
  end;
end;

function LoadFile(const Path: string): string;
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Path);
    Result := SL.Text;
  finally
    SL.Free;
  end;
end;

function ParseIsoUtc(const S: string; out DT: TDateTime): Boolean;
var
  T: string;
  Y, Mo, D, H, N, Sec: Integer;
begin
  Result := False;
  T := Trim(S);
  if Length(T) < 19 then
    Exit;
  Y := StrToIntDef(Copy(T, 1, 4), 0);
  Mo := StrToIntDef(Copy(T, 6, 2), 0);
  D := StrToIntDef(Copy(T, 9, 2), 0);
  H := StrToIntDef(Copy(T, 12, 2), 0);
  N := StrToIntDef(Copy(T, 15, 2), 0);
  Sec := StrToIntDef(Copy(T, 18, 2), 0);
  if (Y < 1) or (Mo < 1) or (D < 1) then
    Exit;
  try
    DT := EncodeDate(Y, Mo, D) + EncodeTime(H, N, Sec, 0);
    Result := True;
  except
    Result := False;
  end;
end;

function ParseHealthArgs(const Args: array of string): THealthOptions;
var
  i: Integer;
begin
  Result.JsonOut := False;
  Result.Target := '';
  Result.Port := '';
  Result.Scheme := '';
  Result.Mark := False;
  Result.Help := False;
  Result.UsageError := False;
  Result.UsageMsg := '';
  Result.InstallMissing := False;
  Result.YesConfirm := False;
  Result.DryRun := False;
  i := 0;
  while i <= High(Args) do
  begin
    if Args[i] = '--json' then
      Result.JsonOut := True
    else if Args[i] = '--target' then
    begin
      if i + 1 > High(Args) then
        Result.Target := ''
      else
      begin
        Inc(i);
        Result.Target := Args[i];
      end;
    end
    else if Args[i] = '--port' then
    begin
      if i + 1 > High(Args) then
        Result.Port := ''
      else
      begin
        Inc(i);
        Result.Port := Args[i];
      end;
    end
    else if Args[i] = '--http' then
      Result.Scheme := 'http'
    else if Args[i] = '--https' then
      Result.Scheme := 'https'
    else if Args[i] = '--mark-scan-ok' then
      Result.Mark := True
    else if Args[i] = '--install-missing' then
      Result.InstallMissing := True
    else if Args[i] = '--yes' then
      Result.YesConfirm := True
    else if Args[i] = '--dry-run' then
      Result.DryRun := True
    else if (Args[i] = '-h') or (Args[i] = '--help') then
      Result.Help := True
    else
    begin
      Result.UsageError := True;
      Result.UsageMsg := 'kp-health: opção desconhecida: ' + Args[i];
      Exit;
    end;
    Inc(i);
  end;
end;

function SkillHashFromLock(const LockJson, SkillName: string): string;
var
  Data, Found: TJSONData;
  Item: TJSONObject;
begin
  Result := '';
  if Trim(LockJson) = '' then
    Exit;
  try
    Data := GetJSON(LockJson);
  except
    Exit;
  end;
  try
    if not (Data is TJSONObject) then
      Exit;
    Found := TJSONObject(Data).Find(SkillName);
    if not (Found is TJSONObject) then
      Exit;
    Item := TJSONObject(Found);
    Result := Item.Get('hash', '');
  finally
    Data.Free;
  end;
end;

function SelectTcpPorts(const Port, Scheme: string): string;
begin
  if (Port = '') and (Scheme = '') then
    Result := '80 443'
  else if Port <> '' then
    Result := Port
  else if Scheme = 'https' then
    Result := '443'
  else
    Result := '80';
end;

function HttpPortFor(const Port, Scheme: string): Integer;
begin
  if Port <> '' then
    Result := StrToIntDef(Port, 80)
  else if Scheme = 'https' then
    Result := 443
  else
    Result := 80;
end;

function TcpConnect(const Host: string; Port, TimeoutSec: Integer): Boolean;
{$IFDEF UNIX}
var
  Sock: LongInt;
  Addr: TInetSockAddr;
  TV: TTimeVal;
  Fds: TFDSet;
  Fl: Integer;
  Rc, Err: Integer;
  Len: TSockLen;
begin
  Result := False;
  Sock := fpSocket(AF_INET, SOCK_STREAM, 0);
  if Sock < 0 then
    Exit;
  try
    Fl := FpFcntl(Sock, F_GETFL, 0);
    FpFcntl(Sock, F_SETFL, Fl or O_NONBLOCK);
    FillChar(Addr, SizeOf(Addr), 0);
    Addr.sin_family := AF_INET;
    Addr.sin_port := htons(Word(Port));
    Addr.sin_addr := StrToNetAddr(Host);
    if Addr.sin_addr.s_addr = 0 then
      Addr.sin_addr := StrToHostAddr(Host);
    Rc := fpConnect(Sock, @Addr, SizeOf(Addr));
    if Rc = 0 then
      Exit(True);
    if (fpGetErrno <> ESysEINPROGRESS) and (fpGetErrno <> ESysEAGAIN) then
      Exit(False);
    fpFD_ZERO(Fds);
    fpFD_SET(Sock, Fds);
    TV.tv_sec := TimeoutSec;
    TV.tv_usec := 0;
    Rc := fpSelect(Sock + 1, nil, @Fds, nil, @TV);
    if Rc <= 0 then
      Exit(False);
    Err := 0;
    Len := SizeOf(Err);
    if fpGetSockOpt(Sock, SOL_SOCKET, SO_ERROR, @Err, @Len) <> 0 then
      Exit(False);
    Result := Err = 0;
  finally
    fpClose(Sock);
  end;
end;
{$ELSE}
var
  Sock: TInetSocket;
begin
  Result := False;
  try
    Sock := TInetSocket.Create(Host, Port);
    try
      Result := True;
    finally
      Sock.Free;
    end;
  except
    Result := False;
  end;
end;
{$ENDIF}

function DnsLookup(const Target: string; out Resolved: string): Boolean;
var
  Combined: string;
  Code: Integer;
  SL: TStringList;
  Line: string;
  Sp: Integer;
begin
  Resolved := '';
  Result := False;
  if StrToHostAddr(Target).s_addr <> 0 then
  begin
    Resolved := Target;
    Exit(True);
  end;
  if not RunCaptureWhich('getent', ['hosts', Target], 5000, Combined, Code) then
    Exit;
  SL := TStringList.Create;
  try
    SL.Text := Combined;
    if SL.Count = 0 then
      Exit;
    Line := Trim(SL[0]);
    Sp := Pos(' ', Line);
    if Sp = 0 then
      Resolved := Line
    else
      Resolved := Copy(Line, 1, Sp - 1);
    Result := Resolved <> '';
  finally
    SL.Free;
  end;
end;

function GitShortRef(const Ref: string): string;
var
  R: string;
begin
  R := Trim(Ref);
  if Length(R) > 7 then
    Result := Copy(R, 1, 7)
  else
    Result := R;
end;

function ParseKpBuildStamp(const Json: string; out Stamp: TKpBuildStamp;
  out ErrMsg: string): Boolean;
var
  Data: TJSONData;
  Obj, BinObj: TJSONObject;
  Arr, SrcArr: TJSONArray;
  i, j: Integer;
  B: TKpBuildStampBinary;
begin
  ErrMsg := '';
  Stamp.Commit := '';
  Stamp.Dirty := False;
  Stamp.HasBinaries := False;
  Stamp.Binaries := nil;
  Result := False;
  try
    Data := GetJSON(Json);
    try
      if not (Data is TJSONObject) then
      begin
        ErrMsg := 'not an object';
        Exit;
      end;
      Obj := TJSONObject(Data);
      if Obj.Find('commit') <> nil then
        Stamp.Commit := Trim(Obj.Get('commit', ''));
      if Obj.Find('dirty') <> nil then
        Stamp.Dirty := Obj.Get('dirty', False);
      if Obj.Find('binaries') = nil then
      begin
        Result := Stamp.Commit <> '';
        Exit;
      end;
      if not (Obj.Find('binaries') is TJSONArray) then
      begin
        ErrMsg := 'binaries not an array';
        Exit;
      end;
      Arr := TJSONArray(Obj.Find('binaries'));
      Stamp.HasBinaries := True;
      for i := 0 to Arr.Count - 1 do
      begin
        if not (Arr.Items[i] is TJSONObject) then
          Continue;
        BinObj := TJSONObject(Arr.Items[i]);
        B.Name := Trim(BinObj.Get('name', ''));
        B.Path := Trim(BinObj.Get('path', ''));
        B.Sha256 := Trim(BinObj.Get('sha256', ''));
        B.Sources := nil;
        if BinObj.Find('sources') is TJSONArray then
        begin
          SrcArr := TJSONArray(BinObj.Find('sources'));
            SetLength(B.Sources, SrcArr.Count);
            for j := 0 to SrcArr.Count - 1 do
              B.Sources[j] := Trim(SrcArr.Items[j].AsString);
        end;
        SetLength(Stamp.Binaries, Length(Stamp.Binaries) + 1);
        Stamp.Binaries[High(Stamp.Binaries)] := B;
      end;
      Result := Stamp.Commit <> '';
    finally
      Data.Free;
    end;
  except
    on E: Exception do
      ErrMsg := E.Message;
  end;
end;

function KpBuildStampPath(const RepoRoot: string): string;
begin
  Result := IncludeTrailingPathDelimiter(RepoRoot) + 'bin/.kp-build-stamp';
end;

function RepoLooksLikeKpTree(const RepoRoot: string): Boolean;
begin
  Result := FileExists(
    IncludeTrailingPathDelimiter(RepoRoot) + 'go' + PathDelim + 'kp-recon' +
    PathDelim + 'go.mod');
end;

function TryGitHead(const RepoRoot: string; out Head: string): Boolean;
var
  Combined: string;
  Code: Integer;
begin
  Result := False;
  Head := '';
  if not RepoLooksLikeKpTree(RepoRoot) then
    Exit;
  if not CommandExists('git') then
    Exit;
  if not RunCaptureWhich('git', ['-C', RepoRoot, 'rev-parse', 'HEAD'], 30000,
    Combined, Code) then
    Exit;
  if Code <> 0 then
    Exit;
  Head := Trim(FirstLine(Combined));
  Result := Length(Head) >= 7;
end;

function ExpandSourcePathspecsForStaleDiff(const Paths: TStringArray): TStringArray;
var
  i, j, N: Integer;
  Prefix: string;
begin
  N := 0;
  for i := 0 to High(Paths) do
    if Trim(Paths[i]) <> '' then
      N := N + 4;
  SetLength(Result, N);
  j := 0;
  for i := 0 to High(Paths) do
  begin
    Prefix := Trim(Paths[i]);
    if Prefix = '' then
      Continue;
    Result[j] := Prefix;
    Inc(j);
    Result[j] := ':(exclude)' + Prefix + '/**/*_test.go';
    Inc(j);
    Result[j] := ':(exclude)' + Prefix + '/**/testdata/**';
    Inc(j);
    Result[j] := ':(exclude)' + Prefix + '/**/*.md';
    Inc(j);
  end;
end;

function GitCommitExists(const RepoRoot, Commit: string): Boolean;
var
  Combined: string;
  Code: Integer;
begin
  Result := False;
  if (Trim(Commit) = '') or (not CommandExists('git')) then
    Exit;
  if not RunCaptureWhich('git',
    ['-C', RepoRoot, 'cat-file', '-e', Trim(Commit) + '^{commit}'], 30000,
    Combined, Code) then
    Exit;
  Result := Code = 0;
end;

function GitDiffNameOnly(const RepoRoot, FromCommit, ToRef: string;
  const Paths: TStringArray): string;
var
  Combined: string;
  Code: Integer;
  Args: array of string;
  Expanded: TStringArray;
  i: Integer;
begin
  Result := '';
  if (Length(Paths) = 0) or (not CommandExists('git')) then
    Exit;
  if not GitCommitExists(RepoRoot, FromCommit) then
    Exit;
  Expanded := ExpandSourcePathspecsForStaleDiff(Paths);
  if Length(Expanded) = 0 then
    Exit;
  SetLength(Args, 7 + Length(Expanded));
  Args[0] := '-C';
  Args[1] := RepoRoot;
  Args[2] := 'diff';
  Args[3] := '--name-only';
  Args[4] := FromCommit;
  Args[5] := ToRef;
  Args[6] := '--';
  for i := 0 to High(Expanded) do
    Args[7 + i] := Expanded[i];
  if not RunCaptureWhich('git', Args, 30000, Combined, Code) then
    Exit;
  if Code <> 0 then
    Exit;
  Result := Combined;
end;

function GitDiffWorkingNameOnly(const RepoRoot: string;
  const Paths: TStringArray): string;
var
  Combined: string;
  Code: Integer;
  Args: array of string;
  Expanded: TStringArray;
  i: Integer;
begin
  Result := '';
  if (Length(Paths) = 0) or (not CommandExists('git')) then
    Exit;
  Expanded := ExpandSourcePathspecsForStaleDiff(Paths);
  if Length(Expanded) = 0 then
    Exit;
  SetLength(Args, 6 + Length(Expanded));
  Args[0] := '-C';
  Args[1] := RepoRoot;
  Args[2] := 'diff';
  Args[3] := '--name-only';
  Args[4] := 'HEAD';
  Args[5] := '--';
  for i := 0 to High(Expanded) do
    Args[6 + i] := Expanded[i];
  if not RunCaptureWhich('git', Args, 30000, Combined, Code) then
    Exit;
  if Code <> 0 then
    Exit;
  Result := Combined;
end;

function SummarizeDiffPaths(const DiffOut: string; MaxLines: Integer): string;
var
  SL: TStringList;
  i, N: Integer;
  Parts: string;
begin
  Parts := '';
  SL := TStringList.Create;
  try
    SL.Text := DiffOut;
    N := 0;
    for i := 0 to SL.Count - 1 do
    begin
      if Trim(SL[i]) = '' then
        Continue;
      if N >= MaxLines then
        Break;
      if Parts <> '' then
        Parts := Parts + ', ';
      Parts := Parts + Trim(SL[i]);
      Inc(N);
    end;
    if CountNonEmptyLines(DiffOut) > MaxLines then
      Parts := Parts + ', …';
    Result := Parts;
  finally
    SL.Free;
  end;
end;

function NativeBuildStampBinaryWarnDetail(const RepoRoot, StampCommit, Head: string;
  const B: TKpBuildStampBinary): string;
var
  FullPath, GotHash, DiffOut, WorkDiff, Tail: string;
begin
  Result := '';
  FullPath := IncludeTrailingPathDelimiter(RepoRoot) + StringReplace(B.Path, '/',
    PathDelim, [rfReplaceAll]);
  if not FileExists(FullPath) then
  begin
    Result := B.Name + ' carimbo=' + GitShortRef(StampCommit) + ' HEAD=' +
      GitShortRef(Head) + ' (binário ausente: ' + B.Path + ')';
    Exit;
  end;
  GotHash := FileSHA256Hex(FullPath);
  if (B.Sha256 <> '') and (not SameText(GotHash, B.Sha256)) then
  begin
    Result := B.Name + ' carimbo=' + GitShortRef(StampCommit) + ' HEAD=' +
      GitShortRef(Head) + ' (sha256 diverge de ' + B.Path + ')';
    Exit;
  end;
  DiffOut := GitDiffNameOnly(RepoRoot, StampCommit, 'HEAD', B.Sources);
  WorkDiff := GitDiffWorkingNameOnly(RepoRoot, B.Sources);
  if (Trim(DiffOut) = '') and (Trim(WorkDiff) = '') then
    Exit;
  Tail := '';
  if Trim(DiffOut) <> '' then
    Tail := SummarizeDiffPaths(DiffOut, 3);
  if Trim(WorkDiff) <> '' then
  begin
    if Tail <> '' then
      Tail := Tail + '; ';
    Tail := Tail + 'não commitado: ' + SummarizeDiffPaths(WorkDiff, 3);
  end;
  if Tail = '' then
    Exit;
  Result := B.Name + ' carimbo=' + GitShortRef(StampCommit) + ' HEAD=' +
    GitShortRef(Head) + ' ' + Tail;
end;

function ParseHarnessProviderRows(const JsonText: string;
  out Rows: THarnessProviderRows): Boolean;
var
  Start: Integer;
  Data: TJSONData;
  Arr: TJSONArray;
  Item: TJSONObject;
  i, N: Integer;
begin
  SetLength(Rows, 0);
  Result := False;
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
    if not (TJSONObject(Data).Find('providers') is TJSONArray) then
      Exit;
    Arr := TJSONArray(TJSONObject(Data).Find('providers'));
    N := 0;
    for i := 0 to Arr.Count - 1 do
    begin
      if not (Arr.Items[i] is TJSONObject) then
        Continue;
      Item := TJSONObject(Arr.Items[i]);
      SetLength(Rows, N + 1);
      Rows[N].Name := Item.Get('name', '');
      Rows[N].ProviderKind := Item.Get('providerKind', '');
      Rows[N].Model := Item.Get('model', '');
      Rows[N].BaseUrl := Item.Get('baseUrl', '');
      Rows[N].Active := Item.Get('active', False);
      Rows[N].ApiKeySet := Item.Get('apiKeySet', False);
      Inc(N);
    end;
    Result := N > 0;
  finally
    Data.Free;
  end;
end;

function FormatHarnessProviderDetail(const Row: THarnessProviderRow): string;
var
  Host, ActiveS, KeyS: string;
begin
  Host := BaseUrlHost(Row.BaseUrl);
  if Row.Active then
    ActiveS := 'sim'
  else
    ActiveS := 'não';
  if Row.ApiKeySet then
    KeyS := 'sim'
  else
    KeyS := 'não';
  Result := 'kind=' + Row.ProviderKind + ' model=' + Row.Model + ' host=' + Host +
    ' active=' + ActiveS + ' key configurada: ' + KeyS;
end;

function OllamaTagToCheck(const Model: string): Boolean;
begin
  Result := (Model <> '') and (Pos('/', Model) = 0);
end;

{ True when `ollama show` printed a Capabilities section that lists tools.
  SawSection is false when the text has no Capabilities heading. }
function OllamaShowListsTools(const ShowText: string; out SawSection: Boolean): Boolean;
var
  Lines: TStringList;
  i: Integer;
  Line, Trimmed: string;
  InCaps: Boolean;
begin
  Result := False;
  SawSection := False;
  InCaps := False;
  Lines := TStringList.Create;
  try
    Lines.Text := ShowText;
    for i := 0 to Lines.Count - 1 do
    begin
      Line := Lines[i];
      Trimmed := Trim(Line);
      if Trimmed = '' then
        Continue;
      if InCaps and (Line <> '') and (Line[1] <> ' ') and (Line[1] <> #9) then
        InCaps := False;
      if LowerCase(Trimmed) = 'capabilities' then
      begin
        SawSection := True;
        InCaps := True;
        Continue;
      end;
      if InCaps and (LowerCase(Trimmed) = 'tools') then
        Result := True;
    end;
  finally
    Lines.Free;
  end;
end;

procedure OllamaNames(const Listing: string; const Names: TStringList);
var
  Lines: TStringList;
  i: Integer;
  Name: string;
begin
  Lines := TStringList.Create;
  try
    Lines.Text := Listing;
    for i := 0 to Lines.Count - 1 do
    begin
      Name := Trim(Lines[i]);
      if Name = '' then
        Continue;
      if Pos(' ', Name) > 0 then
        Name := Copy(Name, 1, Pos(' ', Name) - 1);
      if UpperCase(Name) = 'NAME' then
        Continue;
      Names.Add(Name);
    end;
  finally
    Lines.Free;
  end;
end;

function SameBinPath(const A, B: string): Boolean;
begin
  Result := ExpandFileName(A) = ExpandFileName(B);
end;

procedure ProbeHarnessAndProviders(const RepoRoot: string; var Sub: TKpCheckList);
const
  ProvidersTimeoutMs = 10000;
var
  Exe, Err, Combined, VerLine, VerSt, VerDet, HarnessName, Level, Host, ShowText: string;
  Code, ShowCode: Integer;
  Profiles: TProfileList;
  Rows: THarnessProviderRows;
  OllamaHave: TStringList;
  Listing, Detail, Tbl, TblPath, TblWhy: string;
  ListOk, SawCaps, HasTools: Boolean;
  i: Integer;
begin
  HarnessName := HarnessCmd;
  if not HarnessExecutable(Exe, Err, Code) then
  begin
    AppendCheck(Sub, 'fail', HarnessName, 'não encontrado no PATH');
    Exit;
  end;
  if not InvokeHarnessRaw(['--version'], 10000, Combined, Code) or (Code <> 0) then
    AppendCheck(Sub, 'fail', HarnessName, 'presente no PATH mas --version falhou')
  else
  begin
    VerLine := Trim(FirstLine(Combined));
    AppendCheck(Sub, 'ok', HarnessName, Exe + ' - ' + VerLine);
    { 5.10 (#472): shared, harness-agnostic recommendation (KP_HARNESS_CMD). }
    JudgeHarnessRecommendation(HarnessName, VerLine, VerSt, VerDet);
    if VerSt = 'warn' then AppendCheck(Sub, VerSt, 'harness-recommended', VerDet);
  end;
  { #469/#471: model-free tool list is the zero's; KP_HARNESS_EXEC_SUBCOMMAND is probed too. }
  if not HarnessIsZero then
    AppendCheck(Sub, 'info', 'harness-tools',
      'sonda ' + HarnessSubcommand + ' --plan --list-tools é do zero; não verificada para ' + HarnessName)
  else if not InvokeHarnessRaw([HarnessSubcommand, '--plan', '--list-tools'], 8000, Combined, Code) or
    (Code <> 0) then
    AppendCheck(Sub, 'fail', 'harness-tools', HarnessSubcommand + ' --plan --list-tools falhou')
  else
  begin
    if not ToolListHasName(Combined, 'skill') then
      AppendCheck(Sub, 'fail', 'harness-tools', 'tool skill ausente em ' + HarnessSubcommand +
        ' --plan --list-tools')
    else
      AppendCheck(Sub, 'ok', 'harness-tools', 'skill');
    if ToolListHasName(Combined, 'ask_user') then
      AppendCheck(Sub, 'info', 'harness-tools',
        'ask_user visível na lista padrão; o exec do faseado não a inclui');
  end;
  if not InvokeHarnessRaw(['providers', 'list', '--json'], ProvidersTimeoutMs,
    Combined, Code) or (Code <> 0) then
  begin
    AppendCheck(Sub, 'info', 'harness-providers',
      'não foi possível ler providers list do harness');
    Exit;
  end;
  if not ParseHarnessProviderRows(Combined, Rows) then
  begin
    AppendCheck(Sub, 'info', 'harness-providers',
      'não foi possível ler providers list do harness');
    Exit;
  end;
  Profiles := ParseProviderProfiles(Combined);
  OllamaHave := TStringList.Create;
  try
    ListOk := RunCaptureWhich('ollama', ['list'], 15000, Listing, Code);
    if ListOk then
      OllamaNames(Listing, OllamaHave);
    for i := 0 to High(Rows) do
    begin
      Host := BaseUrlHost(Rows[i].BaseUrl);
      Detail := FormatHarnessProviderDetail(Rows[i]);
      if not HostIsLocal(Host) then
        Level := 'info'
      else if not OllamaTagToCheck(Rows[i].Model) then
        Level := 'ok'
      else if not ListOk then
      begin
        Level := 'warn';
        Detail := Detail + ' ollama list indisponível; tag não confirmada';
      end
      else if OllamaHave.IndexOf(Rows[i].Model) < 0 then
      begin
        Detail := Detail + ' tag ausente no ollama list';
        if Rows[i].Active then
          Level := 'fail'
        else
        begin
          Level := 'warn';
          Detail := Detail + '; rode kp-doctor';
        end;
      end
      else if not RunCaptureWhich('ollama', ['show', Rows[i].Model], 15000, ShowText, ShowCode) or
        (ShowCode <> 0) then
      begin
        Level := 'warn';
        Detail := Detail + ' ollama show indisponível; capability tools não confirmada';
      end
      else
      begin
        HasTools := OllamaShowListsTools(ShowText, SawCaps);
        if not SawCaps then
        begin
          Level := 'warn';
          Detail := Detail + ' ollama show sem seção Capabilities; capability tools não confirmada';
        end
        else if not HasTools then
        begin
          Detail := Detail + ' capability tools ausente';
          if Rows[i].Active then
            Level := 'fail'
          else
          begin
            Level := 'warn';
            Detail := Detail + '; rode kp-doctor';
          end;
        end
        else
          Level := 'ok';
      end;
      AppendCheck(Sub, Level, 'provider ' + Rows[i].Name, Detail);
    end;
  finally
    OllamaHave.Free;
  end;
  { #476/#475: egress comes from the installed family table, never the host. }
  Tbl := LoadInstalledFamilyTable(RepoRoot, '', TblPath, TblWhy);
  if Tbl = '' then
    AppendCheck(Sub, 'warn', 'harness-family-table',
      'tabela de famílias ' + TblWhy + ': ' + TblPath + '; o egress do provider ativo é ' +
      'classificado só pelo host, e kp-review-phased, kp-issue-triage e kp-validate-phased recusam rodar');
  SetPhasedFamilyTable(Tbl);
  try
    for i := 0 to High(Profiles) do
    begin
      if not Profiles[i].Active then
        Continue;
      if ProfileIsExternal(Profiles[i].Name, Profiles) then
      begin
        Host := BaseUrlHost(Profiles[i].BaseUrl);
        AppendCheck(Sub, 'warn', 'harness-provider-active',
          'provider ativo é externo (' + Profiles[i].Name + ' → ' + Host +
          '): chamadas do harness sem perfil explícito saem desta máquina; o KP ' +
          'escolhe o perfil por chamada (--profile / ZERO_PROVIDER), mas ferramentas ' +
          'fora do KP não');
      end;
      Break;
    end;
  finally
    SetPhasedFamilyTable('');
  end;
end;

procedure ProbeNativeBuildStamp(const RepoRoot: string; var Sub: TKpCheckList);
var
  Path, Json, Head, Detail, Err: string;
  Stamp: TKpBuildStamp;
  i, StaleN: Integer;
begin
  if not RepoLooksLikeKpTree(RepoRoot) then
    Exit;
  Path := KpBuildStampPath(RepoRoot);
  if not FileExists(Path) then
  begin
    AppendCheck(Sub, 'info', 'native-build-stamp',
      'sem carimbo em bin/.kp-build-stamp (rode scripts/build-native-bins.sh após mudanças no código)');
    Exit;
  end;
  Json := Trim(LoadFile(Path));
  if not ParseKpBuildStamp(Json, Stamp, Err) then
  begin
    AppendCheck(Sub, 'info', 'native-build-stamp',
      'carimbo ilegível em bin/.kp-build-stamp');
    Exit;
  end;
  if Stamp.Commit = '' then
  begin
    AppendCheck(Sub, 'info', 'native-build-stamp',
      'carimbo sem commit em bin/.kp-build-stamp');
    Exit;
  end;
  if not TryGitHead(RepoRoot, Head) then
    Exit;
  if not GitCommitExists(RepoRoot, Stamp.Commit) then
  begin
    AppendCheck(Sub, 'warn', 'native-build-stamp',
      'commit do carimbo ' + GitShortRef(Stamp.Commit) +
      ' não existe neste repositório: rode scripts/build-native-bins.sh');
    Exit;
  end;
  if not Stamp.HasBinaries then
  begin
    if SameText(Stamp.Commit, Head) then
      Exit;
    Detail := 'carimbo=' + GitShortRef(Stamp.Commit) + ' HEAD=' + GitShortRef(Head);
    if Stamp.Dirty then
      Detail := Detail + ' (dirty build)';
    AppendCheck(Sub, 'warn', 'native-build-stamp',
      'binários nativos possivelmente defasados: ' + Detail);
    Exit;
  end;
  if Stamp.Dirty then
    AppendCheck(Sub, 'info', 'native-build-stamp',
      'carimbo de build com árvore dirty: reconstrua com a árvore limpa para um carimbo confiável');
  StaleN := 0;
  for i := 0 to High(Stamp.Binaries) do
  begin
    Detail := NativeBuildStampBinaryWarnDetail(RepoRoot, Stamp.Commit, Head,
      Stamp.Binaries[i]);
    if Detail = '' then
      Continue;
    AppendCheck(Sub, 'warn', 'native-build-stamp', Detail);
    Inc(StaleN);
  end;
  if StaleN = 0 then
    AppendCheck(Sub, 'info', 'native-build-stamp',
      Format('binários nativos alinhados ao código (%d verificados, carimbo=%s)',
        [Length(Stamp.Binaries), GitShortRef(Stamp.Commit)]));
end;

procedure ProbeBins(const RepoRoot: string; var Sub: TKpCheckList);
var
  BinDir, Tool, TName, Resolved: string;
  Info: TSearchRec;
  Names: TStringList;
  i: Integer;
begin
  // FindFirst/FindNext returns raw filesystem order, not sorted — bash's
  // `for tool in "$BINDIR"/*` glob is sorted (default C-ish collation), so
  // this collects names first and sorts before reporting, to stay a faithful
  // port (same order, not just same set).
  BinDir := IncludeTrailingPathDelimiter(RepoRoot) + 'bin';
  Names := TStringList.Create;
  try
    Names.Sorted := True;
    Names.Duplicates := dupIgnore;
    if FindFirst(IncludeTrailingPathDelimiter(BinDir) + '*', faAnyFile, Info) = 0 then
    begin
      try
        repeat
          if (Info.Name = '.') or (Info.Name = '..') then
            Continue;
          if (Info.Attr and faDirectory) <> 0 then
            Continue;
          Tool := IncludeTrailingPathDelimiter(BinDir) + Info.Name;
{$IFDEF UNIX}
          if fpAccess(PChar(Tool), X_OK) <> 0 then
            Continue;
{$ELSE}
          if not FileExists(Tool) then
            Continue;
{$ENDIF}
          Names.Add(Info.Name);
        until FindNext(Info) <> 0;
      finally
        FindClose(Info);
      end;
    end;
    for i := 0 to Names.Count - 1 do
    begin
      TName := Names[i];
      Tool := IncludeTrailingPathDelimiter(BinDir) + TName;
      Resolved := Which(TName);
      if Resolved = '' then
        AppendCheck(Sub, 'info', 'bin/' + TName, 'executável, fora do PATH')
      else if SameBinPath(Resolved, Tool) then
        AppendCheck(Sub, 'ok', 'bin/' + TName, 'executável, no PATH')
      else
        AppendCheck(Sub, 'warn', 'bin/' + TName,
          'PATH resolve ' + Resolved + ' e o checkout tem ' + Tool);
    end;
  finally
    Names.Free;
  end;
end;

procedure ProbeSkills(const RepoRoot: string; var Sub: TKpCheckList);
var
  Names, Paths: TStringList;
  LockPath, LockJson, Hex, RepoHash, Installed: string;
  i: Integer;
  SL: TStringList;
begin
  { keen-platypus#469: skills.lock and `zero skills add` are the zero's. }
  if not HarnessIsZero then
  begin
    AppendCheck(Sub, 'info', 'skills',
      'skills.lock é do zero; com o harness ' + HarnessCmd +
      ', confira as skills pelo mecanismo dele');
    Exit;
  end;
  LockPath := KpGetenv('KP_HEALTH_ZERO_SKILLS_LOCK');
  if LockPath = '' then
    LockPath := IncludeTrailingPathDelimiter(KpGetenv('HOME')) +
      '.local/share/zero/skills/skills.lock';
  Names := TStringList.Create;
  Paths := TStringList.Create;
  try
    CollectSkillDirs(RepoRoot, Names, Paths);
    for i := 0 to Names.Count - 1 do
    begin
      Hex := FileSHA256Hex(IncludeTrailingPathDelimiter(Paths[i]) + 'SKILL.md');
      if Hex = '' then
      begin
        AppendCheck(Sub, 'fail', 'skill ' + Names[i],
          'não deu pra calcular hash do SKILL.md do repo');
        Continue;
      end;
      RepoHash := 'sha256:' + Hex;
      if not FileExists(LockPath) then
      begin
        AppendCheck(Sub, 'info', 'skill ' + Names[i],
          'zero skills nunca usado neste host (sem skills.lock) — rode: kp-harness-setup');
        Continue;
      end;
      SL := TStringList.Create;
      try
        SL.LoadFromFile(LockPath);
        LockJson := SL.Text;
      finally
        SL.Free;
      end;
      Installed := SkillHashFromLock(LockJson, Names[i]);
      if Installed = '' then
        AppendCheck(Sub, 'fail', 'skill ' + Names[i],
          'não instalada em ~/.local/share/zero/skills (rode: kp-harness-setup)')
      else if Installed = RepoHash then
        AppendCheck(Sub, 'ok', 'skill ' + Names[i], 'instalada, hash bate com o repo')
      else
        AppendCheck(Sub, 'fail', 'skill ' + Names[i],
          'instalada mas DESATUALIZADA vs. repo (rode: kp-harness-setup)');
    end;
  finally
    Names.Free;
    Paths.Free;
  end;
end;

function KpFpJsonAsAsciiUtf8(const Data: TJSONData): string;
var
  O: TJSONObject;
  A: TJSONArray;
  i: Integer;
begin
  if Data = nil then
    Exit('null');
  if Data is TJSONString then
    Exit('"' + JsonEscape(TJSONString(Data).AsString) + '"');
  if Data is TJSONNumber then
    Exit(TJSONNumber(Data).AsString);
  if Data is TJSONBoolean then
  begin
    if TJSONBoolean(Data).AsBoolean then
      Exit('true');
    Exit('false');
  end;
  if Data is TJSONNull then
    Exit('null');
  case Data.JSONType of
    jtArray:
      begin
        A := TJSONArray(Data);
        Result := '[ ';
        for i := 0 to A.Count - 1 do
        begin
          if i > 0 then
            Result := Result + ', ';
          Result := Result + KpFpJsonAsAsciiUtf8(A.Items[i]);
        end;
        Result := Result + ' ]';
      end;
    jtObject:
      begin
        O := TJSONObject(Data);
        Result := '{ ';
        for i := 0 to O.Count - 1 do
        begin
          if i > 0 then
            Result := Result + ', ';
          Result := Result + '"' + JsonEscape(O.Names[i]) + '" : ' +
            KpFpJsonAsAsciiUtf8(O.Items[i]);
        end;
        Result := Result + ' }';
      end;
  else
    Result := 'null';
  end;
end;

function RunHealth(const RepoRoot: string; const Opt: THealthOptions;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  Sub, Tgt, Tier0, All: TKpCheckList;
  StateDir, StateFile, Combined, Resolved, Ports, PItem, HarnessBin: string;
  TimeoutSec, PortNum, Code, HttpP, NOk, NFail, NInfo, AgeH: Integer;
  LastOk: string;
  LastDT: TDateTime;
  DnsOk: Boolean;
  PortList: TStringList;
  i: Integer;
  Inf: TJSONObject;
  Data: TJSONData;
  InfReachOther: Boolean;
  ReachD, BackendD: TJSONData;
  PreOut: string;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  if Opt.Help then
  begin
    TextOut :=
      'uso: kp-health [--json] [--target HOST [--port N] [--http|--https]] [--mark-scan-ok]' +
      LineEnding +
      '              [--install-missing [--yes] [--dry-run]]  (TTY: s/N; CI exige --yes)' + LineEnding;
    Exit;
  end;
  if Opt.UsageError then
  begin
    TextErr := Opt.UsageMsg + LineEnding +
      'uso: kp-health [--json] [--target HOST [--port N] [--http|--https]] [--mark-scan-ok]' +
      LineEnding;
    ExitCode := ExitHealthUsage;
    Exit(False);
  end;
  if (Opt.Scheme <> '') and (Opt.Target = '') then
  begin
    TextErr := 'kp-health: --http/--https exige --target' + LineEnding;
    ExitCode := ExitHealthUsage;
    Exit(False);
  end;
  if (Opt.Port <> '') and (Opt.Target = '') then
  begin
    TextErr := 'kp-health: --port exige --target' + LineEnding;
    ExitCode := ExitHealthUsage;
    Exit(False);
  end;
  if not IsHealthTargetSafe(Opt.Target) then
  begin
    TextErr := 'kp-health: alvo inválido (só letras/números/./-/_): ' + Opt.Target + LineEnding;
    ExitCode := ExitHealthUsage;
    Exit(False);
  end;
  if Opt.Port <> '' then
  begin
    if not IsHealthPortValid(Opt.Port, PortNum) then
    begin
      TextErr := 'kp-health: --port inválido: ' + Opt.Port + LineEnding;
      ExitCode := ExitHealthUsage;
      Exit(False);
    end;
  end;

  StateDir := KpGetenv('KP_HEALTH_STATE_DIR');
  if StateDir = '' then
  begin
    Combined := KpGetenv('HOME');
    if Combined = '' then
      Combined := KpGetenv('USERPROFILE');
    StateDir := IncludeTrailingPathDelimiter(Combined) + '.local/share/kp-health';
  end;
  StateFile := IncludeTrailingPathDelimiter(StateDir) + 'last-scan-ok';
  TimeoutSec := StrToIntDef(KpGetenv('KP_HEALTH_TIMEOUT'), 5);

  if Opt.Mark then
  begin
    ForceDirectories(StateDir);
    LastOk := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"', LocalTimeToUniversal(Now));
    SLWrite(StateFile, LastOk);
    TextOut := 'kp-health: scan ok registrado em ' + StateFile + LineEnding;
  end;

  SetLength(Sub, 0);
  SetLength(Tgt, 0);
  SetLength(Tier0, 0);

  if Opt.InstallMissing then
  begin
    PreOut := TextOut;
    { keen-platypus#469: the harness is KP_HARNESS_CMD; only the zero has an installer. }
    if not HarnessExecutable(HarnessBin, Combined, Code) then
    begin
      if not HarnessIsZero then
        TextOut := TextOut + 'kp-health: ' + HarnessCmd +
          ' não encontrado no PATH; --install-missing só instala o zero — instale-o à mão' +
          ' (KP_HARNESS_CMD)' + LineEnding
      else
      begin
        if not TryInstallDep(ikZero, Opt.YesConfirm, Opt.DryRun, Combined, TextErr, Code) then
        begin
          if Opt.JsonOut then
          begin
            TextErr := Copy(TextOut, Length(PreOut) + 1, MaxInt) + Combined;
            TextOut := PreOut;
          end
          else
            TextOut := Combined;
          ExitCode := Code;
          Exit(False);
        end;
        TextOut := TextOut + Combined;
      end;
    end;
    if not CommandExists('ollama') then
    begin
      if not TryInstallDep(ikOllama, Opt.YesConfirm, Opt.DryRun, Combined, TextErr, Code) then
      begin
        if Opt.JsonOut then
        begin
          TextErr := Copy(TextOut, Length(PreOut) + 1, MaxInt) + Combined;
          TextOut := PreOut;
        end
        else
          TextOut := TextOut + Combined;
        ExitCode := Code;
        Exit(False);
      end;
      TextOut := TextOut + Combined;
    end;
    if not CommandExists('grype') then
    begin
      if TryInstallDep(ikGrype, Opt.YesConfirm, Opt.DryRun, Combined, TextErr, Code) then
        TextOut := TextOut + Combined
      else
        TextOut := TextOut + TextErr;
    end;
    if KpGetenv('KP_HOST_POSTURE') = '1' then
    begin
      if not CommandExists('lynis') then
      begin
        if TryInstallDep(ikLynis, Opt.YesConfirm, Opt.DryRun, Combined, TextErr, Code) then
          TextOut := TextOut + Combined
        else
          TextOut := TextOut + TextErr;
      end;
      if not CommandExists('oscap') then
      begin
        if TryInstallDep(ikOscap, Opt.YesConfirm, Opt.DryRun, Combined, TextErr, Code) then
          TextOut := TextOut + Combined
        else
          TextOut := TextOut + TextErr;
      end;
      if ScapPackageInstallWanted then
      begin
        if TryInstallDep(ikScapContent, Opt.YesConfirm, Opt.DryRun, Combined, TextErr, Code) then
          TextOut := TextOut + Combined
        else
          TextOut := TextOut + TextErr;
      end;
    end;
    { --json: stdout is one JSON document, so the human text of this block goes to stderr. }
    if Opt.JsonOut then
    begin
      TextErr := Copy(TextOut, Length(PreOut) + 1, MaxInt);
      TextOut := PreOut;
    end
    else
      TextErr := '';
  end;

  ProbeHarnessAndProviders(RepoRoot, Sub);
  AppendHostPosture(Sub, False);

  Inf := ProbeInference;
  InfReachOther := False;
  ReachD := Inf.Find('reachable');
  BackendD := Inf.Find('backend');
  if (ReachD <> nil) and not (ReachD is TJSONNull) and ReachD.AsBoolean and
    (BackendD <> nil) and (BackendD.AsString <> 'ollama') then
    InfReachOther := True;

  if RunCaptureWhich('ollama', ['list'], 15000, Combined, Code) then
  begin
    NOk := CountNonEmptyLines(Combined) - 1;
    if NOk < 0 then
      NOk := 0;
    AppendCheck(Sub, 'ok', 'ollama', Format('de pé, %d modelo(s)', [NOk]));
  end
  else if InfReachOther then
    AppendCheck(Sub, 'info', 'ollama',
      'ollama list falhou; inference reachable via ' + BackendD.AsString +
      ' (substrato alternativo)')
  else
    AppendCheck(Sub, 'fail', 'ollama', 'ollama list falhou (serviço fora do ar?)');

  ProbeBins(RepoRoot, Sub);
  ProbeNativeBuildStamp(RepoRoot, Sub);
  ProbeTier0RemoraPrerequisites(IncludeTrailingPathDelimiter(RepoRoot) + 'bin/kp-health', Tier0);

  if FileExists(StateFile) then
  begin
    Combined := Trim(FirstLine(LoadFile(StateFile)));
    if ParseIsoUtc(Combined, LastDT) then
    begin
      AgeH := HoursBetween(LocalTimeToUniversal(Now), LastDT);
      AppendCheck(Sub, 'ok', 'ultimo-scan-ok', Format('%s (há ~%dh)', [Combined, AgeH]));
    end
    else
      AppendCheck(Sub, 'info', 'ultimo-scan-ok', 'arquivo ilegível: ' + StateFile);
  end
  else
    AppendCheck(Sub, 'info', 'ultimo-scan-ok',
      'nunca registrado (rode kp-health --mark-scan-ok após um scan)');

  if Opt.Target <> '' then
  begin
    DnsOk := DnsLookup(Opt.Target, Resolved);
    if DnsOk then
      AppendCheck(Tgt, 'ok', 'dns ' + Opt.Target, Resolved)
    else
      AppendCheck(Tgt, 'fail', 'dns ' + Opt.Target, 'não resolve');
    Ports := SelectTcpPorts(Opt.Port, Opt.Scheme);
    PortList := TStringList.Create;
    try
      PortList.Delimiter := ' ';
      PortList.StrictDelimiter := True;
      PortList.DelimitedText := Ports;
      for i := 0 to PortList.Count - 1 do
      begin
        PItem := Trim(PortList[i]);
        if PItem = '' then
          Continue;
        PortNum := StrToIntDef(PItem, 0);
        if DnsOk and TcpConnect(Resolved, PortNum, TimeoutSec) then
          AppendCheck(Tgt, 'ok', 'tcp ' + Opt.Target + ':' + PItem,
            Format('connect em até %ds', [TimeoutSec]))
        else
          AppendCheck(Tgt, 'fail', 'tcp ' + Opt.Target + ':' + PItem,
            Format('sem connect em %ds', [TimeoutSec]));
      end;
    finally
      PortList.Free;
    end;
    if Opt.Scheme <> '' then
    begin
      HttpP := HttpPortFor(Opt.Port, Opt.Scheme);
      if RunCaptureWhich('curl', ['-sS', '-o', '/dev/null', '-w', '%{http_code}',
        '-I', '-k', '--max-time', IntToStr(TimeoutSec),
        Format('%s://%s:%d/', [Opt.Scheme, Opt.Target, HttpP])],
        (TimeoutSec + 2) * 1000, Combined, Code) then
        AppendCheck(Tgt, 'ok', Format('%s %s:%d', [Opt.Scheme, Opt.Target, HttpP]),
          'HTTP ' + Trim(Combined))
      else
        AppendCheck(Tgt, 'fail', Format('%s %s:%d', [Opt.Scheme, Opt.Target, HttpP]),
          Format('sem resposta HTTP em %ds', [TimeoutSec]));
    end;
  end;

  All := ConcatChecks(Sub, Tier0);
  All := ConcatChecks(All, Tgt);
  NOk := CountStatus(All, 'ok');
  NFail := CountStatus(All, 'fail');
  NInfo := CountStatus(All, 'info');
  try
  if Opt.JsonOut then
  begin
    Data := GetJSON(FormatChecksJson('kp-health', All));
    try
      if Data is TJSONObject then
        TJSONObject(Data).Add('inference', Inf.Clone as TJSONData);
      TextOut := TextOut + KpFpJsonAsAsciiUtf8(Data) + LineEnding;
    finally
      Data.Free;
    end;
  end
  else
  begin
    TextOut := TextOut + '=== kp-health: substrato ===' + LineEnding + FormatSection(Sub);
    if Length(Tier0) > 0 then
      TextOut := TextOut + '=== kp-health: tier-0 (CLJ/Remora) ===' + LineEnding + FormatSection(Tier0);
    if Opt.Target <> '' then
      TextOut := TextOut + Format('=== kp-health: alvo %s ===', [Opt.Target]) + LineEnding +
        FormatSection(Tgt);
    TextOut := TextOut + Format('kp-health: %d ok, %d fail, %d info', [NOk, NFail, NInfo]) +
      LineEnding;
  end;
  finally
    Inf.Free;
  end;
  if NFail > 0 then
  begin
    ExitCode := ExitHealthFail;
    Result := False;
  end;
end;

end.
