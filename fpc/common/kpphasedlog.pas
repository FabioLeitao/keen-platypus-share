unit kpphasedlog;

{$mode objfpc}{$H+}

{ docs/desenho/5.28.md, contracts 1 to 3 (keen-platypus#504): the run log of kp-review-phased. With
  --log-dir, one JSON Lines file per run in the caller's directory, one line per tool or model call written
  with one write(2) as soon as the call ends, and a last line with the result. Only enums, numbers and the
  allowlist of the command (PhasedLogCmd) reach the file: never stdin, the output of a process, the text of
  an error, the environment or a prompt. }

interface

uses
  SysUtils, kpcommon;

const
  PhasedLogVersion = 1;
  PhasedLogCmdMax = 64;

type
  { milliseconds since the start of the run (the 5.24 clock in kp-review-phased) }
  TPhasedLogClock = function: Int64;

  { one model call of a ladder (kind: model) }
  TPhasedModelCall = record
    Stage: string;       { the id of the matrix stage, or probe }
    Tier: Integer;       { from 1 }
    Profile: string;     { the Shown of RunLadder }
    Transport: string;   { exec or acp }
    Ms: Int64;
    Result: string;      { ok, invalid, failed, skipped }
    Reason: string;      { '' with ok }
    HaveCmd: Boolean;    { exec: the process of the call }
    Cmd: TStringArray;   { already through PhasedLogCmd }
    ExitCode: Integer;
    Job: Integer;        { 5.45: log index; 0 = omit job/slot (P = 1) }
    Slot: Integer;
  end;

  { the last line (ev: outcome) }
  TPhasedLogOutcome = record
    ExitCode: Integer;
    Refused: Boolean;
    Reason, Arg: string;     { refused: the reason of the contract 4 and its arg }
    HaveStatus: Boolean;     { not refused and the 5.25 outcome was computed }
    Status: string;
    Conclusive: Boolean;
    OutReason: string;       { '' = null }
    Reasons: TStringArray;
    Tier0: string;           { the tier-0 state, '' when the run did not reach stage 1.5 }
  end;

{ the allowlist of a command line: the base name of the executable, option names, the 2nd and 3rd argv
  elements when they are subcommands; anything else is "<v>" (D5.28-3) }
function PhasedLogCmd(const Exe: string; const Args: array of string): TStringArray;
{ <yyyymmdd>T<hhnnss>Z-p<pid>, from the UTC start of the run }
function PhasedLogFileName(StartUtc: TDateTime; Pid: Integer): string;

{ the lines, without the line end; ASCII only, \uXXXX escapes (D5.28-4) }
function PhasedLogStartLine(TMs: Int64; const AtUtc, Entry: string; Pid: Integer): string;
function PhasedLogToolLine(TMs: Int64; const Stage: string; const Cmd: TStringArray; ExitCode: Integer;
  Ms: Int64; Outcome: TKpProcessOutcome): string;
function PhasedLogModelLine(TMs: Int64; const C: TPhasedModelCall): string;
function PhasedLogTier0Line(TMs: Int64; const State, Cause: string; Ms: Int64): string;
function PhasedLogOutcomeLine(TMs: Int64; const O: TPhasedLogOutcome): string;

{ opens <Dir>/kp-review-phased-<name>.jsonl (O_EXCL, O_NOFOLLOW, 0600, close-on-exec); the directory
  must exist and be a real directory. On success the log of the run is open and the process observer on. }
function PhasedLogOpen(const Dir: string; StartUtc: TDateTime; Pid: Integer; out Path, Why: string): Boolean;
procedure PhasedLogClose;
function PhasedLogActive: Boolean;
procedure PhasedLogSetClock(Clock: TPhasedLogClock);
{ the stage of the next tool lines: prep, stage1, tier0, stage2 }
procedure PhasedLogSetStage(const Stage: string);
{ one write per line; the first failure stops the log and leaves one stderr line for PhasedLogTakeFailure }
procedure PhasedLogWrite(const Line: string);
function PhasedLogTakeFailure: string;
{ test hook (D5.28-7): the N-th write and every later one fail; 0 = off }
procedure PhasedLogFailWritesFrom(N: Integer);

{ during a model call the tool lines stop; the last process of the call is kept for its model line }
procedure PhasedLogSuspendTools;
procedure PhasedLogResumeTools(out HaveCmd: Boolean; out Cmd: TStringArray; out ExitCode: Integer);

{ the lines of the run in course; nothing when the log is not open }
procedure PhasedLogStart(const AtUtc, Entry: string; Pid: Integer);
procedure PhasedLogModel(const C: TPhasedModelCall);
procedure PhasedLogTier0(const State, Cause: string; Ms: Int64);
procedure PhasedLogOutcome(const O: TPhasedLogOutcome);

{ one model line of a RunLadder tier: the stage is the first word of the label (probe for the probe), never
  the file or the claim after it; with exec, the process kept by PhasedLogResumeTools }
procedure PhasedLogLadder(const StageLabel: string; Probe: Boolean; Tier: Integer; const Profile: string;
  Exec: Boolean; const Res, Reason: string; Ms: Int64; HaveCmd: Boolean; const Cmd: TStringArray;
  ExitCode, LogJob, LogSlot: Integer);

{ the 5.25 outcome and the tier-0 state of the run in course, for the outcome line (with or without --json-out) }
procedure PhasedLogResetRun;
procedure PhasedLogNoteOutcome(const Status: string; Conclusive: Boolean; const Reason: string;
  const Reasons: array of string);
procedure PhasedLogNoteTier0(const State: string);
{ the outcome line of the run in course: refused or not, with what was noted }
function PhasedLogRunOutcome(ExitCode: Integer; const RefusedReason, RefusedArg: string): TPhasedLogOutcome;

{ the start of a run: opens the log the caller asked for (--log-dir) and writes its start line. False = the
  run is refused (usage_error arg=--log-dir) and Why says why; LogLine is the stderr line with the path. }
function PhasedRunOpenLog(const Args: array of string; const Entry: string; Clock: TPhasedLogClock;
  out LogLine, Why: string): Boolean;
{ the end of every run: the refused line on stdout, the outcome line of the log, the stderr line of a failed
  log. UsageError/UsageArg: what ParsePhasedArgs refused, when nothing more precise was recorded. }
procedure PhasedRunFinish(ExitCode: Integer; UsageError: Boolean; const UsageArg: string;
  var TextOut, TextErr: string);

implementation

uses
{$IFDEF UNIX}
  BaseUnix,
{$ENDIF}
  DateUtils, kpphasedrefusal;

var
  GFd: LongInt = -1;
  GClock: TPhasedLogClock = nil;
  GStage: string = 'prep';
  GFailFrom: Integer = 0;
  GWrites: Integer = 0;
  GFailure: string = '';
  GFailureTaken: Boolean = False;
  GSuspended: Boolean = False;
  GLastHave: Boolean = False;
  GLastCmd: TStringArray = nil;
  GLastExit: Integer = -1;

function IsNameChar(C: Char): Boolean;
begin
  Result := C in ['A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-'];
end;

{ ^[A-Za-z0-9._-]{1,64}$ }
function IsExeName(const S: string): Boolean;
var
  i: Integer;
begin
  Result := (Length(S) >= 1) and (Length(S) <= 64);
  for i := 1 to Length(S) do
    if not IsNameChar(S[i]) then
      Exit(False);
end;

{ ^--?[A-Za-z][A-Za-z0-9-]{0,39}$ }
function IsOptionName(const S: string): Boolean;
var
  i, P: Integer;
begin
  Result := False;
  if (Length(S) < 2) or (S[1] <> '-') then
    Exit;
  P := 2;
  if S[2] = '-' then
    P := 3;
  if (P > Length(S)) or not (S[P] in ['A'..'Z', 'a'..'z']) or (Length(S) - P > 39) then
    Exit;
  for i := P + 1 to Length(S) do
    if not (S[i] in ['A'..'Z', 'a'..'z', '0'..'9', '-']) then
      Exit;
  Result := True;
end;

{ ^[a-z]{1,12}(-[a-z]{1,12})?$ }
function IsSubcommand(const S: string): Boolean;
var
  i, Run, Dashes: Integer;
begin
  Result := False;
  Run := 0;
  Dashes := 0;
  for i := 1 to Length(S) do
    if S[i] in ['a'..'z'] then
    begin
      Inc(Run);
      if Run > 12 then
        Exit;
    end
    else if (S[i] = '-') and (Run > 0) and (Dashes = 0) then
    begin
      Inc(Dashes);
      Run := 0;
    end
    else
      Exit;
  Result := Run > 0;
end;

function PhasedLogCmd(const Exe: string; const Args: array of string): TStringArray;
var
  Base, A: string;
  i, N, Total, P: Integer;
begin
  Total := Length(Args) + 1;
  N := Total;
  if N > PhasedLogCmdMax then
    N := PhasedLogCmdMax + 1;
  SetLength(Result, N);
  Base := ExtractFileName(Exe);
  if IsExeName(Base) then
    Result[0] := Base
  else
    Result[0] := '<exe>';
  for i := 1 to N - 1 do
  begin
    if (Total > PhasedLogCmdMax) and (i = PhasedLogCmdMax) then
    begin
      Result[i] := '<+' + IntToStr(Total - PhasedLogCmdMax) + '>';
      Break;
    end;
    A := Args[i - 1];
    P := Pos('=', A);
    if IsOptionName(A) then
      Result[i] := A
    else if (P > 2) and IsOptionName(Copy(A, 1, P - 1)) then
      Result[i] := Copy(A, 1, P - 1) + '=<v>'
    else if (i <= 2) and IsSubcommand(A) then
      Result[i] := A
    else
      Result[i] := '<v>';
  end;
end;

function PhasedLogFileName(StartUtc: TDateTime; Pid: Integer): string;
begin
  Result := FormatDateTime('yyyymmdd"T"hhnnss"Z"', StartUtc) + '-p' + IntToStr(Pid);
end;

function JStr(const S: string): string;
begin
  Result := '"' + JsonEscape(S) + '"';
end;

function Head(TMs: Int64; const Ev: string): string;
begin
  if TMs < 0 then
    TMs := 0;
  Result := '{"v":' + IntToStr(PhasedLogVersion) + ',"ev":"' + Ev + '","t_ms":' + IntToStr(TMs);
end;

function CmdJson(const Cmd: TStringArray): string;
var
  i: Integer;
begin
  Result := '[';
  for i := 0 to High(Cmd) do
  begin
    if i > 0 then
      Result := Result + ',';
    Result := Result + JStr(Cmd[i]);
  end;
  Result := Result + ']';
end;

function PhasedLogStartLine(TMs: Int64; const AtUtc, Entry: string; Pid: Integer): string;
begin
  Result := Head(TMs, 'start') + ',"at":' + JStr(AtUtc) + ',"entry":' + JStr(Entry) + ',"pid":' +
    IntToStr(Pid) + '}';
end;

function PhasedLogToolLine(TMs: Int64; const Stage: string; const Cmd: TStringArray; ExitCode: Integer;
  Ms: Int64; Outcome: TKpProcessOutcome): string;
begin
  if Ms < 0 then
    Ms := 0;
  Result := Head(TMs, 'call') + ',"kind":"tool","stage":' + JStr(Stage) + ',"cmd":' + CmdJson(Cmd) +
    ',"exit":' + IntToStr(ExitCode) + ',"ms":' + IntToStr(Ms);
  case Outcome of
    kpoOk: Result := Result + ',"result":"ok"';
    kpoSpawnFailed: Result := Result + ',"result":"failed","reason":"spawn_failed"';
    kpoTimeout: Result := Result + ',"result":"failed","reason":"timeout"';
  else
    Result := Result + ',"result":"failed","reason":"exit_nonzero"';
  end;
  Result := Result + '}';
end;

function PhasedLogModelLine(TMs: Int64; const C: TPhasedModelCall): string;
var
  Ms: Int64;
begin
  Ms := C.Ms;
  if Ms < 0 then
    Ms := 0;
  Result := Head(TMs, 'call') + ',"kind":"model","stage":' + JStr(C.Stage) + ',"tier":' + IntToStr(C.Tier) +
    ',"profile":' + JStr(C.Profile) + ',"transport":' + JStr(C.Transport) + ',"ms":' + IntToStr(Ms) +
    ',"result":' + JStr(C.Result);
  if (C.Result <> 'ok') and (C.Reason <> '') then
    Result := Result + ',"reason":' + JStr(C.Reason);
  if C.HaveCmd then
    Result := Result + ',"cmd":' + CmdJson(C.Cmd) + ',"exit":' + IntToStr(C.ExitCode);
  if (C.Job >= 1) and (C.Slot >= 1) then
  begin
    Result := Result + ',"job":' + IntToStr(C.Job);
    Result := Result + ',"slot":' + IntToStr(C.Slot);
  end;
  Result := Result + '}';
end;

function PhasedLogTier0Line(TMs: Int64; const State, Cause: string; Ms: Int64): string;
begin
  if Ms < 0 then
    Ms := 0;
  Result := Head(TMs, 'tier0') + ',"state":' + JStr(State);
  if Cause <> '' then
    Result := Result + ',"cause":' + JStr(Cause);
  Result := Result + ',"ms":' + IntToStr(Ms) + '}';
end;

function PhasedLogOutcomeLine(TMs: Int64; const O: TPhasedLogOutcome): string;
var
  i: Integer;
begin
  Result := Head(TMs, 'outcome') + ',"exit":' + IntToStr(O.ExitCode) + ',"refused":' +
    BoolToStr(O.Refused, 'true', 'false');
  if O.Refused then
  begin
    Result := Result + ',"reason":' + JStr(O.Reason);
    if O.Arg <> '' then
      Result := Result + ',"arg":' + JStr(O.Arg);
  end
  else if O.HaveStatus then
  begin
    Result := Result + ',"status":' + JStr(O.Status) + ',"conclusive":' + BoolToStr(O.Conclusive, 'true', 'false');
    if O.OutReason = '' then
      Result := Result + ',"reason":null'
    else
      Result := Result + ',"reason":' + JStr(O.OutReason);
    Result := Result + ',"reasons":[';
    for i := 0 to High(O.Reasons) do
    begin
      if i > 0 then
        Result := Result + ',';
      Result := Result + JStr(O.Reasons[i]);
    end;
    Result := Result + ']';
    if O.Tier0 <> '' then
      Result := Result + ',"tier0":' + JStr(O.Tier0);
  end;
  Result := Result + '}';
end;

procedure ToolObserver(const Exe: string; const Args: array of string; ExitCode: Integer; Ms: Int64;
  Outcome: TKpProcessOutcome);
var
  TMs: Int64;
begin
  if GSuspended then
  begin
    GLastHave := True;
    GLastCmd := PhasedLogCmd(Exe, Args);
    GLastExit := ExitCode;
    Exit;
  end;
  TMs := 0;
  if Assigned(GClock) then
    TMs := GClock();
  PhasedLogWrite(PhasedLogToolLine(TMs, GStage, PhasedLogCmd(Exe, Args), ExitCode, Ms, Outcome));
end;

function PhasedLogOpen(const Dir: string; StartUtc: TDateTime; Pid: Integer; out Path, Why: string): Boolean;
{$IFDEF UNIX}
var
  St: stat;
  Fd: LongInt;
  Target: string;
{$ENDIF}
begin
  Result := False;
  Path := '';
  Why := '';
  PhasedLogClose;
{$IFDEF UNIX}
  if Dir = '' then
  begin
    Why := 'sem valor';
    Exit;
  end;
  { sem as barras finais: com elas o lstat seguiria o link e a recusa abaixo não dispararia }
  Target := Dir;
  while (Length(Target) > 1) and (Target[Length(Target)] = '/') do
    Delete(Target, Length(Target), 1);
  if FpLstat(PChar(Target), St) <> 0 then
  begin
    Why := 'o diretório não existe';
    Exit;
  end;
  if fpS_ISLNK(St.st_mode) then
  begin
    Why := 'link simbólico recusado';
    Exit;
  end;
  if not fpS_ISDIR(St.st_mode) then
  begin
    Why := 'não é um diretório';
    Exit;
  end;
  Path := IncludeTrailingPathDelimiter(Target) + 'kp-review-phased-' + PhasedLogFileName(StartUtc, Pid) + '.jsonl';
  Fd := FpOpen(PChar(Path), O_WRONLY or O_CREAT or O_EXCL or O_NOFOLLOW, &600);
  if Fd < 0 then
  begin
    Why := 'não abre o arquivo (errno ' + IntToStr(fpgeterrno) + ')';
    Path := '';
    Exit;
  end;
  { never inherited by a harness that stays alive }
  FpFcntl(Fd, F_SETFD, 1);  { FD_CLOEXEC is 1 on every POSIX system }
  GFd := Fd;
  GWrites := 0;
  GFailure := '';
  GFailureTaken := False;
  GSuspended := False;
  GLastHave := False;
  GStage := 'prep';
  KpSetProcessObserver(@ToolObserver);
  Result := True;
{$ELSE}
  Why := 'sem suporte nesta plataforma';
{$ENDIF}
end;

procedure PhasedLogClose;
begin
{$IFDEF UNIX}
  if GFd >= 0 then
  begin
    KpSetProcessObserver(nil);
    FpClose(GFd);
  end;
{$ENDIF}
  GFd := -1;
  GSuspended := False;
end;

function PhasedLogActive: Boolean;
begin
  Result := GFd >= 0;
end;

procedure PhasedLogSetClock(Clock: TPhasedLogClock);
begin
  GClock := Clock;
end;

procedure PhasedLogSetStage(const Stage: string);
begin
  GStage := Stage;
end;

procedure PhasedLogWrite(const Line: string);
{$IFDEF UNIX}
var
  Buf: string;
  Failed: Boolean;
{$ENDIF}
begin
{$IFDEF UNIX}
  if GFd < 0 then
    Exit;
  Inc(GWrites);
  Buf := Line + #10;
  Failed := (GFailFrom > 0) and (GWrites >= GFailFrom);
  if not Failed then
    Failed := FpWrite(GFd, Buf[1], Length(Buf)) <> Length(Buf);
  if Failed then
  begin
    { the first failure stops the log; it never changes the run }
    if GFailFrom > 0 then
      GFailure := 'escrita recusada (teste)'
    else
      GFailure := 'escrita incompleta (errno ' + IntToStr(fpgeterrno) + ')';
    KpSetProcessObserver(nil);
    FpClose(GFd);
    GFd := -1;
  end;
{$ENDIF}
end;

function PhasedLogTakeFailure: string;
begin
  Result := '';
  if (GFailure <> '') and not GFailureTaken then
  begin
    GFailureTaken := True;
    Result := 'kp-review-phased: log indisponível: ' + GFailure;
  end;
end;

procedure PhasedLogFailWritesFrom(N: Integer);
begin
  GFailFrom := N;
end;

procedure PhasedLogSuspendTools;
begin
  GSuspended := True;
  GLastHave := False;
  GLastCmd := nil;
  GLastExit := -1;
end;

procedure PhasedLogResumeTools(out HaveCmd: Boolean; out Cmd: TStringArray; out ExitCode: Integer);
begin
  GSuspended := False;
  HaveCmd := GLastHave;
  Cmd := GLastCmd;
  ExitCode := GLastExit;
  GLastHave := False;
  GLastCmd := nil;
end;

function NowMs: Int64;
begin
  Result := 0;
  if Assigned(GClock) then
    Result := GClock();
end;

procedure PhasedLogStart(const AtUtc, Entry: string; Pid: Integer);
begin
  PhasedLogWrite(PhasedLogStartLine(NowMs, AtUtc, Entry, Pid));
end;

procedure PhasedLogModel(const C: TPhasedModelCall);
begin
  PhasedLogWrite(PhasedLogModelLine(NowMs, C));
end;

procedure PhasedLogTier0(const State, Cause: string; Ms: Int64);
begin
  PhasedLogWrite(PhasedLogTier0Line(NowMs, State, Cause, Ms));
end;

procedure PhasedLogOutcome(const O: TPhasedLogOutcome);
begin
  PhasedLogWrite(PhasedLogOutcomeLine(NowMs, O));
end;

procedure PhasedLogLadder(const StageLabel: string; Probe: Boolean; Tier: Integer; const Profile: string;
  Exec: Boolean; const Res, Reason: string; Ms: Int64; HaveCmd: Boolean; const Cmd: TStringArray;
  ExitCode, LogJob, LogSlot: Integer);
var
  C: TPhasedModelCall;
  P: Integer;
begin
  if GFd < 0 then
    Exit;
  if Probe then
    C.Stage := 'probe'
  else
  begin
    P := Pos(' ', StageLabel);
    if P > 0 then
      C.Stage := Copy(StageLabel, 1, P - 1)
    else
      C.Stage := StageLabel;
    if not IsExeName(C.Stage) then
      C.Stage := 'unknown';
  end;
  C.Tier := Tier;
  C.Profile := Copy(Profile, 1, 128);
  if C.Profile = '' then
    C.Profile := '(ativo)';
  if Exec then
    C.Transport := 'exec'
  else
    C.Transport := 'acp';
  C.Ms := Ms;
  C.Result := Res;
  C.Reason := Reason;
  C.HaveCmd := Exec and HaveCmd;
  C.Cmd := Cmd;
  C.ExitCode := ExitCode;
  C.Job := LogJob;
  C.Slot := LogSlot;
  PhasedLogModel(C);
end;

var
  GRun: TPhasedLogOutcome;

procedure PhasedLogResetRun;
begin
  GRun.ExitCode := 0;
  GRun.Refused := False;
  GRun.Reason := '';
  GRun.Arg := '';
  GRun.HaveStatus := False;
  GRun.Status := '';
  GRun.Conclusive := False;
  GRun.OutReason := '';
  GRun.Reasons := nil;
  GRun.Tier0 := '';
end;

procedure PhasedLogNoteOutcome(const Status: string; Conclusive: Boolean; const Reason: string;
  const Reasons: array of string);
var
  i: Integer;
begin
  GRun.HaveStatus := True;
  GRun.Status := Status;
  GRun.Conclusive := Conclusive;
  GRun.OutReason := Reason;
  SetLength(GRun.Reasons, Length(Reasons));
  for i := 0 to High(Reasons) do
    GRun.Reasons[i] := Reasons[i];
end;

procedure PhasedLogNoteTier0(const State: string);
begin
  GRun.Tier0 := State;
end;

function PhasedLogRunOutcome(ExitCode: Integer; const RefusedReason, RefusedArg: string): TPhasedLogOutcome;
begin
  Result := GRun;
  Result.ExitCode := ExitCode;
  Result.Refused := RefusedReason <> '';
  Result.Reason := RefusedReason;
  Result.Arg := RefusedArg;
  if Result.Refused then
    Result.HaveStatus := False;
end;

function PhasedRunOpenLog(const Args: array of string; const Entry: string; Clock: TPhasedLogClock;
  out LogLine, Why: string): Boolean;
var
  Dir, Path: string;
  Present, NoValue: Boolean;
begin
  LogLine := '';
  Why := '';
  Result := True;
  Dir := PhasedLogDirFromArgs(Args, Present, NoValue);
  if not Present then
    Exit;
  if NoValue then
    Why := 'sem valor'
  else if PhasedLogOpen(Dir, LocalTimeToUniversal(Now), GetProcessID, Path, Why) then
    Why := '';
  if Why <> '' then
  begin
    SetPhasedRefusal(RefUsageError, '--log-dir');
    Exit(False);
  end;
  PhasedLogSetClock(Clock);
  PhasedLogStart(FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"', LocalTimeToUniversal(Now)), Entry, GetProcessID);
  LogLine := 'kp-review-phased: log=' + Path + LineEnding;
end;

procedure PhasedRunFinish(ExitCode: Integer; UsageError: Boolean; const UsageArg: string;
  var TextOut, TextErr: string);
var
  Reason, Arg, Fail: string;
begin
  if (ExitCode <> 0) and UsageError then
    SetPhasedRefusal(RefUsageError, UsageArg);
  Reason := FinalPhasedRefusal(ExitCode, Arg);
  if Reason <> '' then
  begin
    if (TextOut <> '') and (TextOut[Length(TextOut)] <> #10) then
      TextOut := TextOut + LineEnding;
    TextOut := TextOut + PhasedRefusalStdoutLine(Reason, Arg) + LineEnding;
  end;
  if PhasedLogActive then
    PhasedLogOutcome(PhasedLogRunOutcome(ExitCode, Reason, Arg));
  PhasedLogClose;
  PhasedLogSetClock(nil);
  Fail := PhasedLogTakeFailure;
  if Fail <> '' then
    TextErr := TextErr + Fail + LineEnding;
end;

end.
