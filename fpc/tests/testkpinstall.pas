unit testkpinstall;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, kptesttmp, kpinstall, kpcommon, kpharness, kphealth;

type
  TTestInstall = class(TTestCase)
  published
    procedure TestNoManagerFailsLoud;
    procedure TestConfirmRequiredInCi;
    procedure TestBrewOllamaRecipe;
    procedure TestZeroPrefersUserLocalScript;
    procedure TestOllamaPrefersBrewOverApt;
    procedure TestHealthParsesInstallFlags;
    procedure TestHarnessParsesInstallFlags;
    procedure TestZeroUserScriptUsesPrivateInstallDir;
    procedure TestPosturePackageNames;
    procedure TestHostPostureInstallOptIn;
    procedure TestScapContentPicksDatastream;
  end;

implementation

{$IFDEF UNIX}
uses
  BaseUnix;
{$ENDIF}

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
{$IFDEF UNIX}
  FpChmod(Path, &755);
{$ENDIF}
end;

procedure TTestInstall.TestNoManagerFailsLoud;
var
  OldPath, Empty, OutT, ErrT: string;
  Code: Integer;
begin
  Empty := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-nomgr-' + IntToStr(GetProcessID);
  ForceDirectories(Empty);
  OldPath := KpGetenv('PATH');
  try
    KpSetEnv('PATH', Empty);
    AssertEquals('', DetectPackageManager);
    AssertEquals('', PickInstallTag(ikOllama));
    AssertEquals('', PickInstallTag(ikZero));
    AssertFalse(TryInstallDep(ikOllama, True, False, OutT, ErrT, Code));
    AssertEquals(ExitInstallNoManager, Code);
    AssertTrue(Pos('SETUP.md', ErrT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    RemoveTestTree(Empty);
  end;
end;

procedure TTestInstall.TestConfirmRequiredInCi;
var
  Stub, OldPath, OldCi, OutT, ErrT: string;
  Code: Integer;
begin
  Stub := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-brewstub-' + IntToStr(GetProcessID);
  ForceDirectories(Stub);
  WriteExec(IncludeTrailingPathDelimiter(Stub) + 'brew',
    '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldCi := GetEnvironmentVariable('CI');
  try
    KpSetEnv('PATH', Stub);
    KpSetEnv('CI', 'true');
    AssertEquals('brew', DetectPackageManager);
    AssertEquals('ollama-brew', PickInstallTag(ikOllama));
    AssertFalse(TryInstallDep(ikOllama, False, False, OutT, ErrT, Code));
    AssertEquals(ExitInstallNeedConfirm, Code);
    AssertTrue(Pos('--yes', ErrT) > 0);
    AssertTrue(Pos('TTY', ErrT) > 0);
    AssertTrue(TryInstallDep(ikOllama, False, True, OutT, ErrT, Code));
    AssertTrue(Pos('dry-run', OutT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('CI', OldCi);
    RemoveTestTree(Stub);
  end;
end;

procedure TTestInstall.TestBrewOllamaRecipe;
begin
{$IFDEF DARWIN}
  AssertEquals('brew install --cask ollama', InstallCommandLine(ikOllama, 'brew'));
{$ELSE}
  AssertEquals('brew install ollama', InstallCommandLine(ikOllama, 'brew'));
{$ENDIF}
  AssertEquals('brew install Gitlawb/homebrew-tap/zero', InstallCommandLine(ikZero, 'brew'));
  AssertTrue(Pos('--scope user', InstallCommandLine(ikOllama, 'winget')) > 0);
  AssertTrue(Pos('@gitlawb/zero@', InstallCommandLine(ikZero, 'npm')) > 0);
end;

procedure TTestInstall.TestZeroPrefersUserLocalScript;
var
  Stub, OldPath: string;
begin
  Stub := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-zorder-' + IntToStr(GetProcessID);
  ForceDirectories(Stub);
  WriteExec(IncludeTrailingPathDelimiter(Stub) + 'curl', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(Stub) + 'brew', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(Stub) + 'npm', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  try
    KpSetEnv('PATH', Stub);
    AssertEquals('zero-user-script', PickInstallTag(ikZero));
  finally
    KpSetEnv('PATH', OldPath);
    RemoveTestTree(Stub);
  end;
end;

procedure TTestInstall.TestOllamaPrefersBrewOverApt;
var
  Stub, OldPath: string;
begin
  Stub := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-oorder-' + IntToStr(GetProcessID);
  ForceDirectories(Stub);
  WriteExec(IncludeTrailingPathDelimiter(Stub) + 'brew', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(Stub) + 'apt-get', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(Stub) + 'sudo', '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  try
    KpSetEnv('PATH', Stub);
    AssertEquals('ollama-brew', PickInstallTag(ikOllama));
  finally
    KpSetEnv('PATH', OldPath);
    RemoveTestTree(Stub);
  end;
end;

procedure TTestInstall.TestHealthParsesInstallFlags;
var
  Opt: THealthOptions;
begin
  Opt := ParseHealthArgs(['--install-missing', '--yes', '--dry-run']);
  AssertTrue(Opt.InstallMissing);
  AssertTrue(Opt.YesConfirm);
  AssertTrue(Opt.DryRun);
end;

procedure TTestInstall.TestHarnessParsesInstallFlags;
var
  Opt: THarnessOptions;
begin
  Opt := ParseHarnessArgs(['--install-deps', '--yes']);
  AssertTrue(Opt.InstallDeps);
  AssertTrue(Opt.YesConfirm);
end;

procedure TTestInstall.TestZeroUserScriptUsesPrivateInstallDir;
var
  Stub, OldPath, OldHome, Home, OutLog, DirLog, OutT, ErrT, ScriptPath, ParentDir, ModeLine: string;
  SL: TStringList;
  Code: Integer;
begin
{$IFDEF UNIX}
  Stub := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-install-stub-' + IntToStr(GetProcessID);
  OutLog := IncludeTrailingPathDelimiter(Stub) + 'curl-out.log';
  DirLog := IncludeTrailingPathDelimiter(Stub) + 'curl-dir.log';
  ForceDirectories(Stub);
  WriteExec(IncludeTrailingPathDelimiter(Stub) + 'curl',
    '#!/bin/sh' + LineEnding +
    'set -eu' + LineEnding +
    'out=""' + LineEnding +
    'while [ $# -gt 0 ]; do' + LineEnding +
    '  if [ "$1" = "--output" ]; then out="$2"; shift 2; continue; fi' + LineEnding +
    '  shift' + LineEnding +
    'done' + LineEnding +
    'test -n "$out"' + LineEnding +
    'printf ''%s\n'' "$out" >>"' + OutLog + '"' + LineEnding +
    'parent=${out%/*}' + LineEnding +
    'if [ -x /usr/bin/stat ]; then /usr/bin/stat -c ''%a %u'' "$parent" >>"' + DirLog +
    '"; fi' + LineEnding +
    'printf ''#!/bin/sh'' >"$out"' + LineEnding +
    'printf ''\nexit 0\n'' >>"$out"' + LineEnding +
    'if [ -x /bin/chmod ]; then /bin/chmod 700 "$out"; fi' + LineEnding +
    'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldHome := KpGetenv('HOME');
  Home := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-install-home-' + IntToStr(GetProcessID);
  try
    KpSetEnv('HOME', Home);
    ForceDirectories(KpGetenv('HOME') + DirectorySeparator + '.local' + DirectorySeparator + 'bin');
    KpSetEnv('PATH', Stub);
    if not TryInstallDep(ikZero, True, False, OutT, ErrT, Code) then
      Fail(ErrT);
    AssertEquals(0, Code);
    SL := TStringList.Create;
    try
      SL.LoadFromFile(OutLog);
      AssertEquals(1, SL.Count);
      ScriptPath := Trim(SL[0]);
      AssertTrue(Pos('/kp-install.', ScriptPath) > 0);
      AssertTrue(Pos('install.sh', ScriptPath) > 0);
      AssertFalse(SameText(ScriptPath, IncludeTrailingPathDelimiter(GetTempDir) +
        'kp-zero-install.sh'));
      ParentDir := ExtractFileDir(ScriptPath);
      AssertFalse(DirectoryExists(ParentDir));
      if FileExists(DirLog) then
      begin
        SL.LoadFromFile(DirLog);
        if SL.Count > 0 then
        begin
          ModeLine := Trim(SL[0]);
          AssertTrue(Copy(ModeLine, 1, 3) = '700');
          AssertEquals(IntToStr(fpGetUID), Trim(Copy(ModeLine, 5, MaxInt)));
        end;
      end;
    finally
      SL.Free;
    end;
  finally
    KpSetEnv('PATH', OldPath);
    { HOME pointed at a dir this test removes; later tests must not inherit it. }
    KpSetEnv('HOME', OldHome);
    RemoveTestTree(Stub);
    RemoveTestTree(Home);
  end;
{$ELSE}
  { Unix-only }
{$ENDIF}
end;

procedure TTestInstall.TestPosturePackageNames;
begin
  AssertEquals('', PosturePackage(ikGrype, 'apt'));
  AssertEquals('', PosturePackage(ikGrype, 'dnf'));
  AssertEquals('', PosturePackage(ikGrype, 'pacman'));
  AssertEquals('grype', PosturePackage(ikGrype, 'brew'));
  AssertEquals('ssg-base', PosturePackage(ikScapContent, 'apt'));
  AssertEquals('scap-security-guide', PosturePackage(ikScapContent, 'dnf'));
  AssertEquals('', PosturePackage(ikScapContent, 'brew'));
  AssertEquals('openscap-scanner', PosturePackage(ikOscap, 'apt'));
  AssertEquals('openscap', PosturePackage(ikOscap, 'brew'));
  AssertEquals('lynis', PosturePackage(ikLynis, 'pacman'));
end;

procedure TTestInstall.TestHostPostureInstallOptIn;
var
  Stub, OldPath, OldPosture, Root, OutT, ErrT, BrewLog: string;
  Opt: THealthOptions;
  Code: Integer;
begin
  Stub := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-posture-' + IntToStr(GetProcessID);
  Root := Stub + '-root';
  BrewLog := IncludeTrailingPathDelimiter(Stub) + 'brew.log';
  ForceDirectories(Stub);
  ForceDirectories(Root);
  WriteExec(IncludeTrailingPathDelimiter(Stub) + 'brew',
    '#!/bin/sh' + LineEnding + 'echo "$@" >> "' + BrewLog + '"' + LineEnding + 'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(Stub) + 'apt-get',
    '#!/bin/sh' + LineEnding + 'echo apt >> "' + BrewLog + '"' + LineEnding + 'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(Stub) + 'sudo',
    '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(Stub) + 'zero',
    '#!/bin/sh' + LineEnding + 'echo zero' + LineEnding + 'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(Stub) + 'ollama',
    '#!/bin/sh' + LineEnding + 'echo NAME' + LineEnding + 'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldPosture := KpGetenv('KP_HOST_POSTURE');
  try
    KpSetEnv('PATH', Stub);
    KpSetEnv('KP_HOST_POSTURE', '');
    KpSetEnv('KP_OSCAP_CONTENT', '');
    KpSetEnv('KP_OSCAP_PROFILE', '');
    Opt := ParseHealthArgs(['--install-missing', '--dry-run', '--yes']);
    RunHealth(Root, Opt, OutT, ErrT, Code);
    AssertTrue(Pos('dry-run [grype-', OutT) > 0);
    AssertEquals(0, Pos('dry-run [lynis-', OutT));
    AssertEquals(0, Pos('dry-run [oscap-', OutT));
    AssertEquals(0, Pos('dry-run [scap-', OutT));
    AssertTrue(Pos('KP_HOST_POSTURE=1', OutT) > 0);
    AssertFalse(FileExists(BrewLog));
    KpSetEnv('KP_HOST_POSTURE', '1');
    RunHealth(Root, Opt, OutT, ErrT, Code);
    AssertTrue(Pos('dry-run [lynis-', OutT) > 0);
    AssertTrue(Pos('dry-run [oscap-', OutT) > 0);
    AssertTrue(Pos('dry-run [scap-', OutT) > 0);
    AssertFalse(FileExists(BrewLog));
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HOST_POSTURE', OldPosture);
    RemoveTestTree(Stub);
    RemoveTestTree(Root);
  end;
end;

procedure TTestInstall.TestScapContentPicksDatastream;
var
  Dir, OldContent, Name, FileName: string;
  Files: array[0..3] of string;
  i: Integer;
  SL: TStringList;
begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-scap-ds-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  Files[0] := 'ssg-debian12-cpe-dictionary.xml';
  Files[1] := 'ssg-debian12-oval.xml';
  Files[2] := 'ssg-debian12-xccdf.xml';
  Files[3] := 'ssg-debian12-ds.xml';
  for i := 0 to 3 do
  begin
    SL := TStringList.Create;
    try
      SL.Text := '<Benchmark/>';
      SL.SaveToFile(IncludeTrailingPathDelimiter(Dir) + Files[i]);
    finally
      SL.Free;
    end;
  end;
  OldContent := KpGetenv('KP_OSCAP_CONTENT');
  try
    KpSetEnv('KP_OSCAP_CONTENT', Dir);
    Name := ScapContentResolved;
    FileName := IncludeTrailingPathDelimiter(Dir) + 'ssg-debian12-ds.xml';
    AssertEquals(FileName, Name);
    DeleteFile(FileName);
    AssertEquals('', ScapContentResolved);
  finally
    KpSetEnv('KP_OSCAP_CONTENT', OldContent);
    RemoveTestTree(Dir);
  end;
end;

initialization
  RegisterTest(TTestInstall);
end.
