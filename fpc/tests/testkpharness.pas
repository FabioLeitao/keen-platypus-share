unit testkpharness;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, kptesttmp, kpharness;

type
  TTestHarness = class(TTestCase)
  published
    procedure TestUnknownOptionExit2;
    procedure TestHelp;
    procedure TestMissingZero;
    procedure TestDryRunSkills;
    procedure TestZeroAddFailure;
    { Tarefa 5.8 (#469): kp-harness-setup follows KP_HARNESS_CMD (default zero). }
    procedure Test58_OtherHarnessSkillsAreInfo;
    procedure Test58_MissingOtherHarnessNamesIt;
    procedure Test58_InstallDepsNeverInstallsZeroForOther;
  end;

implementation

uses
  BaseUnix, kpcommon;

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

procedure MakeMiniRepo(const Root: string);
var
  SL: TStringList;
begin
  ForceDirectories(IncludeTrailingPathDelimiter(Root) + 'skills/code-review');
  ForceDirectories(IncludeTrailingPathDelimiter(Root) + 'skills/security-recon');
  SL := TStringList.Create;
  try
    SL.Text := '# skill' + LineEnding;
    SL.SaveToFile(IncludeTrailingPathDelimiter(Root) + 'skills/code-review/SKILL.md');
    SL.SaveToFile(IncludeTrailingPathDelimiter(Root) + 'skills/security-recon/SKILL.md');
  finally
    SL.Free;
  end;
end;

procedure TTestHarness.TestUnknownOptionExit2;
var
  Opt: THarnessOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  Opt := ParseHarnessArgs(['--nope']);
  AssertTrue('usage flag', Opt.UsageError);
  AssertFalse(RunHarness('.', Opt, OutT, ErrT, Code));
  AssertEquals(ExitHarnessUsage, Code);
  AssertTrue(Pos('opção desconhecida', ErrT) > 0);
end;

procedure TTestHarness.TestHelp;
var
  Opt: THarnessOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  Opt := ParseHarnessArgs(['--help']);
  AssertTrue(RunHarness('.', Opt, OutT, ErrT, Code));
  AssertEquals(0, Code);
  AssertTrue(Pos('uso: kp-harness-setup', OutT) > 0);
end;

procedure TTestHarness.TestMissingZero;
var
  Opt: THarnessOptions;
  OutT, ErrT: string;
  Code: Integer;
  OldPath, Empty, SaveHarness: string;
begin
  Empty := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-empty-path-' + IntToStr(GetProcessID);
  ForceDirectories(Empty);
  OldPath := KpGetenv('PATH');
  SaveHarness := KpGetenv('KP_HARNESS_CMD');
  try
    KpSetEnv('KP_HARNESS_CMD', '');
    KpSetEnv('PATH', Empty);
    Opt := ParseHarnessArgs([]);
    AssertFalse(RunHarness('/tmp', Opt, OutT, ErrT, Code));
    AssertEquals(ExitHarnessFail, Code);
    AssertTrue(Pos('não encontrado no PATH', ErrT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', SaveHarness);
    RemoveTestTree(Empty);
  end;
end;

procedure TTestHarness.TestDryRunSkills;
var
  Opt: THarnessOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath: string;
begin
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-harn-' + IntToStr(GetProcessID);
  StubDir := Root + '-bin';
  ForceDirectories(StubDir);
  MakeMiniRepo(Root);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'zero',
    '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  try
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    Opt := ParseHarnessArgs(['--dry-run']);
    AssertTrue(RunHarness(Root, Opt, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('[info] code-review', OutT) > 0);
    AssertTrue(Pos('zero skills add', OutT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
  end;
end;

procedure TTestHarness.TestZeroAddFailure;
var
  Opt: THarnessOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, SaveHarness: string;
begin
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-harn-fail-' + IntToStr(GetProcessID);
  StubDir := Root + '-bin';
  ForceDirectories(StubDir);
  MakeMiniRepo(Root);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'zero',
    '#!/bin/sh' + LineEnding + 'echo boom >&2' + LineEnding + 'exit 1' + LineEnding);
  OldPath := KpGetenv('PATH');
  SaveHarness := KpGetenv('KP_HARNESS_CMD');
  try
    KpSetEnv('KP_HARNESS_CMD', '');
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    Opt := ParseHarnessArgs([]);
    AssertFalse(RunHarness(Root, Opt, OutT, ErrT, Code));
    AssertEquals(ExitHarnessFail, Code);
    AssertTrue(Pos('[fail]', OutT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', SaveHarness);
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
  end;
end;

{ D5.8-5: with another harness on PATH, `zero skills add` is never run and every
  skill is info (the skills are installed by the zero only), exit 0. }
procedure TTestHarness.Test58_OtherHarnessSkillsAreInfo;
var
  Opt: THarnessOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldCmd: string;
begin
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-harn-58a-' + IntToStr(GetProcessID);
  StubDir := Root + '-bin';
  ForceDirectories(StubDir);
  MakeMiniRepo(Root);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'opencode',
    '#!/bin/sh' + LineEnding + 'echo opencode-called >&2' + LineEnding + 'exit 1' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldCmd := KpGetenv('KP_HARNESS_CMD');
  try
    KpSetEnv('PATH', StubDir);
    KpSetEnv('KP_HARNESS_CMD', 'opencode');
    Opt := ParseHarnessArgs([]);
    AssertTrue(RunHarness(Root, Opt, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(OutT, Pos('[info] code-review', OutT) > 0);
    AssertTrue(OutT, Pos('[info] security-recon', OutT) > 0);
    AssertTrue(OutT, Pos('opencode', OutT) > 0);
    AssertEquals(OutT, 0, Pos('[fail]', OutT));
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
  end;
end;

{ D5.8-6: a missing harness fails naming KP_HARNESS_CMD, not 'zero'. }
procedure TTestHarness.Test58_MissingOtherHarnessNamesIt;
var
  Opt: THarnessOptions;
  OutT, ErrT: string;
  Code: Integer;
  OldPath, OldCmd, Empty: string;
begin
  Empty := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-empty-path-58-' + IntToStr(GetProcessID);
  ForceDirectories(Empty);
  OldPath := KpGetenv('PATH');
  OldCmd := KpGetenv('KP_HARNESS_CMD');
  try
    KpSetEnv('PATH', Empty);
    KpSetEnv('KP_HARNESS_CMD', 'kp-harness-inexistente-58');
    Opt := ParseHarnessArgs([]);
    AssertFalse(RunHarness(Empty, Opt, OutT, ErrT, Code));
    AssertEquals(ExitHarnessFail, Code);
    AssertTrue(ErrT, Pos('''kp-harness-inexistente-58'' não encontrado no PATH', ErrT) > 0);
    AssertEquals(ErrT, 0, Pos('''zero''', ErrT));
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    RemoveTestTree(Empty);
  end;
end;

{ D5.8-7: --install-deps installs only the zero; for another missing harness it
  says so and fails, without trying the zero installer. }
procedure TTestHarness.Test58_InstallDepsNeverInstallsZeroForOther;
var
  Opt: THarnessOptions;
  OutT, ErrT: string;
  Code: Integer;
  OldPath, OldCmd, Empty: string;
begin
  Empty := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-empty-path-58c-' + IntToStr(GetProcessID);
  ForceDirectories(Empty);
  OldPath := KpGetenv('PATH');
  OldCmd := KpGetenv('KP_HARNESS_CMD');
  try
    KpSetEnv('PATH', Empty);
    KpSetEnv('KP_HARNESS_CMD', 'kp-harness-inexistente-58');
    Opt := ParseHarnessArgs(['--install-deps', '--yes', '--dry-run']);
    AssertFalse(RunHarness(Empty, Opt, OutT, ErrT, Code));
    AssertEquals(ExitHarnessFail, Code);
    AssertTrue(ErrT, Pos('--install-deps só instala o zero', ErrT) > 0);
    AssertEquals(OutT, 0, Pos('zero-install', OutT + ErrT));
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    RemoveTestTree(Empty);
  end;
end;

initialization
  RegisterTest(TTestHarness);
end.
