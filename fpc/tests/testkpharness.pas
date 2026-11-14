unit testkpharness;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, kpharness;

type
  TTestHarness = class(TTestCase)
  published
    procedure TestUnknownOptionExit2;
    procedure TestHelp;
    procedure TestMissingZero;
    procedure TestDryRunSkills;
    procedure TestZeroAddFailure;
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
  OldPath, Empty: string;
begin
  Empty := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-empty-path-' + IntToStr(GetProcessID);
  ForceDirectories(Empty);
  OldPath := KpGetenv('PATH');
  try
    KpSetEnv('PATH', Empty);
    Opt := ParseHarnessArgs([]);
    AssertFalse(RunHarness('/tmp', Opt, OutT, ErrT, Code));
    AssertEquals(ExitHarnessFail, Code);
    AssertTrue(Pos('não encontrado no PATH', ErrT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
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
  end;
end;

procedure TTestHarness.TestZeroAddFailure;
var
  Opt: THarnessOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath: string;
begin
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-harn-fail-' + IntToStr(GetProcessID);
  StubDir := Root + '-bin';
  ForceDirectories(StubDir);
  MakeMiniRepo(Root);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'zero',
    '#!/bin/sh' + LineEnding + 'echo boom >&2' + LineEnding + 'exit 1' + LineEnding);
  OldPath := KpGetenv('PATH');
  try
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    Opt := ParseHarnessArgs([]);
    AssertFalse(RunHarness(Root, Opt, OutT, ErrT, Code));
    AssertEquals(ExitHarnessFail, Code);
    AssertTrue(Pos('[fail]', OutT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
  end;
end;

initialization
  RegisterTest(TTestHarness);
end.
