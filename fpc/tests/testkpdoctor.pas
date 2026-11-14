unit testkpdoctor;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, kpdoctor, kpcommon;

type
  TTestDoctor = class(TTestCase)
  published
    procedure TestSkillStaleFailsDoctor;
    procedure TestSkillMatchOk;
    procedure TestMissingTagFails;
    procedure TestDuplicateTagOneLine;
    procedure TestPathShadowFails;
    procedure TestStatusTargetIsUsage;
    procedure TestStatusExitZero;
    procedure TestPipelockRequiredFailsWhenAbsent;
    procedure TestHarnessSuffixMissingFails;
    procedure TestHarnessToolsMissingSkillFails;
    procedure TestOscapDeclaredWithoutBinaryFails;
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

procedure Prepare(out Root, StubDir, OldPath, OldHome: string);
begin
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-doc-' + IntToStr(GetProcessID);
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
end;

procedure Restore(const OldPath, OldHome: string);
begin
  KpSetEnv('PATH', OldPath);
  KpSetEnv('HOME', OldHome);
  KpSetEnv('KP_DOCTOR_ZERO_CONFIG', '');
  KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', '');
  KpSetEnv('KP_PIPELOCK_REQUIRED', '');
  KpSetEnv('KP_HEALTH_STATE_DIR', '');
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

initialization
  RegisterTest(TTestDoctor);
end.
