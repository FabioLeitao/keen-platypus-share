unit testkpphasedlog;

{$mode objfpc}{$H+}

{ Tarefa 5.28 (keen-platypus#504): as funções puras e o arquivo do log por execução (kpphasedlog) e da
  recusa com motivo enumerado (kpphasedrefusal). Itens D5.28-1 a D5.28-6 e a parte pura do D5.28-10 de
  docs/desenho/5.28.md. Os itens que passam pelo RunPhased ficam em testkpreviewphased (TTestRunLog528). }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedLog528 = class(TTestCase)
  protected
    procedure TearDown; override;
  published
    procedure TestD5281LogDirFromArgs;
    procedure TestD5282RefusalArg;
    procedure TestD5283CmdAllowlist;
    procedure TestD5283CmdCap;
    procedure TestD5284LineFields;
    procedure TestD5284AsciiOnly;
    procedure TestD5285OpenRefusals;
    procedure TestD5285OpenGood;
    procedure TestD5285Exclusive;
    procedure TestD5286Observer;
    procedure TestD5286SuspendKeepsLastCall;
    procedure TestD52810FinallyRefusal;
    procedure TestD52810RefusalLine;
    procedure TestD52810GroundingReason;
    procedure TestD54522ModelJobSlot;
  end;

implementation

uses
  BaseUnix, fpjson, jsonparser, kpcommon, kpjsonutf8, kpphasedlog, kpphasedrefusal, kpreviewphased, kptesttmp;

procedure TTestPhasedLog528.TearDown;
begin
  PhasedLogClose;
  PhasedLogFailWritesFrom(0);
  PhasedLogSetClock(nil);
  KpSetProcessObserver(nil);
  ResetPhasedRefusal;
end;

function TmpDir528(const Name: string): string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-528-' + Name + '-' + IntToStr(GetProcessID) + '-' +
    IntToStr(Random(999999));
end;

function Arr(const A: array of string): TStringArray;
var
  i: Integer;
begin
  SetLength(Result, Length(A));
  for i := 0 to High(A) do
    Result[i] := A[i];
end;

function Joined(const A: TStringArray): string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(A) do
  begin
    if i > 0 then
      Result := Result + '|';
    Result := Result + A[i];
  end;
end;

function Keys(O: TJSONObject): string;
var
  SL: TStringList;
  i: Integer;
begin
  SL := TStringList.Create;
  try
    for i := 0 to O.Count - 1 do
      SL.Add(O.Names[i]);
    SL.Sort;
    Result := StringReplace(Trim(SL.Text), LineEnding, ',', [rfReplaceAll]);
  finally
    SL.Free;
  end;
end;

{ D5.28-1 }
procedure TTestPhasedLog528.TestD5281LogDirFromArgs;
var
  Present, NoValue: Boolean;
begin
  AssertEquals('/d', PhasedLogDirFromArgs(['--log-dir', '/d'], Present, NoValue));
  AssertTrue(Present);
  AssertFalse(NoValue);
  AssertEquals('opção desconhecida não para', '/d', PhasedLogDirFromArgs(['--bogus', '--log-dir', '/d'], Present,
    NoValue));
  AssertEquals('o último vale', '/b', PhasedLogDirFromArgs(['--log-dir', '/a', '--log-dir', '/b'], Present, NoValue));
  AssertEquals('valor do --repo', '', PhasedLogDirFromArgs(['--repo', '--log-dir', 'x'], Present, NoValue));
  AssertFalse('o --log-dir é o valor do --repo', Present);
  AssertEquals('sem valor', '', PhasedLogDirFromArgs(['--log-dir'], Present, NoValue));
  AssertTrue(Present);
  AssertTrue('sem valor', NoValue);
  AssertEquals('sem a opção', '', PhasedLogDirFromArgs(['--pr', '1'], Present, NoValue));
  AssertFalse(Present);
  AssertFalse(NoValue);
  AssertTrue('o ParsePhasedArgs conhece a opção', not ParsePhasedArgs(['--log-dir', '/d']).UsageError);
  AssertEquals('/d', ParsePhasedArgs(['--log-dir', '/d']).LogDir);
end;

{ D5.28-2 }
procedure TTestPhasedLog528.TestD5282RefusalArg;
var
  O: TPhasedOptions;
begin
  O := ParsePhasedArgs(['--pr']);
  AssertTrue(O.UsageError);
  AssertEquals('--pr', O.UsageArg);
  O := ParsePhasedArgs(['--xyz']);
  AssertEquals('unknown', O.UsageArg);
  O := ParsePhasedArgs(['--base', 'main', '--pr', '1']);
  AssertEquals('--pr', O.UsageArg);
  O := ParsePhasedArgs(['alvo1', 'alvo2']);
  AssertEquals('positional', O.UsageArg);
  O := ParsePhasedArgs(['--token=ghp_segredo']);
  AssertEquals('o valor nunca aparece', 'unknown', O.UsageArg);
  AssertEquals('--repo', PhasedRefusalArg('--repo'));
  AssertEquals('--log-dir', PhasedRefusalArg('--log-dir'));
  AssertEquals('unknown', PhasedRefusalArg('--segredo-ghp_x'));
  AssertTrue(PhasedOptionTakesValue('--log-dir'));
  AssertFalse(PhasedOptionTakesValue('--diff-only'));
  AssertTrue(PhasedOptionIsKnown('--diff-only'));
end;

{ D5.28-3 }
procedure TTestPhasedLog528.TestD5283CmdAllowlist;
var
  Tok: string;
begin
  AssertEquals('gh|pr|view|<v>|--repo|<v>|--json|<v>|--jq|<v>',
    Joined(PhasedLogCmd('gh', ['pr', 'view', '502', '--repo', 'o/r', '--json', 'headRefOid', '--jq',
    '.headRefOid'])));
  AssertEquals('git|-C|<v>|<v>|<v>', Joined(PhasedLogCmd('git', ['-C', '/x/y', 'rev-parse', 'HEAD'])));
  AssertEquals('zero|exec|--prompt-file|<v>|--provider|<v>',
    Joined(PhasedLogCmd('zero', ['exec', '--prompt-file', '/tmp/kp-123/prompt.txt', '--provider', 'p1'])));
  Tok := 'ghp_' + StringOfChar('A', 36);
  { a and b fill the 2nd and 3rd argv elements (subcommands); the values come after them }
  AssertEquals('x|a|b|<v>|<v>|<v>|<v>|<v>', Joined(PhasedLogCmd('x', ['a', 'b', Tok, 'AKIAIOSFODNN7EXAMPLE', { gitleaks:allow — chave de exemplo da documentação da AWS (fixture de redação, 5.28) }
    'sk-abcdefghijklmnop', 'um texto', 'linha' + #10 + 'dois'])));
  AssertEquals('x|<v>|<v>|--token=<v>', Joined(PhasedLogCmd('x', ['A', 'B', '--token=abc'])));
  AssertEquals('gh', PhasedLogCmd('/usr/bin/gh', [])[0]);
  AssertEquals('<exe>', PhasedLogCmd('/opt/meu app', [])[0]);
  AssertEquals('<exe>', PhasedLogCmd('', [])[0]);
end;

procedure TTestPhasedLog528.TestD5283CmdCap;
var
  A: array of string;
  C: TStringArray;
  i: Integer;
begin
  { an argv of 70 elements: the executable and 69 arguments }
  SetLength(A, 69);
  for i := 0 to High(A) do
    A[i] := '--a' + IntToStr(i);
  C := PhasedLogCmd('gh', A);
  AssertEquals(65, Length(C));
  AssertEquals('<+6>', C[64]);
  AssertEquals('--a62', C[63]);
end;

function ParseLine(const L: string): TJSONObject;
var
  D: TJSONData;
begin
  D := KpJsonParseUtf8(L);
  if not (D is TJSONObject) then
  begin
    D.Free;
    raise Exception.Create('linha não é objeto: ' + L);
  end;
  Result := TJSONObject(D);
end;

function Model528(const Res, Reason: string; HaveCmd: Boolean): TPhasedModelCall;
begin
  Result.Stage := 'cand';
  Result.Tier := 2;
  Result.Profile := 'p1';
  Result.Transport := 'exec';
  Result.Ms := 15;
  Result.Result := Res;
  Result.Reason := Reason;
  Result.HaveCmd := HaveCmd;
  Result.Cmd := Arr(['zero', 'exec']);
  Result.ExitCode := 0;
  Result.Job := 0;
  Result.Slot := 0;
end;

{ D5.28-4: every ev with its fields and nothing else }
procedure TTestPhasedLog528.TestD5284LineFields;
var
  O: TJSONObject;
  Oc: TPhasedLogOutcome;
begin
  O := ParseLine(PhasedLogStartLine(0, '2026-11-24T12:00:00Z', 'pr', 42));
  try
    AssertEquals('at,entry,ev,pid,t_ms,v', Keys(O));
    AssertEquals(1, O.Integers['v']);
    AssertEquals('start', O.Strings['ev']);
    AssertEquals(42, O.Integers['pid']);
  finally
    O.Free;
  end;
  O := ParseLine(PhasedLogToolLine(5, 'prep', Arr(['gh', 'pr']), 0, 12, kpoOk));
  try
    AssertEquals('cmd,ev,exit,kind,ms,result,stage,t_ms,v', Keys(O));
    AssertEquals('call', O.Strings['ev']);
    AssertEquals('tool', O.Strings['kind']);
    AssertEquals('ok', O.Strings['result']);
  finally
    O.Free;
  end;
  O := ParseLine(PhasedLogToolLine(5, 'prep', Arr(['gh']), -1, 0, kpoSpawnFailed));
  try
    AssertEquals('cmd,ev,exit,kind,ms,reason,result,stage,t_ms,v', Keys(O));
    AssertEquals('failed', O.Strings['result']);
    AssertEquals('spawn_failed', O.Strings['reason']);
    AssertEquals(-1, O.Integers['exit']);
  finally
    O.Free;
  end;
  O := ParseLine(PhasedLogToolLine(5, 'stage1', Arr(['x']), 124, 9, kpoTimeout));
  try
    AssertEquals('timeout', O.Strings['reason']);
  finally
    O.Free;
  end;
  O := ParseLine(PhasedLogToolLine(5, 'stage1', Arr(['x']), 1, 9, kpoExitNonzero));
  try
    AssertEquals('exit_nonzero', O.Strings['reason']);
  finally
    O.Free;
  end;
  O := ParseLine(PhasedLogModelLine(7, Model528('ok', '', False)));
  try
    AssertEquals('ev,kind,ms,profile,result,stage,t_ms,tier,transport,v', Keys(O));
    AssertEquals('model', O.Strings['kind']);
    AssertEquals(2, O.Integers['tier']);
  finally
    O.Free;
  end;
  O := ParseLine(PhasedLogModelLine(7, Model528('failed', 'usage_limit', True)));
  try
    AssertEquals('cmd,ev,exit,kind,ms,profile,reason,result,stage,t_ms,tier,transport,v', Keys(O));
    AssertEquals('usage_limit', O.Strings['reason']);
  finally
    O.Free;
  end;
  O := ParseLine(PhasedLogTier0Line(9, 'unlicensed', 'license_missing', 3));
  try
    AssertEquals('cause,ev,ms,state,t_ms,v', Keys(O));
  finally
    O.Free;
  end;
  O := ParseLine(PhasedLogTier0Line(9, 'skipped', '', 0));
  try
    AssertEquals('ev,ms,state,t_ms,v', Keys(O));
  finally
    O.Free;
  end;
  Oc.ExitCode := 2;
  Oc.Refused := True;
  Oc.Reason := 'usage_error';
  Oc.Arg := 'unknown';
  Oc.HaveStatus := False;
  Oc.Status := '';
  Oc.Conclusive := False;
  Oc.OutReason := '';
  Oc.Reasons := nil;
  Oc.Tier0 := '';
  O := ParseLine(PhasedLogOutcomeLine(11, Oc));
  try
    AssertEquals('arg,ev,exit,reason,refused,t_ms,v', Keys(O));
    AssertTrue(O.Booleans['refused']);
  finally
    O.Free;
  end;
  Oc.Refused := False;
  Oc.Reason := '';
  Oc.Arg := '';
  Oc.ExitCode := 0;
  Oc.HaveStatus := True;
  Oc.Status := 'partial';
  Oc.OutReason := 'budget_exhausted';
  Oc.Reasons := Arr(['budget_exhausted']);
  Oc.Tier0 := 'unlicensed';
  O := ParseLine(PhasedLogOutcomeLine(11, Oc));
  try
    AssertEquals('conclusive,ev,exit,reason,reasons,refused,status,t_ms,tier0,v', Keys(O));
    AssertEquals('partial', O.Strings['status']);
    AssertEquals('budget_exhausted', O.Strings['reason']);
  finally
    O.Free;
  end;
  Oc.HaveStatus := False;
  Oc.Tier0 := '';
  O := ParseLine(PhasedLogOutcomeLine(11, Oc));
  try
    AssertEquals('só exit e refused', 'ev,exit,refused,t_ms,v', Keys(O));
  finally
    O.Free;
  end;
end;

{ D5.28-4: a profile with an emoji goes out as \u escapes and comes back the same }
procedure TTestPhasedLog528.TestD5284AsciiOnly;
var
  M: TPhasedModelCall;
  L: string;
  i: Integer;
  O: TJSONObject;
begin
  M := Model528('ok', '', False);
  M.Profile := 'p' + #$F0#$9F#$98#$80;
  L := PhasedLogModelLine(1, M);
  for i := 1 to Length(L) do
    AssertTrue('byte ' + IntToStr(Ord(L[i])), Ord(L[i]) < $80);
  AssertTrue('uma linha', Pos(#10, L) = 0);
  O := ParseLine(L);
  try
    AssertEquals(M.Profile, KpJsonGetUtf8(O, 'profile'));
  finally
    O.Free;
  end;
end;

function ModeOf528(const Path: string): Integer;
var
  St: stat;
begin
  Result := -1;
  if FpLstat(Path, St) = 0 then
    Result := St.st_mode and &777;
end;

function FileSize528(const Path: string): Int64;
var
  St: stat;
begin
  Result := -1;
  if FpLstat(Path, St) = 0 then
    Result := St.st_size;
end;

function CountFiles528(const Dir: string): Integer;
var
  SR: TSearchRec;
begin
  Result := 0;
  if FindFirst(IncludeTrailingPathDelimiter(Dir) + '*', faAnyFile, SR) = 0 then
  try
    repeat
      if (SR.Name <> '.') and (SR.Name <> '..') then
        Inc(Result);
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
end;

{ D5.28-5: a missing directory, a link to one, a plain file and a directory without write: refused }
procedure TTestPhasedLog528.TestD5285OpenRefusals;
var
  Base, Real, Link, Plain, RO, Path, Why: string;
  StartUtc: TDateTime;
  SL: TStringList;
begin
  Base := TmpDir528('open');
  Real := Base + '/real';
  Link := Base + '/link';
  Plain := Base + '/plain';
  RO := Base + '/ro';
  StartUtc := EncodeDate(2026, 11, 24) + EncodeTime(12, 0, 0, 0);
  ForceDirectories(Real);
  ForceDirectories(RO);
  try
    AssertEquals(0, FpSymlink(PChar(Real), PChar(Link)));
    SL := TStringList.Create;
    try
      SL.SaveToFile(Plain);
    finally
      SL.Free;
    end;
    AssertFalse('não existe', PhasedLogOpen(Base + '/nada', StartUtc, 1, Path, Why));
    AssertTrue(Why <> '');
    AssertFalse('link', PhasedLogOpen(Link, StartUtc, 1, Path, Why));
    AssertEquals('nada no alvo do link', 0, CountFiles528(Real));
    { a barra final não pode contornar a recusa do link (revisão da #508, bloqueante 2) }
    AssertFalse('link com barra final', PhasedLogOpen(Link + '/', StartUtc, 11, Path, Why));
    AssertEquals('nada no alvo do link com barra', 0, CountFiles528(Real));
    AssertFalse('link com barras finais', PhasedLogOpen(Link + '//', StartUtc, 12, Path, Why));
    AssertEquals('nada no alvo do link com barras', 0, CountFiles528(Real));
    AssertFalse('arquivo comum', PhasedLogOpen(Plain, StartUtc, 1, Path, Why));
    AssertFalse(PhasedLogActive);
    if FpGetuid <> 0 then
    begin
      FpChmod(PChar(RO), &500);
      AssertFalse('sem escrita', PhasedLogOpen(RO, StartUtc, 1, Path, Why));
      FpChmod(PChar(RO), &700);
      AssertEquals(0, CountFiles528(RO));
    end;
  finally
    FpChmod(PChar(RO), &700);
    RemoveTestTree(Base);
  end;
end;

procedure TTestPhasedLog528.TestD5285OpenGood;
var
  Dir, Path, Why: string;
  StartUtc: TDateTime;
begin
  Dir := TmpDir528('good');
  ForceDirectories(Dir);
  StartUtc := EncodeDate(2026, 11, 24) + EncodeTime(13, 4, 5, 0);
  try
    AssertEquals('20261124T130405Z-p77', PhasedLogFileName(StartUtc, 77));
    AssertTrue(Why, PhasedLogOpen(Dir, StartUtc, 77, Path, Why));
    AssertTrue(PhasedLogActive);
    AssertEquals(IncludeTrailingPathDelimiter(Dir) + 'kp-review-phased-20261124T130405Z-p77.jsonl', Path);
    AssertEquals(&600, ModeOf528(Path));
    PhasedLogWrite('{"v":1}');
    PhasedLogClose;
    AssertFalse(PhasedLogActive);
    AssertEquals(8, FileSize528(Path));
  finally
    PhasedLogClose;
    RemoveTestTree(Dir);
  end;
end;

procedure TTestPhasedLog528.TestD5285Exclusive;
var
  Dir, Path, Why: string;
  StartUtc: TDateTime;
begin
  Dir := TmpDir528('excl');
  ForceDirectories(Dir);
  StartUtc := EncodeDate(2026, 11, 24) + EncodeTime(13, 4, 5, 0);
  try
    AssertTrue(Why, PhasedLogOpen(Dir, StartUtc, 9, Path, Why));
    PhasedLogClose;
    AssertFalse('o mesmo nome já existe', PhasedLogOpen(Dir, StartUtc, 9, Path, Why));
    AssertFalse(PhasedLogActive);
  finally
    PhasedLogClose;
    RemoveTestTree(Dir);
  end;
end;

var
  GObs528: TStringList = nil;

procedure Obs528(const Exe: string; const Args: array of string; ExitCode: Integer; Ms: Int64;
  Outcome: TKpProcessOutcome);
begin
  if GObs528 <> nil then
    GObs528.Add(ExtractFileName(Exe) + ' ' + IntToStr(ExitCode) + ' ' + IntToStr(Ord(Outcome)) + ' ' +
      BoolToStr(Ms >= 0, 'ms', 'neg'));
end;

{ D5.28-6 }
procedure TTestPhasedLog528.TestD5286Observer;
var
  Out1: string;
  Code: Integer;
begin
  GObs528 := TStringList.Create;
  try
    KpSetProcessObserver(@Obs528);
    RunCapture('true', [], 5000, Out1, Code);
    RunCapture('false', [], 5000, Out1, Code);
    RunCapture('kp-no-such-exe-528', [], 5000, Out1, Code);
    AssertEquals(3, GObs528.Count);
    AssertEquals('true 0 ' + IntToStr(Ord(kpoOk)) + ' ms', GObs528[0]);
    AssertEquals('false 1 ' + IntToStr(Ord(kpoExitNonzero)) + ' ms', GObs528[1]);
    AssertEquals('kp-no-such-exe-528 -1 ' + IntToStr(Ord(kpoSpawnFailed)) + ' ms', GObs528[2]);
    KpSetProcessObserver(nil);
    RunCapture('true', [], 5000, Out1, Code);
    AssertEquals('sem observador, nada', 3, GObs528.Count);
  finally
    KpSetProcessObserver(nil);
    FreeAndNil(GObs528);
  end;
end;

{ D5.28-6: during a model call the tool lines stop; its last process comes back for the model line }
procedure TTestPhasedLog528.TestD5286SuspendKeepsLastCall;
var
  Dir, Path, Why, Out1: string;
  Code, ExitC: Integer;
  Have: Boolean;
  Cmd: TStringArray;
  SL: TStringList;
begin
  Dir := TmpDir528('susp');
  ForceDirectories(Dir);
  SL := TStringList.Create;
  try
    AssertTrue(Why, PhasedLogOpen(Dir, Now, 3, Path, Why));
    PhasedLogSetStage('prep');
    RunCapture('true', ['--version'], 5000, Out1, Code);
    PhasedLogSuspendTools;
    RunCapture('false', ['exec', '--prompt-file', '/tmp/x'], 5000, Out1, Code);
    PhasedLogResumeTools(Have, Cmd, ExitC);
    PhasedLogClose;
    AssertTrue(Have);
    AssertEquals('false|exec|--prompt-file|<v>', Joined(Cmd));
    AssertEquals(1, ExitC);
    SL.LoadFromFile(Path);
    AssertEquals('só a linha do true', 1, SL.Count);
    AssertTrue(SL[0], Pos('"cmd":["true","--version"]', SL[0]) > 0);
    AssertTrue(SL[0], Pos('"stage":"prep"', SL[0]) > 0);
  finally
    PhasedLogClose;
    SL.Free;
    RemoveTestTree(Dir);
  end;
end;

{ D5.28-10, the function of the finally }
procedure TTestPhasedLog528.TestD52810FinallyRefusal;
var
  A: string;
begin
  AssertEquals('saída 1 sem registro', 'unclassified', PhasedRefusalOf(1, False, False, '', '', A));
  AssertEquals('', A);
  AssertEquals('saída 0', '', PhasedRefusalOf(0, False, False, 'usage_error', '--pr', A));
  AssertEquals('outcome calculado', '', PhasedRefusalOf(1, True, False, '', '', A));
  AssertEquals('depois de uma chamada de modelo', '', PhasedRefusalOf(1, False, True, '', '', A));
  AssertEquals('ref_mismatch', PhasedRefusalOf(2, False, False, 'ref_mismatch', '', A));
  AssertEquals('usage_error', PhasedRefusalOf(2, False, False, 'usage_error', '--pr', A));
  AssertEquals('--pr', A);
  ResetPhasedRefusal;
  SetPhasedRefusal('stage1_failed');
  SetPhasedRefusal('unclassified');
  AssertEquals('o primeiro vence', 'stage1_failed', FinalPhasedRefusal(1, A));
  NotePhasedOutcomeComputed;
  AssertEquals('', FinalPhasedRefusal(1, A));
  ResetPhasedRefusal;
  AssertEquals('unclassified', FinalPhasedRefusal(2, A));
end;

procedure TTestPhasedLog528.TestD52810RefusalLine;
var
  i: Integer;
  R: TStringArray;
begin
  AssertEquals('kp-review-phased: refused reason=usage_error arg=unknown',
    PhasedRefusalStdoutLine('usage_error', 'unknown'));
  AssertEquals('kp-review-phased: refused reason=ref_mismatch', PhasedRefusalStdoutLine('ref_mismatch', ''));
  R := PhasedRefusalReasons;
  AssertEquals(13, Length(R));
  for i := 0 to High(R) do
    AssertTrue(R[i], (Length(R[i]) <= 40) and (R[i] = LowerCase(R[i])));
end;

procedure TTestPhasedLog528.TestD52810GroundingReason;
begin
  AssertEquals('ref_mismatch', GroundingRefusalReason('ref_mismatch: HEAD abc != head da PR def'));
  AssertEquals('repo_mismatch', GroundingRefusalReason('repo_mismatch: origin x'));
  AssertEquals('checkout_missing', GroundingRefusalReason('checkout_missing: sem checkout'));
  AssertEquals('checkout_missing', GroundingRefusalReason('outra coisa'));
end;

{ D5.45-22 (keen-platypus#533): job and slot on model lines when P > 1 only }
procedure TTestPhasedLog528.TestD54522ModelJobSlot;
var
  M: TPhasedModelCall;
  O: TJSONObject;
  K: string;
begin
  M := Model528('ok', '', False);
  O := ParseLine(PhasedLogModelLine(7, M));
  try
    K := Keys(O);
    AssertEquals(0, Pos('job', K));
    AssertEquals(0, Pos('slot', K));
  finally
    O.Free;
  end;
  M.Job := 2;
  M.Slot := 1;
  O := ParseLine(PhasedLogModelLine(8, M));
  try
    AssertEquals(2, O.Integers['job']);
    AssertEquals(1, O.Integers['slot']);
    AssertTrue(Assigned(O.Find('job')));
    AssertTrue(Assigned(O.Find('slot')));
  finally
    O.Free;
  end;
end;

initialization
  RegisterTest(TTestPhasedLog528);
end.
