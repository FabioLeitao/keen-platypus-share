unit testkplayera;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, kptesttmp;

type
  TTestLayerA = class(TTestCase)
  published
    procedure TestNoFlagSkipsHarness;
    procedure TestDryRunDoesNotInvoke;
    procedure TestShapeCheckFail;
    procedure TestHarnessAnswerPass;
    procedure TestShapeOKHelper;
    procedure TestSplitOpaqueArgv;
    procedure TestExtraArgsPassthrough;
    procedure TestExtraArgsWinOverDefaultMode;
    procedure TestWorkDirIsMode0700;
  end;

implementation

uses
  BaseUnix, kplayera, kpcommon;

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

procedure TTestLayerA.TestShapeOKHelper;
begin
  AssertFalse(ShapeOK('short'));
  AssertTrue(ShapeOK('Layer A stub: cited lines do not prove exploitability'));
end;

procedure TTestLayerA.TestNoFlagSkipsHarness;
var
  OutT, ErrT, Log, StubDir, OldPath, OldCmd: string;
  Code: Integer;
begin
  StubDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-la-skip-' + IntToStr(GetProcessID);
  ForceDirectories(StubDir);
  Log := IncludeTrailingPathDelimiter(StubDir) + 'h.log';
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'fake-h',
    '#!/bin/sh' + LineEnding + 'echo invoked >>"' + Log + '"' + LineEnding + 'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldCmd := GetEnvironmentVariable('KP_HARNESS_CMD');
  try
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    KpSetEnv('KP_HARNESS_CMD', IncludeTrailingPathDelimiter(StubDir) + 'fake-h');
    AssertTrue(RunLayerAFromJson(
      '{"tool":"kp-layer-c","findings":[{"finding_id":"KP-002","status":"pass","reason_codes":[],"finding":{}}]}',
      '', '', False, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('nenhum finding flagado', OutT) > 0);
    AssertFalse(FileExists(Log));
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    RemoveTestTree(StubDir);
  end;
end;

procedure TTestLayerA.TestDryRunDoesNotInvoke;
var
  OutT, ErrT, Log, StubDir, OldPath, OldCmd: string;
  Code: Integer;
begin
  StubDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-la-dry-' + IntToStr(GetProcessID);
  ForceDirectories(StubDir);
  Log := IncludeTrailingPathDelimiter(StubDir) + 'h.log';
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'fake-h',
    '#!/bin/sh' + LineEnding + 'echo invoked >>"' + Log + '"' + LineEnding + 'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldCmd := GetEnvironmentVariable('KP_HARNESS_CMD');
  try
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    KpSetEnv('KP_HARNESS_CMD', IncludeTrailingPathDelimiter(StubDir) + 'fake-h');
    AssertTrue(RunLayerAFromJson(
      '{"findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001","message":"x"}}]}',
      '', '', True, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('dry-run harness', OutT) > 0);
    AssertTrue(Pos('fake-h', OutT) > 0);
    AssertFalse(FileExists(Log));
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    RemoveTestTree(StubDir);
  end;
end;

procedure TTestLayerA.TestShapeCheckFail;
var
  OutT, ErrT, StubDir, OldPath, OldCmd: string;
  Code: Integer;
begin
  StubDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-la-shape-' + IntToStr(GetProcessID);
  ForceDirectories(StubDir);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'silent',
    '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldCmd := GetEnvironmentVariable('KP_HARNESS_CMD');
  try
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    KpSetEnv('KP_HARNESS_CMD', IncludeTrailingPathDelimiter(StubDir) + 'silent');
    AssertFalse(RunLayerAFromJson(
      '{"findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001"}}]}',
      '', '', False, OutT, ErrT, Code));
    AssertEquals(ExitLayerAShape, Code);
    AssertTrue(Pos('SHAPE_FAIL', ErrT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    RemoveTestTree(StubDir);
  end;
end;

procedure TTestLayerA.TestHarnessAnswerPass;
var
  OutT, ErrT, StubDir, OldPath, OldCmd: string;
  Code: Integer;
begin
  StubDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-la-ok-' + IntToStr(GetProcessID);
  ForceDirectories(StubDir);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'fake-h',
    '#!/bin/sh' + LineEnding +
    'printf ''%s\n'' "Layer A stub: cited lines do not prove exploitability; FP if banner is a honeypot."' +
    LineEnding + 'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldCmd := GetEnvironmentVariable('KP_HARNESS_CMD');
  try
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    KpSetEnv('KP_HARNESS_CMD', IncludeTrailingPathDelimiter(StubDir) + 'fake-h');
    AssertTrue(RunLayerAFromJson(
      '{"findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001","message":"x"}}]}',
      '', '', False, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('honeypot', OutT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    RemoveTestTree(StubDir);
  end;
end;

procedure TTestLayerA.TestSplitOpaqueArgv;
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    SplitOpaqueArgv('  --route lab-free' + #9 + '--mode explicit  ', SL);
    AssertEquals(4, SL.Count);
    AssertEquals('--route', SL[0]);
    AssertEquals('lab-free', SL[1]);
    AssertEquals('--mode', SL[2]);
    AssertEquals('explicit', SL[3]);
    SplitOpaqueArgv('', SL);
    AssertEquals(0, SL.Count);
  finally
    SL.Free;
  end;
end;

procedure TTestLayerA.TestExtraArgsPassthrough;
var
  OutT, ErrT, Log, StubDir, OldPath, OldCmd, OldExtra, Logged: string;
  Code: Integer;
  SL: TStringList;
begin
  StubDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-la-extra-' + IntToStr(GetProcessID);
  ForceDirectories(StubDir);
  Log := IncludeTrailingPathDelimiter(StubDir) + 'argv.log';
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'fake-h',
    '#!/bin/sh' + LineEnding +
    'printf ''%s\n'' "$*" >"' + Log + '"' + LineEnding +
    'printf ''%s\n'' "Layer A stub: cited lines do not prove exploitability; FP if banner is a honeypot."' +
    LineEnding + 'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldCmd := GetEnvironmentVariable('KP_HARNESS_CMD');
  OldExtra := GetEnvironmentVariable('KP_LAYER_A_HARNESS_EXTRA_ARGS');
  try
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    KpSetEnv('KP_HARNESS_CMD', IncludeTrailingPathDelimiter(StubDir) + 'fake-h');
    KpSetEnv('KP_LAYER_A_HARNESS_EXTRA_ARGS', '--route lab-free --mode explicit');
    AssertTrue(RunLayerAFromJson(
      '{"findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001","message":"x"}}]}',
      '', 'lab-model', False, OutT, ErrT, Code));
    AssertEquals(0, Code);
    SL := TStringList.Create;
    try
      SL.LoadFromFile(Log);
      Logged := SL.Text;
    finally
      SL.Free;
    end;
    AssertTrue('expected -m before opaque extra, got: ' + Logged,
      Pos('-m lab-model --route lab-free --mode explicit', Logged) > 0);
    AssertTrue(Pos('honeypot', OutT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    KpSetEnv('KP_LAYER_A_HARNESS_EXTRA_ARGS', OldExtra);
    RemoveTestTree(StubDir);
  end;
end;

procedure TTestLayerA.TestExtraArgsWinOverDefaultMode;
var
  OutT, ErrT, StubDir, OldPath, OldCmd, OldExtra, Log, Logged: string;
  Code: Integer;
  Body: string;
  SL: TStringList;
  Ok: Boolean;
begin
  StubDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-la-win-' + IntToStr(GetProcessID);
  ForceDirectories(StubDir);
  Log := IncludeTrailingPathDelimiter(StubDir) + 'argv.log';
  Body :=
    '#!/bin/sh' + LineEnding +
    'printf ''%s\n'' "$*" >>"' + Log + '"' + LineEnding +
    'mode=fast' + LineEnding +
    'prev=' + LineEnding +
    'for a in "$@"; do' + LineEnding +
    '  if [ "$prev" = "--mode" ]; then mode=$a; fi' + LineEnding +
    '  prev=$a' + LineEnding +
    'done' + LineEnding +
    'if [ "$mode" = "fast" ]; then' + LineEnding +
    '  printf ''%s\n'' "default-mode-conflict: harness preferred model, not the Extra argv"' + LineEnding +
    '  exit 3' + LineEnding +
    'fi' + LineEnding +
    'printf ''%s\n'' "Layer A stub: extra-args won mode=$mode; cited lines do not prove exploitability; FP if banner is a honeypot."' + LineEnding +
    'exit 0' + LineEnding;
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'fake-h', Body);
  OldPath := KpGetenv('PATH');
  OldCmd := GetEnvironmentVariable('KP_HARNESS_CMD');
  OldExtra := KpGetenv('KP_LAYER_A_HARNESS_EXTRA_ARGS');
  try
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    KpSetEnv('KP_HARNESS_CMD', IncludeTrailingPathDelimiter(StubDir) + 'fake-h');
    KpSetEnv('KP_LAYER_A_HARNESS_EXTRA_ARGS', '');
    Ok := RunLayerAFromJson(
      '{"findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001","message":"x"}}]}',
      '', 'lab-model', False, OutT, ErrT, Code);
    AssertFalse('without extra args harness default --mode must fail, ok=' + BoolToStr(Ok, True) +
      ' code=' + IntToStr(Code) + ' out=' + OutT + ' err=' + ErrT, Ok);
    AssertEquals(ExitLayerAFail, Code);
    AssertTrue(Pos('default-mode-conflict', ErrT + OutT) > 0);
    KpSetEnv('KP_LAYER_A_HARNESS_EXTRA_ARGS', '--mode explicit');
    AssertTrue('with extra --mode explicit layer-a must succeed, err=' + ErrT + ' out=' + OutT,
      RunLayerAFromJson(
      '{"findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001","message":"x"}}]}',
      '', 'lab-model', False, OutT, ErrT, Code));
    AssertEquals(0, Code);
    SL := TStringList.Create;
    try
      if FileExists(Log) then
        SL.LoadFromFile(Log);
      Logged := SL.Text;
    finally
      SL.Free;
    end;
    AssertTrue('second invoke argv must contain --mode explicit, argv log=' + Logged,
      Pos('--mode explicit', Logged) > 0);
    AssertTrue('extra args must win over harness default --mode, got: ' + OutT + ' argv=' + Logged,
      Pos('extra-args won mode=explicit', OutT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    KpSetEnv('KP_LAYER_A_HARNESS_EXTRA_ARGS', OldExtra);
    RemoveTestTree(StubDir);
  end;
end;

procedure TTestLayerA.TestWorkDirIsMode0700;
var
  OutT, ErrT, StubDir, Report, OldPath, OldCmd, Body, Predictable, PromptPath, Parent: string;
  Code: Integer;
  SL: TStringList;
begin
  StubDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-la-mode-' + IntToStr(GetProcessID);
  ForceDirectories(StubDir);
  Report := IncludeTrailingPathDelimiter(StubDir) + 'report.txt';
  Body := '#!/bin/sh' + LineEnding +
    'if [ "$1" = "--version" ]; then echo zero stub; exit 0; fi' + LineEnding +
    'path=""; i=1' + LineEnding +
    'while [ "$i" -le "$#" ]; do' + LineEnding +
    '  eval "a=\${$i}"' + LineEnding +
    '  if [ "$a" = "-f" ]; then j=$((i+1)); eval "path=\${$j}"; break; fi' + LineEnding +
    '  i=$((i+1))' + LineEnding +
    'done' + LineEnding +
    'parent=$(dirname "$path")' + LineEnding +
    'mode=$(stat -c %a "$parent")' + LineEnding +
    'printf "path=%s\nmode=%s\n" "$path" "$mode" > "' + Report + '"' + LineEnding +
    'printf "%s\n" "Layer A stub: cited lines do not prove exploitability; FP if banner is a honeypot."' +
    LineEnding + 'exit 0' + LineEnding;
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'fake-h', Body);
  OldPath := KpGetenv('PATH');
  OldCmd := GetEnvironmentVariable('KP_HARNESS_CMD');
  Predictable := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-layer-a-' + IntToStr(GetProcessID);
  try
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    KpSetEnv('KP_HARNESS_CMD', IncludeTrailingPathDelimiter(StubDir) + 'fake-h');
    AssertTrue(RunLayerAFromJson(
      '{"findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001","message":"x"}}]}',
      '', '', False, OutT, ErrT, Code));
    AssertEquals(0, Code);
    SL := TStringList.Create;
    try
      SL.LoadFromFile(Report);
      PromptPath := SL.Values['path'];
      Parent := ExcludeTrailingPathDelimiter(ExtractFilePath(PromptPath));
      AssertEquals('700', SL.Values['mode']);
      AssertEquals(0, Pos('kp-layer-a-', PromptPath));
      AssertFalse(DirectoryExists(Parent));
    finally
      SL.Free;
    end;
    AssertFalse(DirectoryExists(Predictable));
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldCmd);
    RemoveTestTree(StubDir);
  end;
end;

initialization
  RegisterTest(TTestLayerA);
end.
