unit kpcommon;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Process
{$IFDEF WINDOWS}
  , Windows
{$ENDIF}
  ;

const
  ExitUsage = 2;
  { Printed when ResolveRepoRoot returns '' — never fall back to GetCurrentDir (#229). }
  ResolveRepoRootErrMsg =
    'cannot resolve repository root: set KP_ROOT to the absolute path of the repository checkout';

function Which(const Name: string): string;
function CommandExists(const Name: string): Boolean;
function FirstLine(const S: string): string;
function LineNamesTool(const Line, Tool: string): Boolean;
function ToolListHasName(const Text, Tool: string): Boolean;
function ExpandTildePath(const P: string): string;
function CanonicalLicensePath: string;
function SanitizeProviderName(const Model: string): string;
function JsonEscape(const S: string): string;
function FileSHA256Hex(const Path: string): string;
function CountNonEmptyLines(const S: string): Integer;
function RunCapture(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; out Combined: string; out Code: Integer): Boolean;
function RunCaptureEx(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; const StdInText: string; out Combined: string;
  out Code: Integer): Boolean;
function RunCaptureExDir(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; const StdInText, WorkDir: string; out Combined: string;
  out Code: Integer): Boolean;
procedure ApplyChildEnvironment(P: TProcess; ChildEnv: TStringList);
function RunCaptureExDirEnv(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; const StdInText, WorkDir: string; ChildEnv: TStringList;
  out Combined: string; out Code: Integer): Boolean;
function RunCaptureStreams(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; out StdOut, StdErr: string; out Code: Integer): Boolean;
function RunCaptureStreamsEx(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; const StdInText, WorkDir: string; out StdOut, StdErr: string;
  out Code: Integer): Boolean;
function RunCaptureWhich(const Name: string; const Args: array of string;
  TimeoutMs: Integer; out Combined: string; out Code: Integer): Boolean;

type
  { docs/desenho/5.28.md, contract 3: how a process of a RunCapture* call ended }
  TKpProcessOutcome = (kpoOk, kpoSpawnFailed, kpoTimeout, kpoExitNonzero);
  { called by every RunCapture* at the end of the process: the executable as asked, the arguments, the
    code (-1 when it never ran) and the duration. Never the input nor the output. }
  TKpProcessObserver = procedure(const Exe: string; const Args: array of string; ExitCode: Integer;
    Ms: Int64; Outcome: TKpProcessOutcome);

{ nil (the default) turns it off: the other binaries never set one }
procedure KpSetProcessObserver(Obs: TKpProcessObserver);
{ what every RunCapture* does at the end of a process; a caller that runs its own TProcess (the parallel
  stage 1 of the phased review) calls it the same way }
procedure NotifyProcessObserver(const Exe: string; const Args: array of string; Code: Integer;
  StartTick: QWord; Spawned, TimedOut: Boolean);
procedure CollectSkillDirs(const RepoRoot: string; Names, Paths: TStrings);
{ Repo root from KP_ROOT or from BinPath under fpc/<tool>/ or bin/ (skills/ marker). Empty if unknown (#229). }
function ResolveRepoRoot(const BinPath: string): string;
{ go/<Name>/<Name> of a KP Go binary: the env override first, then next to the repo, then PATH }
function LocateGoBinary(const Name, EnvVar, RepoDir, Argv0: string): string;
function IsHealthTargetSafe(const Target: string): Boolean;
function IsHealthPortValid(const Port: string; out PortNum: Integer): Boolean;
function KpGetenv(const Name: string): string;
procedure KpSetEnv(const Name, Value: string);
procedure ApplyEnvOverrides(P: TProcess);
function EnvTruthy(const Name: string): Boolean;
function PathSameOrUnder(const Child, Root: string): Boolean;
function PathIsAbsolute(const P: string): Boolean;
function KpBinAllowlisted(const Name: string): Boolean;
function KpBinPosixSep(const Name: string): Boolean;
procedure BuildKpBinArgv(const Name: string; const UserArgs: array of string; Args: TStrings);
function ResolveKpBinPath(const Name, Argv0, EnvVar: string; out AbsPath, ErrMsg: string): Boolean;
{ the failure line of RunKpBin ('kp-bin: <Name> falhou (rc=N) arquivo `<UserArgs[0]>`' and the output
  head); the phased review parallel stage 1 (kpphasedstage1pool) gives the same line }
function FormatKpBinRunFailure(const Name: string; const UserArgs: array of string;
  Code: Integer; const Combined: string): string;
function RunKpBin(const Name, Argv0, EnvVar: string; const UserArgs: array of string;
  TimeoutMs: Integer; out AbsPath, Combined: string; out Code: Integer;
  out ErrMsg: string): Boolean;
function FormatKpBinPathsBlock(const Lines: TStrings): string;

implementation

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  kpsigpipe;

var
  EnvOverrides: TStringList;

function KpOutputHead(const S: string; MaxLines: Integer): string;
var
  i, p, n: Integer;
begin
  Result := '';
  if MaxLines <= 0 then
    Exit;
  p := 1;
  n := 0;
  while (p <= Length(S)) and (n < MaxLines) do
  begin
    i := p;
    while (i <= Length(S)) and not (S[i] in [#10, #13]) do
      Inc(i);
    if Result <> '' then
      Result := Result + LineEnding;
    Result := Result + Copy(S, p, i - p);
    Inc(n);
    p := i + 1;
    if (p <= Length(S)) and (S[p] in [#10, #13]) then
    begin
      if (p < Length(S)) and (S[p] = #13) and (S[p + 1] = #10) then
        Inc(p, 2)
      else
        Inc(p);
    end;
  end;
end;

function FormatKpBinRunFailure(const Name: string; const UserArgs: array of string;
  Code: Integer; const Combined: string): string;
var
  Target: string;
begin
  Result := 'kp-bin: ' + Name + ' falhou (rc=' + IntToStr(Code) + ')';
  if Length(UserArgs) > 0 then
    Target := UserArgs[0]
  else
    Target := '';
  if Target <> '' then
    Result := Result + ' arquivo `' + Target + '`';
  Result := Result + LineEnding;
  if Trim(Combined) <> '' then
    Result := Result + KpOutputHead(Combined, 8);
end;

{$IFDEF UNIX}
function libc_setenv(Name, Value: PChar; Overwrite: LongInt): LongInt; cdecl; external 'c' name 'setenv';
function libc_unsetenv(Name: PChar): LongInt; cdecl; external 'c' name 'unsetenv';
{$ENDIF}

function KpGetenv(const Name: string): string;
begin
  if Assigned(EnvOverrides) and (EnvOverrides.IndexOfName(Name) >= 0) then
    Exit(EnvOverrides.Values[Name]);
  Result := SysUtils.GetEnvironmentVariable(Name);
end;

{ Save/restore with KpGetenv, not GetEnvironmentVariable. libc setenv updates
  getenv(3), but FPC's GetEnvironmentVariable walks the startup envp copy
  (BaseUnix.FPGetenv). After one override, that copy can stay on the overridden
  value while a later setenv already restored libc. Copying it back through
  KpSetEnv poisons EnvOverrides for every later test in the process. }

procedure KpSetEnv(const Name, Value: string);
var
  i: Integer;
begin
  if EnvOverrides = nil then
    EnvOverrides := TStringList.Create;
  i := EnvOverrides.IndexOfName(Name);
  if i >= 0 then
    EnvOverrides.Delete(i);
  EnvOverrides.Add(Name + '=' + Value);
{$IFDEF UNIX}
  if Value = '' then
    libc_unsetenv(PChar(Name))
  else
    libc_setenv(PChar(Name), PChar(Value), 1);
{$ENDIF}
{$IFDEF WINDOWS}
  SetEnvironmentVariable(PChar(Name), PChar(Value));
{$ENDIF}
end;

function Which(const Name: string): string;
begin
  if Name = '' then
    Exit('');
  if (Pos('/', Name) > 0) or (Pos('\', Name) > 0) then
  begin
    if FileExists(Name) then
      Exit(ExpandFileName(Name));
    Exit('');
  end;
  Result := ExeSearch(Name, KpGetenv('PATH'));
end;

function CommandExists(const Name: string): Boolean;
begin
  Result := Which(Name) <> '';
end;

function FirstLine(const S: string): string;
var
  i: Integer;
begin
  i := Pos(#10, S);
  if i = 0 then
    Result := TrimRight(S)
  else
    Result := TrimRight(Copy(S, 1, i - 1));
end;

function LineNamesTool(const Line, Tool: string): Boolean;
var
  T: string;
begin
  T := Trim(Line);
  Result := (T = Tool) or (Copy(T, 1, Length(Tool) + 1) = Tool + ' ') or
    (Copy(T, 1, Length(Tool) + 1) = Tool + #9);
end;

function ToolListHasName(const Text, Tool: string): Boolean;
var
  SL: TStringList;
  i: Integer;
begin
  Result := False;
  SL := TStringList.Create;
  try
    SL.Text := Text;
    for i := 0 to SL.Count - 1 do
      if LineNamesTool(SL[i], Tool) then
        Exit(True);
  finally
    SL.Free;
  end;
end;

function ExpandTildePath(const P: string): string;
var
  Home: string;
begin
  Home := KpGetenv('HOME');
  if Home = '' then
    Home := KpGetenv('USERPROFILE');
  if (P = '~') or (P = '~/') then
    Exit(Home);
  if (Length(P) >= 2) and (P[1] = '~') and (P[2] = '/') then
    Exit(Home + Copy(P, 2, MaxInt));
  Result := P;
end;

{ CanonicalLicensePath mirrors license-studio's CanonicalLicensePath
  (os.UserConfigDir()/databoar/license.jwt): ~/.config/databoar/license.jwt
  on Linux, ~/Library/Application Support/databoar/license.jwt on Darwin,
  %AppData%\databoar\license.jwt on Windows. "databoar" is the org, not
  "data-boar" -- one JWT grants every bestial, not a per-product file.
  Callers use this only as a FALLBACK when their own explicit env var
  (KP_SAGE_LICENSE_JWT_FILE, SAGE_LICENSE_JWT_FILE, DATA_BOAR_LICENSE_PATH,
  ...) is unset -- never overrides an operator's explicit configuration. }
function CanonicalLicensePath: string;
var
  ConfigDir: string;
begin
  Result := '';
{$IFDEF WINDOWS}
  ConfigDir := KpGetenv('APPDATA');
{$ELSE}
{$IFDEF DARWIN}
  ConfigDir := IncludeTrailingPathDelimiter(ExpandTildePath('~')) + 'Library' + PathDelim + 'Application Support';
{$ELSE}
  ConfigDir := KpGetenv('XDG_CONFIG_HOME');
  if ConfigDir = '' then
    ConfigDir := IncludeTrailingPathDelimiter(ExpandTildePath('~')) + '.config';
{$ENDIF}
{$ENDIF}
  if ConfigDir = '' then
    Exit;
  Result := IncludeTrailingPathDelimiter(ConfigDir) + 'databoar' + PathDelim + 'license.jwt';
end;

function SanitizeProviderName(const Model: string): string;
var
  i: Integer;
  C: Char;
  PrevDash: Boolean;
begin
  Result := '';
  PrevDash := False;
  for i := 1 to Length(Model) do
  begin
    C := Model[i];
    if C in ['a'..'z', 'A'..'Z', '0'..'9'] then
    begin
      Result := Result + C;
      PrevDash := False;
    end
    else if not PrevDash then
    begin
      Result := Result + '-';
      PrevDash := True;
    end;
  end;
  while (Length(Result) > 0) and (Result[1] = '-') do
    Delete(Result, 1, 1);
  while (Length(Result) > 0) and (Result[Length(Result)] = '-') do
    Delete(Result, Length(Result), 1);
end;

{ Emits valid JSON string content with \u escapes and UTF-16 surrogate pairs for
  astral code points. FPC fpjson does not combine surrogate pairs on parse, so a
  consumer that re-parses with GetJSON/AsString (kp-health --json) loses code
  points above U+FFFF; no kp-health check fields are expected to carry them. }
function JsonEscape(const S: string): string;
  procedure AppendEscapedCodepoint(CP: Cardinal);
  var
    C: Char;
    V, Hi, Lo: Cardinal;
  begin
    if CP >= $10000 then
    begin
      V := CP - $10000;
      Hi := $D800 + (V shr 10);
      Lo := $DC00 + (V and $3FF);
      Result := Result + '\u' + LowerCase(IntToHex(Hi, 4)) +
        '\u' + LowerCase(IntToHex(Lo, 4));
      Exit;
    end;
    if CP < 32 then
    begin
      case CP of
        9: Result := Result + '\t';
        10: Result := Result + '\n';
        13: Result := Result + '\r';
      else
        Result := Result + '\u' + LowerCase(IntToHex(CP, 4));
      end;
      Exit;
    end;
    if CP > 127 then
    begin
      Result := Result + '\u' + LowerCase(IntToHex(CP, 4));
      Exit;
    end;
    C := Char(CP);
    case C of
      '\': Result := Result + '\\';
      '"': Result := Result + '\"';
    else
      Result := Result + C;
    end;
  end;
var
  i, Len, B, B2, B3, B4: Integer;
  CP: Cardinal;
begin
  Result := '';
  Len := Length(S);
  i := 1;
  while i <= Len do
  begin
    B := Ord(S[i]);
    if B < $80 then
    begin
      AppendEscapedCodepoint(B);
      Inc(i);
      Continue;
    end;
    if (B and $E0) = $C0 then
    begin
      if (i + 1 > Len) then
      begin
        AppendEscapedCodepoint(B);
        Inc(i);
        Continue;
      end;
      B2 := Ord(S[i + 1]);
      if (B2 and $C0) <> $80 then
      begin
        AppendEscapedCodepoint(B);
        Inc(i);
        Continue;
      end;
      CP := ((B and $1F) shl 6) or (B2 and $3F);
      AppendEscapedCodepoint(CP);
      i := i + 2;
      Continue;
    end;
    if (B and $F0) = $E0 then
    begin
      if (i + 2 > Len) then
      begin
        AppendEscapedCodepoint(B);
        Inc(i);
        Continue;
      end;
      B2 := Ord(S[i + 1]);
      B3 := Ord(S[i + 2]);
      if ((B2 and $C0) <> $80) or ((B3 and $C0) <> $80) then
      begin
        AppendEscapedCodepoint(B);
        Inc(i);
        Continue;
      end;
      CP := ((B and $0F) shl 12) or ((B2 and $3F) shl 6) or (B3 and $3F);
      AppendEscapedCodepoint(CP);
      i := i + 3;
      Continue;
    end;
    if (B and $F8) = $F0 then
    begin
      if (i + 3 > Len) then
      begin
        AppendEscapedCodepoint(B);
        Inc(i);
        Continue;
      end;
      B2 := Ord(S[i + 1]);
      B3 := Ord(S[i + 2]);
      B4 := Ord(S[i + 3]);
      if ((B2 and $C0) <> $80) or ((B3 and $C0) <> $80) or ((B4 and $C0) <> $80) then
      begin
        AppendEscapedCodepoint(B);
        Inc(i);
        Continue;
      end;
      CP := ((B and $07) shl 18) or ((B2 and $3F) shl 12) or ((B3 and $3F) shl 6) or
        (B4 and $3F);
      AppendEscapedCodepoint(CP);
      i := i + 4;
      Continue;
    end;
    { Lone invalid UTF-8 byte: escape as JSON U+00XX (Latin-1 code unit). }
    AppendEscapedCodepoint(Cardinal(B));
    Inc(i);
  end;
end;

function FileSHA256Hex(const Path: string): string;
var
  Combined: string;
  Code: Integer;
  Sp: Integer;
begin
  Result := '';
  if not FileExists(Path) then
    Exit;
  { bash kp-health uses sha256sum; FPC 3.2.2 hash package has sha1/md5 only. }
  if RunCaptureWhich('sha256sum', [Path], 15000, Combined, Code) then
    { ok }
  else if RunCaptureWhich('shasum', ['-a', '256', Path], 15000, Combined, Code) then
    { macOS }
  else
    Exit;
  Combined := Trim(FirstLine(Combined));
  Sp := Pos(' ', Combined);
  if Sp = 0 then
    Result := Combined
  else
    Result := Copy(Combined, 1, Sp - 1);
end;

function CountNonEmptyLines(const S: string): Integer;
var
  SL: TStringList;
  i: Integer;
begin
  SL := TStringList.Create;
  try
    SL.Text := S;
    Result := 0;
    for i := 0 to SL.Count - 1 do
      if Trim(SL[i]) <> '' then
        Inc(Result);
  finally
    SL.Free;
  end;
end;

function RunCaptureEx(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; const StdInText: string; out Combined: string;
  out Code: Integer): Boolean;
begin
  Result := RunCaptureExDir(Exe, Args, TimeoutMs, StdInText, '', Combined, Code);
end;

procedure ApplyEnvOverrides(P: TProcess);
var
  i, j: Integer;
  OverrideName, Prefix: string;
begin
  if not Assigned(EnvOverrides) then
    Exit;
  { KpSetEnv's libc_setenv call is invisible to GetEnvironmentVariable-
    Count/GetEnvironmentString on this RTL -- they read a STATIC snapshot
    taken at process start, never the live environment (confirmed: a
    libc setenv() made mid-process does not change what these two
    report). So the copy below is always stale for any name KpSetEnv
    touched. PATH was already re-applied explicitly for exactly this
    reason (test PATH-stubbing is pervasive); every OTHER override
    (e.g. a subprocess-facing var like SAGE_LICENSE_JWT_FILE or
    ZERO_RESPONSE_HEADER_TIMEOUT) silently never reached the child
    before this fix -- re-apply ALL of EnvOverrides the same way, not
    just PATH. }
  for i := 1 to GetEnvironmentVariableCount do
    P.Environment.Add(GetEnvironmentString(i));
  for j := 0 to EnvOverrides.Count - 1 do
  begin
    OverrideName := EnvOverrides.Names[j];
    if OverrideName = '' then
      Continue;
    Prefix := OverrideName + '=';
    i := 0;
    while i < P.Environment.Count do
    begin
      if Copy(P.Environment[i], 1, Length(Prefix)) = Prefix then
        P.Environment.Delete(i)
      else
        Inc(i);
    end;
    if KpGetenv(OverrideName) <> '' then
      P.Environment.Add(Prefix + KpGetenv(OverrideName));
  end;
  if EnvOverrides.IndexOfName('PATH') < 0 then
    P.Environment.Add('PATH=' + KpGetenv('PATH'));
end;

{ Per-child overrides for parallel harness channels (5.45 D5.45-16): never KpSetEnv on the process. }
procedure ApplyChildEnvironment(P: TProcess; ChildEnv: TStringList);
var
  i, j: Integer;
  Name, Prefix, Val: string;
begin
  if ChildEnv = nil then
    Exit;
  for i := 0 to ChildEnv.Count - 1 do
  begin
    Name := ChildEnv.Names[i];
    if Name = '' then
      Continue;
    Val := ChildEnv.ValueFromIndex[i];
    Prefix := Name + '=';
    j := 0;
    while j < P.Environment.Count do
    begin
      if Copy(P.Environment[j], 1, Length(Prefix)) = Prefix then
        P.Environment.Delete(j)
      else
        Inc(j);
    end;
    P.Environment.Add(Prefix + Val);
  end;
end;

function ExecutableHasPathSeparator(const Exe: string): Boolean;
begin
  Result := (Pos(PathDelim, Exe) > 0) or (Pos('/', Exe) > 0) or (Pos('\', Exe) > 0);
end;

function ResolveSpawnExecutable(const Exe: string; out Resolved: string;
  out ErrMsg: string): Boolean;
begin
  Resolved := '';
  ErrMsg := '';
  if Exe = '' then
  begin
    ErrMsg := 'executable name is empty';
    Exit(False);
  end;
  if ExecutableHasPathSeparator(Exe) then
  begin
    Resolved := Exe;
    Exit(True);
  end;
  Resolved := Which(Exe);
  if Resolved = '' then
  begin
    ErrMsg := 'executable not found on PATH: ' + Exe;
    Exit(False);
  end;
  Exit(True);
end;

type
  TProcessStdinPump = class(TThread)
  private
    FProc: TProcess;
    FPayload: string;
  protected
    procedure Execute; override;
  public
    constructor Create(AProc: TProcess; const AText: string);
  end;

constructor TProcessStdinPump.Create(AProc: TProcess; const AText: string);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FProc := AProc;
  FPayload := AText;
end;

procedure TProcessStdinPump.Execute;
const
  ChunkSize = 65536;
var
  Off, N: Integer;
begin
  KpBlockSigPipeInThisThread; { 5.53: a child that closes stdin must not kill the process }
  Off := 1;
  while Off <= Length(FPayload) do
  begin
    N := Length(FPayload) - Off + 1;
    if N > ChunkSize then
      N := ChunkSize;
    try
      FProc.Input.WriteBuffer(FPayload[Off], N);
    except
      Exit;
    end;
    Off := Off + N;
  end;
  try
    FProc.CloseInput;
  except
  end;
end;

procedure WaitProcessIo(P: TProcess; Pump: TProcessStdinPump; TimeoutMs: Integer;
  SeparateStderr: Boolean; out StdOut, StdErr: string; out TimedOut: Boolean);
var
  StartTick: QWord;
  Chunk: string;
begin
  StdOut := '';
  StdErr := '';
  TimedOut := False;
  StartTick := GetTickCount64;
  repeat
    if P.Output.NumBytesAvailable > 0 then
    begin
      SetLength(Chunk, P.Output.NumBytesAvailable);
      P.Output.Read(Chunk[1], Length(Chunk));
      StdOut := StdOut + Chunk;
    end;
    if SeparateStderr and (P.Stderr <> nil) and (P.Stderr.NumBytesAvailable > 0) then
    begin
      SetLength(Chunk, P.Stderr.NumBytesAvailable);
      P.Stderr.Read(Chunk[1], Length(Chunk));
      StdErr := StdErr + Chunk;
    end;
    if not P.Running then
      Break;
    if (TimeoutMs > 0) and (GetTickCount64 - StartTick > QWord(TimeoutMs)) then
    begin
      TimedOut := True;
      P.Terminate(1);
      Exit;
    end;
    Sleep(5);
  until False;
  if TimedOut then
    Exit;
  P.WaitOnExit;
  if P.Output.NumBytesAvailable > 0 then
  begin
    SetLength(Chunk, P.Output.NumBytesAvailable);
    P.Output.Read(Chunk[1], Length(Chunk));
    StdOut := StdOut + Chunk;
  end;
  if SeparateStderr and (P.Stderr <> nil) and (P.Stderr.NumBytesAvailable > 0) then
  begin
    SetLength(Chunk, P.Stderr.NumBytesAvailable);
    P.Stderr.Read(Chunk[1], Length(Chunk));
    StdErr := StdErr + Chunk;
  end;
end;

function RunCaptureExDirImpl(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; const StdInText, WorkDir: string; ChildEnv: TStringList; out Combined: string;
  out Code: Integer; out Spawned, TimedOut: Boolean): Boolean;
var
  P: TProcess;
  i: Integer;
  OutS, ErrS, ResolvedExe, SpawnErr: string;
  Pump: TProcessStdinPump;
begin
  Combined := '';
  Code := 127;
  Result := False;
  Spawned := False;
  TimedOut := False;
  if Exe = '' then
    Exit;
  if not ResolveSpawnExecutable(Exe, ResolvedExe, SpawnErr) then
  begin
    Combined := SpawnErr;
    Exit;
  end;
  P := TProcess.Create(nil);
  try
    P.Executable := ResolvedExe;
    for i := 0 to High(Args) do
      P.Parameters.Add(Args[i]);
    if WorkDir <> '' then
      P.CurrentDirectory := WorkDir;
    P.Options := [poUsePipes, poStdErrToOutPut];
    P.ShowWindow := swoHIDE;
    ApplyEnvOverrides(P);
    ApplyChildEnvironment(P, ChildEnv);
    try
      P.Execute;
    except
      on E: Exception do
      begin
        Combined := E.Message;
        Exit;
      end;
    end;
    Spawned := True;
    Pump := nil;
    if Length(StdInText) > 0 then
    begin
      Pump := TProcessStdinPump.Create(P, StdInText);
      Pump.Start;
    end;
    try
      WaitProcessIo(P, Pump, TimeoutMs, False, OutS, ErrS, TimedOut);
      if TimedOut then
      begin
        Combined := 'timeout';
        Code := 124;
        Exit;
      end;
      Code := P.ExitCode;
      Combined := OutS;
      Result := Code = 0;
    finally
      if Pump <> nil then
      begin
        Pump.WaitFor;
        Pump.Free;
      end;
    end;
  finally
    P.Free;
  end;
end;

function RunCaptureStreamsExImpl(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; const StdInText, WorkDir: string; out StdOut, StdErr: string;
  out Code: Integer; out Spawned, TimedOut: Boolean): Boolean;
var
  P: TProcess;
  i: Integer;
  OutS, ErrS, ResolvedExe, SpawnErr: string;
  Pump: TProcessStdinPump;
begin
  StdOut := '';
  StdErr := '';
  Code := 127;
  Result := False;
  Spawned := False;
  TimedOut := False;
  if Exe = '' then
    Exit;
  if not ResolveSpawnExecutable(Exe, ResolvedExe, SpawnErr) then
  begin
    StdOut := SpawnErr;
    Exit;
  end;
  P := TProcess.Create(nil);
  try
    P.Executable := ResolvedExe;
    for i := 0 to High(Args) do
      P.Parameters.Add(Args[i]);
    if WorkDir <> '' then
      P.CurrentDirectory := WorkDir;
    P.Options := [poUsePipes];
    P.ShowWindow := swoHIDE;
    ApplyEnvOverrides(P);
    try
      P.Execute;
    except
      on E: Exception do
      begin
        StdOut := E.Message;
        Exit;
      end;
    end;
    Spawned := True;
    Pump := nil;
    if Length(StdInText) > 0 then
    begin
      Pump := TProcessStdinPump.Create(P, StdInText);
      Pump.Start;
    end;
    try
      WaitProcessIo(P, Pump, TimeoutMs, True, OutS, ErrS, TimedOut);
      if TimedOut then
      begin
        StdOut := 'timeout';
        Code := 124;
        Exit;
      end;
      Code := P.ExitCode;
      StdOut := OutS;
      StdErr := ErrS;
      Result := Code = 0;
    finally
      if Pump <> nil then
      begin
        Pump.WaitFor;
        Pump.Free;
      end;
    end;
  finally
    P.Free;
  end;
end;

var
  GProcObserver: TKpProcessObserver = nil;

procedure NotifyProcessObserver(const Exe: string; const Args: array of string; Code: Integer;
  StartTick: QWord; Spawned, TimedOut: Boolean);
var
  Outcome: TKpProcessOutcome;
begin
  if not Assigned(GProcObserver) then
    Exit;
  if not Spawned then
  begin
    Outcome := kpoSpawnFailed;
    Code := -1;
  end
  else if TimedOut then
    Outcome := kpoTimeout
  else if Code = 0 then
    Outcome := kpoOk
  else
    Outcome := kpoExitNonzero;
  GProcObserver(Exe, Args, Code, Int64(GetTickCount64 - StartTick), Outcome);
end;

function RunCaptureExDir(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; const StdInText, WorkDir: string; out Combined: string;
  out Code: Integer): Boolean;
begin
  Result := RunCaptureExDirEnv(Exe, Args, TimeoutMs, StdInText, WorkDir, nil, Combined, Code);
end;

function RunCaptureExDirEnv(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; const StdInText, WorkDir: string; ChildEnv: TStringList;
  out Combined: string; out Code: Integer): Boolean;
var
  T0: QWord;
  Spawned, TimedOut: Boolean;
begin
  T0 := GetTickCount64;
  Result := RunCaptureExDirImpl(Exe, Args, TimeoutMs, StdInText, WorkDir, ChildEnv, Combined, Code,
    Spawned, TimedOut);
  NotifyProcessObserver(Exe, Args, Code, T0, Spawned, TimedOut);
end;

function RunCaptureStreamsEx(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; const StdInText, WorkDir: string; out StdOut, StdErr: string;
  out Code: Integer): Boolean;
var
  T0: QWord;
  Spawned, TimedOut: Boolean;
begin
  T0 := GetTickCount64;
  Result := RunCaptureStreamsExImpl(Exe, Args, TimeoutMs, StdInText, WorkDir, StdOut, StdErr, Code, Spawned,
    TimedOut);
  NotifyProcessObserver(Exe, Args, Code, T0, Spawned, TimedOut);
end;

function RunCaptureStreams(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; out StdOut, StdErr: string; out Code: Integer): Boolean;
begin
  Result := RunCaptureStreamsEx(Exe, Args, TimeoutMs, '', '', StdOut, StdErr, Code);
end;

function RunCapture(const Exe: string; const Args: array of string;
  TimeoutMs: Integer; out Combined: string; out Code: Integer): Boolean;
begin
  Result := RunCaptureEx(Exe, Args, TimeoutMs, '', Combined, Code);
end;

function RunCaptureWhich(const Name: string; const Args: array of string;
  TimeoutMs: Integer; out Combined: string; out Code: Integer): Boolean;
var
  Exe: string;
begin
  Exe := Which(Name);
  if Exe = '' then
  begin
    Combined := '';
    Code := 127;
    Exit(False);
  end;
  Result := RunCapture(Exe, Args, TimeoutMs, Combined, Code);
end;

procedure KpSetProcessObserver(Obs: TKpProcessObserver);
begin
  GProcObserver := Obs;
end;

procedure CollectSkillDirs(const RepoRoot: string; Names, Paths: TStrings);
var
  Info: TSearchRec;
  Dir, SkillFile: string;
begin
  Names.Clear;
  Paths.Clear;
  Dir := IncludeTrailingPathDelimiter(RepoRoot) + 'skills';
  if FindFirst(IncludeTrailingPathDelimiter(Dir) + '*', faDirectory, Info) <> 0 then
    Exit;
  try
    repeat
      if (Info.Name = '.') or (Info.Name = '..') then
        Continue;
      if (Info.Attr and faDirectory) = 0 then
        Continue;
      SkillFile := IncludeTrailingPathDelimiter(Dir) + Info.Name + DirectorySeparator + 'SKILL.md';
      if FileExists(SkillFile) then
      begin
        Names.Add(Info.Name);
        Paths.Add(ExcludeTrailingPathDelimiter(IncludeTrailingPathDelimiter(Dir) + Info.Name));
      end;
    until FindNext(Info) <> 0;
  finally
    FindClose(Info);
  end;
end;

function LocateGoBinary(const Name, EnvVar, RepoDir, Argv0: string): string;
var
  Env, Rel: string;
begin
  if EnvVar <> '' then
  begin
    Env := Trim(KpGetenv(EnvVar));
    if Env <> '' then
    begin
      if PathIsAbsolute(Env) and FileExists(ExpandFileName(Env)) then
        Exit(ExpandFileName(Env));
    end;
  end;
  Rel := 'go' + DirectorySeparator + Name + DirectorySeparator + Name;
{$IFDEF WINDOWS}
  Rel := Rel + '.exe';
{$ENDIF}
  Result := IncludeTrailingPathDelimiter(RepoDir) + Rel;
  if FileExists(Result) then
    Exit;
  Result := IncludeTrailingPathDelimiter(ResolveRepoRoot(Argv0)) + Rel;
  if FileExists(Result) then
    Exit;
  { Repo / KP_BIN layout before PATH unless EnvVar override was used above (#229). }
  Result := Which(Name);
end;

function ResolveRepoRoot(const BinPath: string): string;
var
  Env, Cand, Dir: string;
begin
  Env := KpGetenv('KP_ROOT');
  if Env <> '' then
    Exit(ExpandFileName(Env));
  Dir := ExpandFileName(ExtractFilePath(BinPath));
  { bash: bin/../ ; FPC binary lives in fpc/<name>/ }
  Cand := ExpandFileName(Dir + '..' + DirectorySeparator + '..');
  if DirectoryExists(IncludeTrailingPathDelimiter(Cand) + 'skills') then
    Exit(Cand);
  Cand := ExpandFileName(Dir + '..');
  if DirectoryExists(IncludeTrailingPathDelimiter(Cand) + 'skills') then
    Exit(Cand);
  Result := '';
end;

function IsHealthTargetSafe(const Target: string): Boolean;
var
  i: Integer;
  C: Char;
begin
  if Target = '' then
    Exit(True);
  for i := 1 to Length(Target) do
  begin
    C := Target[i];
    if not (C in ['A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-']) then
      Exit(False);
  end;
  Result := True;
end;

function IsHealthPortValid(const Port: string; out PortNum: Integer): Boolean;
var
  i: Integer;
begin
  PortNum := 0;
  if Port = '' then
    Exit(False);
  for i := 1 to Length(Port) do
    if not (Port[i] in ['0'..'9']) then
      Exit(False);
  PortNum := StrToIntDef(Port, -1);
  Result := (PortNum >= 1) and (PortNum <= 65535);
end;

function EnvTruthy(const Name: string): Boolean;
var
  V: string;
begin
  V := LowerCase(Trim(KpGetenv(Name)));
  Result := (V = '1') or (V = 'true') or (V = 'yes') or (V = 'on');
end;

function PathSameOrUnder(const Child, Root: string): Boolean;
var
  C, R: string;
begin
  C := ExpandFileName(ExcludeTrailingPathDelimiter(Child));
  R := ExpandFileName(ExcludeTrailingPathDelimiter(Root));
  if CompareText(C, R) = 0 then
    Exit(True);
  R := IncludeTrailingPathDelimiter(R);
  Result := CompareText(Copy(C, 1, Length(R)), R) = 0;
end;

function PathIsAbsolute(const P: string): Boolean;
var
  T: string;
begin
  T := Trim(P);
  if T = '' then
    Exit(False);
{$IFDEF UNIX}
  Result := T[1] = '/';
{$ELSE}
  Result := (Length(T) >= 2) and (T[2] = ':') and (T[1] in ['A'..'Z', 'a'..'z']);
{$ENDIF}
end;

function KpBinAllowlisted(const Name: string): Boolean;
begin
  Result := (Name = 'kp-recon') or (Name = 'kp-code-review');
end;

function KpBinPosixSep(const Name: string): Boolean;
begin
  { kp-code-review accepts "--" before the path (#218); kp-recon target must not get "--". }
  Result := Name = 'kp-code-review';
end;

procedure BuildKpBinArgv(const Name: string; const UserArgs: array of string; Args: TStrings);
var
  i, n: Integer;
begin
  Args.Clear;
  if not KpBinPosixSep(Name) then
  begin
    for i := 0 to High(UserArgs) do
      Args.Add(UserArgs[i]);
    Exit;
  end;
  for i := 0 to High(UserArgs) do
  begin
    if UserArgs[i] = '--' then
    begin
      for n := 0 to High(UserArgs) do
        Args.Add(UserArgs[n]);
      Exit;
    end;
  end;
  for i := 0 to High(UserArgs) do
  begin
    if (UserArgs[i] <> '') and (UserArgs[i][1] = '-') then
      Continue;
    for n := 0 to i - 1 do
      Args.Add(UserArgs[n]);
    Args.Add('--');
    for n := i to High(UserArgs) do
      Args.Add(UserArgs[n]);
    Exit;
  end;
  for i := 0 to High(UserArgs) do
    Args.Add(UserArgs[i]);
end;

function KpBinNativeRel(const Name: string): string;
begin
  if Name = 'kp-recon' then
    Exit('go' + DirectorySeparator + 'kp-recon' + DirectorySeparator + 'kp-recon');
  if Name = 'kp-code-review' then
    Exit('fpc' + DirectorySeparator + 'kp-code-review' + DirectorySeparator + 'kp_code_review');
  Result := '';
end;

function ResolveKpBinPath(const Name, Argv0, EnvVar: string; out AbsPath, ErrMsg: string): Boolean;
var
  Env, BinDir, RepoDir, Rel, Cand: string;
begin
  Result := False;
  AbsPath := '';
  ErrMsg := '';
  if not KpBinAllowlisted(Name) then
  begin
    ErrMsg := 'kp-bin: ferramenta não na allowlist: ' + Name;
    Exit;
  end;
  RepoDir := ResolveRepoRoot(Argv0);
  if EnvVar <> '' then
  begin
    Env := Trim(KpGetenv(EnvVar));
    if Env <> '' then
    begin
      if not PathIsAbsolute(Env) then
      begin
        ErrMsg := 'kp-bin: ' + EnvVar + ' deve ser caminho absoluto';
        Exit;
      end;
      Cand := ExpandFileName(Env);
      if not FileExists(Cand) then
      begin
        ErrMsg := 'kp-bin: ' + EnvVar + ' não encontrado: ' + Cand;
        Exit;
      end;
      AbsPath := Cand;
      Exit(True);
    end;
  end;
  Env := Trim(KpGetenv('KP_BIN'));
  if Env <> '' then
  begin
    if not PathIsAbsolute(Env) then
    begin
      ErrMsg := 'kp-bin: KP_BIN deve ser caminho absoluto';
      Exit;
    end;
    BinDir := ExcludeTrailingPathDelimiter(ExpandFileName(Env));
  end
  else if RepoDir <> '' then
    BinDir := IncludeTrailingPathDelimiter(RepoDir) + 'bin'
  else
    BinDir := '';
  if BinDir <> '' then
  begin
    Cand := IncludeTrailingPathDelimiter(BinDir) + Name;
{$IFDEF WINDOWS}
    Cand := Cand + '.exe';
{$ENDIF}
    Cand := ExpandFileName(Cand);
    if FileExists(Cand) then
    begin
      AbsPath := Cand;
      Exit(True);
    end;
  end;
  Rel := KpBinNativeRel(Name);
  if (Rel <> '') and (RepoDir <> '') then
  begin
{$IFDEF WINDOWS}
    Rel := Rel + '.exe';
{$ENDIF}
    Cand := ExpandFileName(IncludeTrailingPathDelimiter(RepoDir) + Rel);
    if FileExists(Cand) then
    begin
      AbsPath := Cand;
      Exit(True);
    end;
  end;
  Cand := Which(Name);
  if Cand <> '' then
  begin
    AbsPath := ExpandFileName(Cand);
    if PathIsAbsolute(AbsPath) then
      Exit(True);
  end;
  ErrMsg := 'kp-bin: não foi possível resolver ' + Name;
end;

function RunKpBin(const Name, Argv0, EnvVar: string; const UserArgs: array of string;
  TimeoutMs: Integer; out AbsPath, Combined: string; out Code: Integer;
  out ErrMsg: string): Boolean;
var
  ArgSL: TStringList;
  i: Integer;
  ArgArr: array of string;
begin
  Combined := '';
  Code := 0;
  if not ResolveKpBinPath(Name, Argv0, EnvVar, AbsPath, ErrMsg) then
  begin
    Code := ExitUsage;
    Exit(False);
  end;
  if not PathIsAbsolute(AbsPath) then
  begin
    ErrMsg := 'kp-bin: caminho resolvido não é absoluto: ' + AbsPath;
    Code := ExitUsage;
    AbsPath := '';
    Exit(False);
  end;
  ArgSL := TStringList.Create;
  try
    BuildKpBinArgv(Name, UserArgs, ArgSL);
    SetLength(ArgArr, ArgSL.Count);
    for i := 0 to ArgSL.Count - 1 do
      ArgArr[i] := ArgSL[i];
    Result := RunCapture(AbsPath, ArgArr, TimeoutMs, Combined, Code);
    if not Result then
      ErrMsg := FormatKpBinRunFailure(Name, UserArgs, Code, Combined);
  finally
    ArgSL.Free;
  end;
end;

function FormatKpBinPathsBlock(const Lines: TStrings): string;
var
  i: Integer;
begin
  Result := '';
  if Lines.Count = 0 then
    Exit;
  Result := '- **kp-bins executados:**' + LineEnding;
  for i := 0 to Lines.Count - 1 do
    Result := Result + '  - `' + Lines[i] + '`' + LineEnding;
end;

end.
