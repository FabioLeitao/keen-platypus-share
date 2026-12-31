unit testkpdoctor;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, kptesttmp, kpdoctor, kpcommon;

type
  TTestDoctor = class(TTestCase)
  published
    procedure TestSkillStaleFailsDoctor;
    procedure TestSkillMatchOk;
    procedure TestMissingTagFails;
    procedure TestDuplicateTagOneLine;
    procedure TestPathShadowFails;
    procedure TestPathLinkToTheSameFileIsOk;
    procedure TestStatusTargetIsUsage;
    procedure TestStatusExitZero;
    procedure TestPipelockRequiredFailsWhenAbsent;
    procedure TestHarnessSuffixMissingFails;
    procedure TestHarnessToolsMissingSkillFails;
    procedure TestOscapDeclaredWithoutBinaryFails;
    { Tarefa 5.7 (#467): sondas do harness agnósticas (KP_HARNESS_CMD). }
    procedure Test57_1_SemverFromZeroLine;
    procedure Test57_2_Zero0130Ok;
    procedure Test57_3_Zero090Fails;
    procedure Test57_4_IntegerCompareNotText;
    procedure Test57_5_LegacySuffixLowVersionOk;
    procedure Test57_6_ZeroUnparseableFails;
    procedure Test57_7_UnknownHarnessInfo;
    procedure Test57_8_HelpConfirmsSubcommand;
    procedure Test57_9_DoctorZero0130Ok;
    procedure Test57_10_DoctorOpencodeInfoAcpOk;
    procedure Test57_11_DoctorMissingHarnessFails;
    procedure Test57_12_DoctorHarnessWithoutAcpFails;
    procedure Test57_13_DoctorExecSubcommandProbed;
    procedure Test57_14_StatusUsesHarnessCmd;
    procedure Test59_KnownHarnessIgnoresCase;
    procedure Test59_PreReleaseOfTheMinimumFails;
    { Tarefa 5.10 (#472): zero minimum 0.13.0. }
    procedure Test510_Zero0130Ok;
    procedure Test510_Zero0130BuildSuffixOk;
    procedure Test510_Zero0129Fails;
    procedure Test510_Zero0130Rc1Fails;
    procedure Test510_Zero0140Ok;
    procedure Test510_DetailTextBelowMinimum;
    { Tarefa 5.10 (#472): recomendação >= 0.14.0, regra compartilhada e agnóstica. }
    procedure Test510_Recommended0140Ok;
    procedure Test510_Recommended0130Warn;
    procedure Test510_RecommendedBuildSuffixOk;
    procedure Test510_RecommendedPreReleaseWarn;
    procedure Test510_RecommendedBelowMinimumWarn;
    procedure Test510_RecommendedUnknownHarnessInfo;
  end;

implementation

uses
  BaseUnix;

procedure WriteExec(const Path, Body: string);
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    SL.Text := Body;
    SL.SaveToFile(Path);
  finally
    SL.Free;
  end;
  FpChmod(Path, &755);
end;

function DoctorRoot: string;
begin
  Result := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-doc-' + IntToStr(GetProcessID);
end;

procedure Prepare(out Root, StubDir, OldPath, OldHome: string);
begin
  Root := DoctorRoot;
  StubDir := Root + '-bin';
  ForceDirectories(IncludeTrailingPathDelimiter(Root) + 'bin');
  ForceDirectories(IncludeTrailingPathDelimiter(Root) + 'skills/code-review');
  ForceDirectories(StubDir);
  with TStringList.Create do
  try
    Text := '# skill' + LineEnding;
    SaveToFile(IncludeTrailingPathDelimiter(Root) + 'skills/code-review/SKILL.md');
  finally
    Free;
  end;
  WriteExec(IncludeTrailingPathDelimiter(Root) + 'bin/kp-health',
    '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'zero',
    '#!/bin/sh' + LineEnding +
    'if [ "$1" = "exec" ]; then echo read_file; echo grep; echo glob; echo skill; exit 0; fi' +
    LineEnding +
    'if [ "$1" = "acp" ]; then echo "zero acp - serve ACP over stdio"; exit 0; fi' + LineEnding +
    'echo "zero stub 0.1+hdrtimeout.acpusage"' + LineEnding +
    'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'ollama',
    '#!/bin/sh' + LineEnding + 'echo NAME' + LineEnding + 'echo stub:latest' + LineEnding +
    'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'pipelock',
    '#!/bin/sh' + LineEnding +
    'if [ "$1" = "version" ]; then echo "pipelock version 0.0.0-test"; exit 0; fi' + LineEnding +
    'if [ "$1" = "doctor" ]; then echo "{\"ok\":true}"; exit 0; fi' + LineEnding +
    'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldHome := KpGetenv('HOME');
  KpSetEnv('PATH', IncludeTrailingPathDelimiter(Root) + 'bin' + PathSeparator + StubDir +
    PathSeparator + OldPath);
  KpSetEnv('HOME', Root + '-home');
  KpSetEnv('KP_DOCTOR_ZERO_CONFIG', Root + '/no-zero.json');
  KpSetEnv('KP_HEALTH_STATE_DIR', Root + '-state');
  KpSetEnv('KP_PIPELOCK_REQUIRED', '');
  KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', '');
  KpSetEnv('KP_OSCAP_PROFILE', '');
  KpSetEnv('KP_OSCAP_CONTENT', '');
  KpSetEnv('KP_HOST_POSTURE', '');
  KpSetEnv('KP_HARNESS_CMD', '');
  KpSetEnv('KP_HARNESS_EXEC_SUBCOMMAND', '');
end;

procedure Restore(const OldPath, OldHome: string);
begin
  KpSetEnv('PATH', OldPath);
  KpSetEnv('HOME', OldHome);
  KpSetEnv('KP_DOCTOR_ZERO_CONFIG', '');
  KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', '');
  KpSetEnv('KP_PIPELOCK_REQUIRED', '');
  KpSetEnv('KP_HEALTH_STATE_DIR', '');
  KpSetEnv('KP_HARNESS_CMD', '');
  KpSetEnv('KP_HARNESS_EXEC_SUBCOMMAND', '');
  { Every test calls Restore in its finally: Prepare's dirs go with it (#461). }
  RemoveTestTree(DoctorRoot);
  RemoveTestTree(DoctorRoot + '-bin');
  RemoveTestTree(DoctorRoot + '-home');
  RemoveTestTree(DoctorRoot + '-state');
end;

procedure TTestDoctor.TestSkillStaleFailsDoctor;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
  SL: TStringList;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  SL := TStringList.Create;
  try
    SL.Text := '{"code-review": {"hash": "sha256:0000"}}' + LineEnding;
    SL.SaveToFile(Root + '/skills.lock');
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/skills.lock');
    Opt := ParseDoctorArgs([]);
    AssertFalse(RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertEquals(ExitDoctorFail, Code);
    AssertTrue(Pos('DESATUALIZADA', OutT) > 0);
  finally
    SL.Free;
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.TestSkillMatchOk;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome, Hex: string;
  SL: TStringList;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  Hex := FileSHA256Hex(IncludeTrailingPathDelimiter(Root) + 'skills/code-review/SKILL.md');
  SL := TStringList.Create;
  try
    SL.Text := '{"code-review": {"hash": "sha256:' + Hex + '"}}' + LineEnding;
    SL.SaveToFile(Root + '/skills.lock');
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/skills.lock');
    Opt := ParseDoctorArgs([]);
    AssertTrue(OutT + ErrT, RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('[ok] skill code-review', OutT) > 0);
  finally
    SL.Free;
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.TestMissingTagFails;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
  SL: TStringList;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  SL := TStringList.Create;
  try
    SL.Text := '{"providers":[{"name":"local","baseURL":"http://127.0.0.1:11434","model":"gone:tag"}]}' +
      LineEnding;
    SL.SaveToFile(Root + '/zero.json');
    KpSetEnv('KP_DOCTOR_ZERO_CONFIG', Root + '/zero.json');
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseDoctorArgs([]);
    AssertFalse(RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertTrue(Pos('tag gone:tag', OutT) > 0);
  finally
    SL.Free;
    Restore(OldPath, OldHome);
  end;
end;

function Occurrences(const Hay, Needle: string): Integer;
var
  From, P: Integer;
begin
  Result := 0;
  if Needle = '' then
    Exit;
  From := 1;
  while From <= Length(Hay) do
  begin
    P := Pos(Needle, Copy(Hay, From, MaxInt));
    if P = 0 then
      Break;
    Inc(Result);
    From := From + P + Length(Needle) - 1;
  end;
end;

procedure TTestDoctor.TestDuplicateTagOneLine;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
  SL: TStringList;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  SL := TStringList.Create;
  try
    SL.Text := '{"providers":[' +
      '{"name":"a","baseURL":"http://127.0.0.1:11434","model":"gone:tag"},' +
      '{"name":"b","baseURL":"http://127.0.0.1:11434","model":"gone:tag"},' +
      '{"name":"c","baseURL":"http://localhost:11434","model":"gone:tag"}]}' + LineEnding;
    SL.SaveToFile(Root + '/zero.json');
    KpSetEnv('KP_DOCTOR_ZERO_CONFIG', Root + '/zero.json');
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseDoctorArgs([]);
    AssertFalse(RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertEquals(1, Occurrences(OutT, 'tag gone:tag'));
  finally
    SL.Free;
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.TestPathShadowFails;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  try
    WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'kp-health',
      '#!/bin/sh' + LineEnding + 'echo stale' + LineEnding);
    KpSetEnv('PATH', StubDir + PathSeparator + IncludeTrailingPathDelimiter(Root) + 'bin');
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseDoctorArgs([]);
    AssertFalse(RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertTrue(Pos('PATH resolve', OutT) > 0);
  finally
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.TestPathLinkToTheSameFileIsOk;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  try
    { a system package: /usr/bin/kp-health links to the file in the installed tree }
    if fpSymlink(PChar(IncludeTrailingPathDelimiter(Root) + 'bin/kp-health'),
      PChar(IncludeTrailingPathDelimiter(StubDir) + 'kp-health')) <> 0 then
      Fail('symlink');
    KpSetEnv('PATH', StubDir);
    Opt := ParseDoctorArgs([]);
    RunDoctor(Root, Opt, OutT, ErrT, Code);
    AssertTrue(OutT, Pos('[ok] path kp-health', OutT) > 0);
    AssertEquals(OutT, 0, Pos('PATH resolve', OutT));
  finally
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.TestStatusTargetIsUsage;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  Opt := ParseDoctorArgs(['--target', '127.0.0.1']);
  AssertFalse(RunStatus('.', Opt, OutT, ErrT, Code));
  AssertEquals(ExitDoctorUsage, Code);
  AssertTrue(Pos('tcp', OutT) = 0);
end;

procedure TTestDoctor.TestStatusExitZero;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  try
    Opt := ParseDoctorArgs([]);
    AssertTrue(OutT + ErrT, RunStatus(Root, Opt, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('inference-backend', OutT) > 0);
    AssertTrue(Pos('tcp ', OutT) = 0);
  finally
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.TestPipelockRequiredFailsWhenAbsent;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  try
    DeleteFile(IncludeTrailingPathDelimiter(StubDir) + 'pipelock');
    KpSetEnv('PATH', IncludeTrailingPathDelimiter(Root) + 'bin' + PathSeparator + StubDir);
    KpSetEnv('KP_PIPELOCK_REQUIRED', '1');
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseDoctorArgs([]);
    AssertFalse(RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertTrue(Pos('KP_PIPELOCK_REQUIRED=1', OutT) > 0);
  finally
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.TestHarnessSuffixMissingFails;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  try
    WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'zero',
      '#!/bin/sh' + LineEnding + 'echo "zero 0.9.0"' + LineEnding + 'exit 0' + LineEnding);
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseDoctorArgs([]);
    AssertFalse(RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertEquals(ExitDoctorFail, Code);
    AssertTrue(Pos('hdrtimeout', OutT) > 0);
    AssertTrue(Pos('acpusage', OutT) > 0);
  finally
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.TestHarnessToolsMissingSkillFails;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  try
    WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'zero',
      '#!/bin/sh' + LineEnding +
      'if [ "$1" = "exec" ]; then echo read_file; echo grep; echo glob; exit 0; fi' + LineEnding +
      'echo "zero stub 0.1+hdrtimeout.acpusage"' + LineEnding +
      'exit 0' + LineEnding);
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseDoctorArgs([]);
    AssertFalse(RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertEquals(ExitDoctorFail, Code);
    AssertTrue(Pos('tool skill ausente', OutT) > 0);
  finally
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.TestOscapDeclaredWithoutBinaryFails;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  try
    KpSetEnv('PATH', StubDir);
    KpSetEnv('KP_HOST_POSTURE', '1');
    KpSetEnv('KP_OSCAP_PROFILE', 'cis');
    KpSetEnv('KP_OSCAP_CONTENT', Root + '/no-scap');
    Opt := ParseDoctorArgs([]);
    AssertFalse(RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertTrue(Pos('oscap-declared', OutT) > 0);
  finally
    KpSetEnv('KP_HOST_POSTURE', '');
    KpSetEnv('KP_OSCAP_PROFILE', '');
    KpSetEnv('KP_OSCAP_CONTENT', '');
    Restore(OldPath, OldHome);
  end;
end;

{ ---- Tarefa 5.7 (#467) ---- }

procedure TTestDoctor.Test57_1_SemverFromZeroLine;
var
  Ma, Mi, Pa: Integer;
begin
  AssertTrue(ParseHarnessSemver(
    'zero 0.13.0+up.9.ffd7bb21.databoar.0342e638.rmodel.sbxcompanion.acphard', Ma, Mi, Pa));
  AssertEquals(0, Ma);
  AssertEquals(13, Mi);
  AssertEquals(0, Pa);
  AssertTrue(ParseHarnessSemver('opencode v2.3.0', Ma, Mi, Pa));
  AssertEquals(2, Ma);
  AssertEquals(3, Mi);
  AssertFalse(ParseHarnessSemver('zero stub 0.1+hdrtimeout.acpusage', Ma, Mi, Pa));
  AssertFalse(ParseHarnessSemver('zero', Ma, Mi, Pa));
  AssertFalse(ParseHarnessSemver('zero 0.13', Ma, Mi, Pa));
end;

procedure TTestDoctor.Test57_2_Zero0130Ok;
var
  St, Det: string;
begin
  JudgeHarnessVersion('zero', 'zero 0.13.0+up.9.ffd7bb21.databoar', St, Det);
  AssertEquals('ok', St);
  JudgeHarnessVersion('zero', 'zero 0.13.0', St, Det);
  AssertEquals('ok', St);
end;

procedure TTestDoctor.Test57_3_Zero090Fails;
var
  St, Det: string;
begin
  JudgeHarnessVersion('zero', 'zero 0.9.0', St, Det);
  AssertEquals('fail', St);
  AssertTrue(Det, Pos('zero 0.9.0 < 0.13.0: abaixo da versão em que o KP foi validado', Det) > 0);
end;

procedure TTestDoctor.Test57_4_IntegerCompareNotText;
var
  St, Det: string;
begin
  JudgeHarnessVersion('zero', 'zero 0.9.10', St, Det);
  AssertEquals('fail', St);
  JudgeHarnessVersion('zero', 'zero 1.0.0', St, Det);
  AssertEquals('ok', St);
end;

procedure TTestDoctor.Test57_5_LegacySuffixLowVersionOk;
var
  St, Det: string;
begin
  JudgeHarnessVersion('zero',
    'zero 0.9.0+up.3.99721c76.databoar.db9559bb.hdrtimeout.scanignore.acpusage', St, Det);
  AssertEquals('ok', St);
  JudgeHarnessVersion('zero', 'zero stub 0.1+hdrtimeout.acpusage', St, Det);
  AssertEquals('ok', St);
  JudgeHarnessVersion('zero', 'zero 0.9.0+hdrtimeout', St, Det);
  AssertEquals('fail', St);
end;

procedure TTestDoctor.Test57_6_ZeroUnparseableFails;
var
  St, Det: string;
begin
  JudgeHarnessVersion('zero', 'zero dev-build', St, Det);
  AssertEquals('fail', St);
  AssertTrue(Det, Pos('abaixo da versão em que o KP foi validado', Det) > 0);
end;

procedure TTestDoctor.Test57_7_UnknownHarnessInfo;
var
  St, Det: string;
begin
  JudgeHarnessVersion('opencode', 'opencode v2.3.0', St, Det);
  AssertEquals('info', St);
  AssertTrue(Det, Pos('opencode v2.3.0', Det) > 0);
  AssertTrue(Det, Pos('capacidades (usage por chamada, timeout de header) não verificáveis por versão', Det) > 0);
  AssertTrue(Det, Pos('tokens=n/d indica falta de usage', Det) > 0);
  { The table is keyed by the binary name: a path to zero is still zero. }
  JudgeHarnessVersion('/opt/x/zero', 'zero 0.9.0', St, Det);
  AssertEquals('fail', St);
end;

procedure TTestDoctor.Test57_8_HelpConfirmsSubcommand;
begin
  AssertTrue(HelpConfirmsSubcommand('opencode', 'acp',
    'DESCRIPTION' + LineEnding + '  Start an Agent Client Protocol server' + LineEnding +
    'USAGE' + LineEnding + '  opencode acp [flags]' + LineEnding));
  { Root help that only lists the subcommand does not confirm it. }
  AssertFalse(HelpConfirmsSubcommand('opencode', 'acp',
    'USAGE' + LineEnding + '  opencode <subcommand> [flags] [<directory>]' + LineEnding +
    '  acp                Start an Agent Client Protocol server' + LineEnding));
  AssertTrue(HelpConfirmsSubcommand('/home/u/.local/bin/zero', 'acp',
    'zero acp — serve the Agent Client Protocol (ACP) over stdio' + LineEnding));
  AssertFalse(HelpConfirmsSubcommand('zero', 'exec', 'zero execute-thing' + LineEnding));
end;

procedure WriteOpencodeStub(const StubDir: string);
begin
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'opencode',
    '#!/bin/sh' + LineEnding +
    'if [ "$1" = "--version" ]; then echo "opencode v2.3.0"; exit 0; fi' + LineEnding +
    'if [ "$1" = "acp" ]; then echo "USAGE"; echo "  opencode acp [flags]"; exit 0; fi' + LineEnding +
    'if [ "$1" = "run" ]; then echo "USAGE"; echo "  opencode run [message..]"; exit 0; fi' +
    LineEnding +
    'echo "USAGE"; echo "  opencode <subcommand> [flags] [<directory>]"' + LineEnding +
    'exit 0' + LineEnding);
end;

procedure TTestDoctor.Test57_9_DoctorZero0130Ok;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  try
    WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'zero',
      '#!/bin/sh' + LineEnding +
      'if [ "$1" = "exec" ]; then echo read_file; echo skill; exit 0; fi' + LineEnding +
      'if [ "$1" = "acp" ]; then echo "zero acp - serve ACP"; exit 0; fi' + LineEnding +
      'echo "zero 0.13.0+up.9.ffd7bb21.databoar.0342e638.rmodel.sbxcompanion.acphard"' +
      LineEnding + 'exit 0' + LineEnding);
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseDoctorArgs([]);
    AssertTrue(OutT + ErrT, RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(OutT, Pos('[ok] harness-build — zero 0.13.0', OutT) > 0);
    AssertTrue(OutT, Pos('[ok] harness-acp', OutT) > 0);
    AssertTrue(OutT, Pos('[ok] harness-tools', OutT) > 0);
  finally
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.Test57_10_DoctorOpencodeInfoAcpOk;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  try
    WriteOpencodeStub(StubDir);
    { No zero anywhere on PATH: the doctor must not need it. }
    DeleteFile(IncludeTrailingPathDelimiter(StubDir) + 'zero');
    KpSetEnv('PATH', IncludeTrailingPathDelimiter(Root) + 'bin' + PathSeparator + StubDir +
      PathSeparator + '/usr/bin' + PathSeparator + '/bin');
    KpSetEnv('KP_HARNESS_CMD', 'opencode');
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseDoctorArgs([]);
    AssertTrue(OutT + ErrT, RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(OutT, Pos('[info] harness-build — opencode v2.3.0', OutT) > 0);
    AssertTrue(OutT, Pos('tokens=n/d', OutT) > 0);
    AssertTrue(OutT, Pos('[ok] harness-acp', OutT) > 0);
    AssertTrue(OutT, Pos('[fail] harness', OutT) = 0);
    AssertTrue(OutT, Pos('zero ausente', OutT) = 0);
  finally
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.Test57_11_DoctorMissingHarnessFails;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  try
    KpSetEnv('KP_HARNESS_CMD', 'kp-harness-inexistente-57');
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseDoctorArgs([]);
    AssertFalse(RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertEquals(ExitDoctorFail, Code);
    AssertTrue(OutT, Pos('[fail] harness-build — kp-harness-inexistente-57 ausente no PATH', OutT) > 0);
  finally
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.Test57_12_DoctorHarnessWithoutAcpFails;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  try
    WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'zero',
      '#!/bin/sh' + LineEnding +
      'if [ "$1" = "exec" ]; then echo read_file; echo skill; exit 0; fi' + LineEnding +
      'if [ "$1" = "--version" ]; then echo "zero 0.13.0"; exit 0; fi' + LineEnding +
      'echo "unknown command \"$1\"" >&2' + LineEnding + 'exit 2' + LineEnding);
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseDoctorArgs([]);
    AssertFalse(RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertEquals(ExitDoctorFail, Code);
    AssertTrue(OutT, Pos('[fail] harness-acp', OutT) > 0);
  finally
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.Test57_13_DoctorExecSubcommandProbed;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  try
    WriteOpencodeStub(StubDir);
    KpSetEnv('KP_HARNESS_CMD', 'opencode');
    KpSetEnv('KP_HARNESS_EXEC_SUBCOMMAND', 'run');
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseDoctorArgs([]);
    AssertTrue(OutT + ErrT, RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertTrue(OutT, Pos('[ok] harness-exec — opencode run', OutT) > 0);
    { The default zero stub rejects an unknown subcommand with exit 2. }
    WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'zero',
      '#!/bin/sh' + LineEnding +
      'if [ "$1" = "acp" ]; then echo "zero acp - serve ACP"; exit 0; fi' + LineEnding +
      'if [ "$1" = "--version" ]; then echo "zero 0.13.0"; exit 0; fi' + LineEnding +
      'exit 2' + LineEnding);
    KpSetEnv('KP_HARNESS_CMD', 'zero');
    KpSetEnv('KP_HARNESS_EXEC_SUBCOMMAND', 'nope');
    AssertFalse(RunDoctor(Root, Opt, OutT, ErrT, Code));
    AssertTrue(OutT, Pos('[fail] harness-exec', OutT) > 0);
  finally
    Restore(OldPath, OldHome);
  end;
end;

procedure TTestDoctor.Test57_14_StatusUsesHarnessCmd;
var
  Opt: TDoctorOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome: string;
begin
  Prepare(Root, StubDir, OldPath, OldHome);
  try
    WriteOpencodeStub(StubDir);
    KpSetEnv('KP_HARNESS_CMD', 'opencode');
    Opt := ParseDoctorArgs([]);
    AssertTrue(OutT + ErrT, RunStatus(Root, Opt, OutT, ErrT, Code));
    AssertTrue(OutT, Pos('opencode v2.3.0', OutT) > 0);
  finally
    Restore(OldPath, OldHome);
  end;
end;

{ 5.9 item 2 (keen-platypus#471): the doctor's "is it the zero?" is the HarnessIsZero one }
procedure TTestDoctor.Test59_KnownHarnessIgnoresCase;
var
  St, Det: string;
begin
  JudgeHarnessVersion('/opt/tools/Zero.exe', 'zero 0.13.0', St, Det);
  AssertEquals('Zero.exe é o zero conhecido', 'ok', St);
  JudgeHarnessVersion('ZERO', 'zero 0.9.0', St, Det);
  AssertEquals('ZERO com versão baixa falha como o zero', 'fail', St);
end;

{ 5.9 item 4 (keen-platypus#471): a pre-release is below its release (semver precedence), so
  0.13.0-rc1 does not meet the 0.13.0 minimum; build metadata (+...) does not count. }
procedure TTestDoctor.Test59_PreReleaseOfTheMinimumFails;
var
  St, Det: string;
begin
  JudgeHarnessVersion('zero', 'zero 0.13.0-rc1', St, Det);
  AssertEquals('0.13.0-rc1 < 0.13.0', 'fail', St);
  JudgeHarnessVersion('zero', 'zero 0.13.0-rc.2+up.1', St, Det);
  AssertEquals('fail', St);
  JudgeHarnessVersion('zero', 'zero 0.13.0+up.1', St, Det);
  AssertEquals('metadado de build não é pré-release', 'ok', St);
  JudgeHarnessVersion('zero', 'zero 0.13.0-rc1', St, Det);
  AssertEquals('0.13.0-rc1 < 0.13.0', 'fail', St);
end;

{ Tarefa 5.10 (#472): zero minimum 0.13.0. }

procedure TTestDoctor.Test510_Zero0130Ok;
var
  St, Det: string;
begin
  JudgeHarnessVersion('zero', 'zero 0.13.0', St, Det);
  AssertEquals('0.13.0 é o mínimo', 'ok', St);
  JudgeHarnessVersion('zero', 'zero 0.13.0+up.9.ffd7bb21.databoar.0342e638.rmodel.sbxcompanion.acphard', St, Det);
  AssertEquals('build metadata não conta', 'ok', St);
end;

procedure TTestDoctor.Test510_Zero0130BuildSuffixOk;
var
  St, Det: string;
begin
  JudgeHarnessVersion('zero', 'zero 0.13.0+up.9.ffd7bb21.databoar.0342e638.rmodel.sbxcompanion.acphard', St, Det);
  AssertEquals('ok', St);
end;

procedure TTestDoctor.Test510_Zero0129Fails;
var
  St, Det: string;
begin
  JudgeHarnessVersion('zero', 'zero 0.12.9', St, Det);
  AssertEquals('0.12.9 < 0.13.0', 'fail', St);
  AssertTrue(Det, Pos('zero 0.12.9 < 0.13.0: abaixo da versão em que o KP foi validado', Det) > 0);
end;

procedure TTestDoctor.Test510_Zero0130Rc1Fails;
var
  St, Det: string;
begin
  JudgeHarnessVersion('zero', 'zero 0.13.0-rc1', St, Det);
  AssertEquals('0.13.0-rc1 < 0.13.0', 'fail', St);
  AssertTrue(Det, Pos('zero 0.13.0 < 0.13.0: abaixo da versão em que o KP foi validado', Det) > 0);
end;

procedure TTestDoctor.Test510_Zero0140Ok;
var
  St, Det: string;
begin
  JudgeHarnessVersion('zero', 'zero 0.14.0', St, Det);
  AssertEquals('0.14.0 > 0.13.0', 'ok', St);
end;

procedure TTestDoctor.Test510_DetailTextBelowMinimum;
var
  St, Det: string;
begin
  JudgeHarnessVersion('zero', 'zero 0.9.0', St, Det);
  AssertEquals('fail', St);
  AssertTrue(Det, Pos('zero 0.9.0 < 0.13.0: abaixo da versão em que o KP foi validado', Det) > 0);
  AssertTrue(Det, Pos('hdrtimeout', Det) > 0); AssertTrue(Det, Pos('acpusage', Det) > 0);;
end;

{ Tarefa 5.10 (#472): a recomendação é >= 0.14.0 para qualquer harness conhecido;
  abaixo disso é warn (0.13.0 continua sendo o mínimo suportado, nunca fail). }

procedure TTestDoctor.Test510_Recommended0140Ok;
var
  St, Det: string;
begin
  JudgeHarnessRecommendation('zero', 'zero 0.14.0', St, Det);
  AssertEquals('ok', St);
  JudgeHarnessRecommendation('zero',
    'zero 0.14.0+up.0.8d23195f.databoar.bf0010f0.rmodel.sbxcompanion.acphard.ustats', St, Det);
  AssertEquals('metadado de build não conta', 'ok', St);
  JudgeHarnessRecommendation('zero', 'zero 0.15.0', St, Det);
  AssertEquals('ok', St);
end;

procedure TTestDoctor.Test510_Recommended0130Warn;
var
  St, Det: string;
begin
  JudgeHarnessRecommendation('zero', 'zero 0.13.0', St, Det);
  AssertEquals('warn', St);
  AssertTrue(Det, Pos('0.13.0', Det) > 0);
  AssertTrue(Det, Pos('0.14.0', Det) > 0);
end;

procedure TTestDoctor.Test510_RecommendedBuildSuffixOk;
var
  St, Det: string;
begin
  JudgeHarnessRecommendation('zero', 'zero 0.14.0+up.9.databoar.rmodel', St, Det);
  AssertEquals('ok', St);
end;

procedure TTestDoctor.Test510_RecommendedPreReleaseWarn;
var
  St, Det: string;
begin
  JudgeHarnessRecommendation('zero', 'zero 0.14.0-rc1', St, Det);
  AssertEquals('warn', St);
end;

procedure TTestDoctor.Test510_RecommendedBelowMinimumWarn;
var
  St, Det: string;
begin
  { A recomendação não troca o veredito do mínimo: abaixo dele o doctor já falha;
    a recomendação não adiciona um segundo fail. }
  JudgeHarnessRecommendation('zero', 'zero 0.9.0', St, Det);
  AssertEquals('warn', St);
end;

procedure TTestDoctor.Test510_RecommendedUnknownHarnessInfo;
var
  St, Det: string;
begin
  JudgeHarnessRecommendation('opencode', 'opencode v2.3.0', St, Det);
  AssertEquals('info', St);
  JudgeHarnessRecommendation('/opt/x/zero', 'zero 0.13.0', St, Det);
  AssertEquals('o caminho não muda o harness conhecido', 'warn', St);
end;

initialization
  RegisterTest(TTestDoctor);
end.
