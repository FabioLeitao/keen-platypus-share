unit testkpharnessinvoke;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, kptesttmp;

type
  TTestHarnessInvoke = class(TTestCase)
  published
    procedure TestFillArgvPrependsSubcommandOnly;
    procedure TestSourcesDoNotHardcodeConcatenatedArgv;
    procedure TestRunCapturePropagatesNonZeroExit;
    procedure TestPathBeatsHomePin;
    procedure TestHarnessCmdBeatsPathZero;
    procedure TestShaPinIsOptIn;
    procedure TestProductionCodeDoesNotPinHarnessPath;
    { Tarefa 5.8 (#469) D5.8-8: zero-only checks key on the harness base name. }
    procedure Test58_HarnessIsZero;
    procedure Test59_HarnessIsZeroIgnoresCase;
  end;

implementation

uses
  BaseUnix, kpharnessinvoke, kpcommon;

function LoadText(const Path: string): string;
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

procedure TTestHarnessInvoke.TestFillArgvPrependsSubcommandOnly;
var
  SL: TStringList;
  OldCmd, OldSub: string;
begin
  OldCmd := GetEnvironmentVariable('KP_HARNESS_CMD');
  OldSub := GetEnvironmentVariable('KP_HARNESS_EXEC_SUBCOMMAND');
  SL := TStringList.Create;
  try
    KpSetEnv('KP_HARNESS_CMD', '');
    KpSetEnv('KP_HARNESS_EXEC_SUBCOMMAND', '');
    FillHarnessArgv(['-f', '/tmp/p.txt'], SL);
    AssertEquals(DefaultHarnessSub, SL[0]);
    AssertEquals('-f', SL[1]);
    AssertEquals('/tmp/p.txt', SL[2]);
    AssertEquals(DefaultHarnessCmd, HarnessCmd);
  finally
    SL.Free;
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    KpSetEnv('KP_HARNESS_EXEC_SUBCOMMAND', OldSub);
  end;
end;

procedure TTestHarnessInvoke.TestSourcesDoNotHardcodeConcatenatedArgv;
var
  Root, Needle: string;
  Paths: array[0..7] of string;
  i: Integer;
  Body: string;
begin
  Needle := 'zero' + ' ' + 'exec';
  Root := ResolveRepoRoot(ParamStr(0));
  Paths[0] := Root + '/fpc/common/kpharnessinvoke.pas';
  Paths[1] := Root + '/fpc/common/kplayera.pas';
  Paths[2] := Root + '/fpc/common/kpstage45.pas';
  Paths[3] := Root + '/fpc/kp-layer-a/kp_layer_a.pas';
  Paths[4] := Root + '/fpc/kp-stage45/kp_stage45.pas';
  Paths[5] := Root + '/bin/kp-layer-a';
  Paths[6] := Root + '/bin/kp-stage45';
  Paths[7] := Root + '/scripts/lib/kp-harness-invoke.sh';
  for i := 0 to High(Paths) do
  begin
    AssertTrue('missing ' + Paths[i], FileExists(Paths[i]));
    Body := LoadText(Paths[i]);
    AssertEquals(Paths[i] + ' must not hardcode concatenated harness argv',
      0, Pos(Needle, Body));
  end;
end;

procedure TTestHarnessInvoke.TestRunCapturePropagatesNonZeroExit;
var
  Combined: string;
  Code: Integer;
  Ok: Boolean;
begin
  Ok := RunCapture('/bin/sh', ['-c', 'printf conflict-line; exit 3'], 0, Combined, Code);
  AssertFalse('RunCapture must surface exit 3, ok=' + BoolToStr(Ok, True) + ' code=' +
    IntToStr(Code), Ok);
  AssertEquals(3, Code);
  AssertTrue(Pos('conflict-line', Combined) > 0);
end;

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

procedure TTestHarnessInvoke.TestPathBeatsHomePin;
var
  Root, BinDir, Patched, OldHome, OldPath, OldCmd, Resolved, Err: string;
  Code: Integer;
begin
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-harness-pin-' + IntToStr(GetProcessID);
  BinDir := Root + '/bin';
  Patched := Root + '/Projects/dev/zero/zero-patched';
  ForceDirectories(BinDir);
  ForceDirectories(ExtractFilePath(Patched));
  WriteExec(IncludeTrailingPathDelimiter(BinDir) + 'zero',
    '#!/bin/sh' + LineEnding + 'echo path-zero' + LineEnding);
  WriteExec(Patched, '#!/bin/sh' + LineEnding + 'echo pinned' + LineEnding);
  OldHome := KpGetenv('HOME');
  OldPath := KpGetenv('PATH');
  OldCmd := GetEnvironmentVariable('KP_HARNESS_CMD');
  try
    KpSetEnv('HOME', Root);
    KpSetEnv('PATH', BinDir);
    KpSetEnv('KP_HARNESS_CMD', '');
    AssertTrue(FileExists(Patched));
    AssertTrue(HarnessExecutable(Resolved, Err, Code));
    AssertEquals(IncludeTrailingPathDelimiter(BinDir) + 'zero', Resolved);
  finally
    KpSetEnv('HOME', OldHome);
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    RemoveTestTree(Root);
  end;
end;

procedure TTestHarnessInvoke.TestHarnessCmdBeatsPathZero;
var
  Root, BinDir, OldPath, OldCmd, Resolved, Err: string;
  Code: Integer;
begin
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-harness-cmd-' + IntToStr(GetProcessID);
  BinDir := Root + '/bin';
  ForceDirectories(BinDir);
  WriteExec(IncludeTrailingPathDelimiter(BinDir) + 'zero',
    '#!/bin/sh' + LineEnding + 'echo path-zero' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(BinDir) + 'custom-harness',
    '#!/bin/sh' + LineEnding + 'echo custom' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldCmd := GetEnvironmentVariable('KP_HARNESS_CMD');
  try
    KpSetEnv('PATH', BinDir);
    KpSetEnv('KP_HARNESS_CMD', 'custom-harness');
    AssertTrue(HarnessExecutable(Resolved, Err, Code));
    AssertEquals(IncludeTrailingPathDelimiter(BinDir) + 'custom-harness', Resolved);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    RemoveTestTree(Root);
  end;
end;

procedure TTestHarnessInvoke.TestShaPinIsOptIn;
var
  Root, Stub, OldCmd, OldPath, OldPin, OldEv, EvPath, Body, Err, Hash: string;
  Code: Integer;
  SL: TStringList;
begin
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-harness-sha-' + IntToStr(GetProcessID);
  ForceDirectories(Root);
  Stub := Root + '/custom-harness';
  EvPath := Root + '/evidence.txt';
  WriteExec(Stub, '#!/bin/sh' + LineEnding + 'echo stub-version' + LineEnding);
  OldCmd := GetEnvironmentVariable('KP_HARNESS_CMD');
  OldPath := KpGetenv('PATH');
  OldPin := GetEnvironmentVariable('KP_HARNESS_SHA256');
  OldEv := GetEnvironmentVariable('KP_HARNESS_EVIDENCE_FILE');
  try
    KpSetEnv('PATH', Root + PathSeparator + OldPath);
    KpSetEnv('KP_HARNESS_CMD', 'custom-harness');
    KpSetEnv('KP_HARNESS_EVIDENCE_FILE', EvPath);
    KpSetEnv('KP_HARNESS_SHA256', '0000000000000000000000000000000000000000000000000000000000000000');
    AssertFalse(RecordHarnessEvidence(Stub, Err));
    AssertTrue(Pos('não confere', Err) > 0);
    Hash := FileSHA256Hex(Stub);
    AssertTrue(Hash <> '');
    KpSetEnv('KP_HARNESS_SHA256', Hash);
    AssertTrue(RecordHarnessEvidence(Stub, Err));
    SL := TStringList.Create;
    try
      SL.LoadFromFile(EvPath);
      Body := SL.Text;
    finally
      SL.Free;
    end;
    AssertTrue(Pos('path=' + Stub, Body) > 0);
    AssertTrue(Pos('version=stub-version', Body) > 0);
    AssertTrue(Pos('sha256=' + LowerCase(Hash), Body) > 0);
    KpSetEnv('KP_HARNESS_SHA256', '');
    AssertTrue(RecordHarnessEvidence(Stub, Err));
  finally
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_SHA256', OldPin);
    KpSetEnv('KP_HARNESS_EVIDENCE_FILE', OldEv);
    RemoveTestTree(Root);
  end;
end;

procedure TTestHarnessInvoke.TestProductionCodeDoesNotPinHarnessPath;
var
  Root: string;
  Needles: array[0..2] of string;
  Dirs: array[0..4] of string;
  Info: TSearchRec;
  i, d: Integer;
  Body, Path: string;
begin
  Needles[0] := 'Projects/dev/' + 'zero';
  Needles[1] := 'ZERO_REVIEW' + '_BIN';
  Needles[2] := '.nvm' + '/';
  Root := ResolveRepoRoot(ParamStr(0));
  AssertTrue('repo root', Root <> '');
  Dirs[0] := Root + '/fpc/common';
  Dirs[1] := Root + '/go';
  Dirs[2] := Root + '/rust';
  Dirs[3] := Root + '/pywrap/src';
  Dirs[4] := Root + '/bin';
  for d := 0 to High(Dirs) do
  begin
    if FindFirst(Dirs[d] + '/*.pas', faAnyFile, Info) = 0 then
    begin
      repeat
        Path := Dirs[d] + '/' + Info.Name;
        Body := LoadText(Path);
        for i := 0 to High(Needles) do
          AssertEquals(Path + ' pins ' + Needles[i], 0, Pos(Needles[i], Body));
      until FindNext(Info) <> 0;
      FindClose(Info);
    end;
  end;
  { Non-Pascal trees: one known file each, plus a recursive walk is the bats guard. }
  Path := Root + '/go/kpacp/conn.go';
  if FileExists(Path) then
  begin
    Body := LoadText(Path);
    for i := 0 to High(Needles) do
      AssertEquals(Path, 0, Pos(Needles[i], Body));
  end;
end;

procedure TTestHarnessInvoke.Test58_HarnessIsZero;
var
  OldCmd: string;
begin
  OldCmd := GetEnvironmentVariable('KP_HARNESS_CMD');
  try
    KpSetEnv('KP_HARNESS_CMD', '');
    AssertTrue('default is zero', HarnessIsZero);
    KpSetEnv('KP_HARNESS_CMD', 'zero');
    AssertTrue(HarnessIsZero);
    KpSetEnv('KP_HARNESS_CMD', '/opt/tools/bin/zero');
    AssertTrue('path to zero', HarnessIsZero);
    KpSetEnv('KP_HARNESS_CMD', 'opencode');
    AssertFalse(HarnessIsZero);
    KpSetEnv('KP_HARNESS_CMD', '/usr/local/bin/zero-fork');
    AssertFalse(HarnessIsZero);
  finally
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
  end;
end;

{ 5.9 item 2 (keen-platypus#471): one "is it the zero?", without regard to case }
procedure TTestHarnessInvoke.Test59_HarnessIsZeroIgnoresCase;
var
  OldCmd: string;
begin
  OldCmd := KpGetenv('KP_HARNESS_CMD');
  try
    KpSetEnv('KP_HARNESS_CMD', '/opt/tools/Zero.exe');
    AssertTrue('Zero.exe', HarnessIsZero);
    KpSetEnv('KP_HARNESS_CMD', 'ZERO');
    AssertTrue('ZERO', HarnessIsZero);
    KpSetEnv('KP_HARNESS_CMD', 'zero.EXE');
    AssertTrue('zero.EXE', HarnessIsZero);
    KpSetEnv('KP_HARNESS_CMD', 'Zero-Fork.exe');
    AssertFalse(HarnessIsZero);
    AssertEquals('zero', HarnessBaseName('/opt/tools/Zero.EXE'));
  finally
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
  end;
end;

initialization
  RegisterTest(TTestHarnessInvoke);
end.
