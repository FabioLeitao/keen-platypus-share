unit testkppassiverecon;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, kptesttmp;

type
  TTestPassiveRecon = class(TTestCase)
  published
    procedure TestHelp;
    procedure TestMissingIfaceUsage;
    procedure TestUnsafeIfaceRejected;
    procedure TestFillArgvIsFieldsNotJson;
    procedure TestStubPacketsOk;
    procedure TestZeroPacketsLoudFail;
    procedure TestMissingTsharkLoudFail;
  end;

implementation

uses
  BaseUnix, kppassiverecon, kpcommon;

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

procedure TTestPassiveRecon.TestHelp;
var
  Opt: TPassiveOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  Opt := ParsePassiveArgs(['--help']);
  AssertTrue(RunPassiveRecon(Opt, OutT, ErrT, Code));
  AssertEquals(0, Code);
  AssertTrue(Pos('uso: kp-passive-recon', OutT) > 0);
  AssertTrue(Pos('-T json', OutT) > 0);
end;

procedure TTestPassiveRecon.TestMissingIfaceUsage;
var
  Opt: TPassiveOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  Opt := ParsePassiveArgs([]);
  AssertFalse(RunPassiveRecon(Opt, OutT, ErrT, Code));
  AssertEquals(ExitPassiveUsage, Code);
end;

procedure TTestPassiveRecon.TestUnsafeIfaceRejected;
var
  Opt: TPassiveOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  AssertFalse(IsCaptureIfaceSafe('lo;id'));
  AssertFalse(IsCaptureIfaceSafe('eth0$(x)'));
  AssertTrue(IsCaptureIfaceSafe('lo'));
  AssertTrue(IsCaptureIfaceSafe('enp0s3'));
  Opt := ParsePassiveArgs(['lo;rm']);
  AssertFalse(RunPassiveRecon(Opt, OutT, ErrT, Code));
  AssertEquals(ExitPassiveUsage, Code);
  AssertTrue(Pos('iface inválida', ErrT) > 0);
end;

procedure TTestPassiveRecon.TestFillArgvIsFieldsNotJson;
var
  Args: TStringList;
  i: Integer;
begin
  Args := TStringList.Create;
  try
    FillTsharkArgv('lo', 3, Args);
    AssertTrue(Args.IndexOf('fields') >= 0);
    AssertTrue(Args.IndexOf('json') < 0);
    AssertEquals('-i', Args[0]);
    AssertEquals('lo', Args[1]);
    AssertEquals('-c', Args[2]);
    AssertEquals('3', Args[3]);
    AssertEquals('-T', Args[4]);
    AssertEquals('fields', Args[5]);
    AssertTrue(Args.IndexOf('frame.number') >= 0);
    AssertTrue(Args.IndexOf('ip.src') >= 0);
    for i := 0 to Args.Count - 1 do
      AssertFalse(Pos(';', Args[i]) > 0);
  finally
    Args.Free;
  end;
end;

procedure TTestPassiveRecon.TestStubPacketsOk;
var
  StubDir, Log, OldPath, OldBin: string;
  Opt: TPassiveOptions;
  OutT, ErrT, Logged: string;
  Code: Integer;
  SL: TStringList;
begin
  StubDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-pr-ok-' + IntToStr(GetProcessID);
  ForceDirectories(StubDir);
  Log := IncludeTrailingPathDelimiter(StubDir) + 'argv.log';
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'tshark',
    '#!/bin/sh' + LineEnding +
    'printf ''%s\n'' "$@" >"' + Log + '"' + LineEnding +
    'printf ''1\teth:ethertype:ip:udp:dns\t127.0.0.1\t127.0.0.1\n''' + LineEnding +
    'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldBin := GetEnvironmentVariable('KP_TSHARK_BIN');
  try
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    KpSetEnv('KP_TSHARK_BIN', '');
    Opt := ParsePassiveArgs(['lo', '3']);
    AssertTrue(RunPassiveRecon(Opt, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('127.0.0.1', OutT) > 0);
    SL := TStringList.Create;
    try
      SL.LoadFromFile(Log);
      Logged := SL.Text;
    finally
      SL.Free;
    end;
    AssertTrue(Pos('-T', Logged) > 0);
    AssertTrue(Pos('fields', Logged) > 0);
    AssertTrue(Pos('json', Logged) = 0);
    AssertTrue(Pos('lo', Logged) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_TSHARK_BIN', OldBin);
    RemoveTestTree(StubDir);
  end;
end;

procedure TTestPassiveRecon.TestZeroPacketsLoudFail;
var
  StubDir, OldPath: string;
  Opt: TPassiveOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  StubDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-pr-z-' + IntToStr(GetProcessID);
  ForceDirectories(StubDir);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'tshark',
    '#!/bin/sh' + LineEnding +
    'echo "Capturing on lo"' + LineEnding +
    'echo "0 packets captured"' + LineEnding +
    'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  try
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    KpSetEnv('KP_TSHARK_BIN', '');
    Opt := ParsePassiveArgs(['lo', '3']);
    AssertFalse(RunPassiveRecon(Opt, OutT, ErrT, Code));
    AssertEquals(ExitPassiveFail, Code);
    AssertTrue(Pos('0 packets captured', ErrT) > 0);
    AssertTrue(Pos('TROUBLESHOOTING.md', ErrT) > 0);
    AssertTrue(Pos('wireshark', LowerCase(ErrT)) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    RemoveTestTree(StubDir);
  end;
end;

procedure TTestPassiveRecon.TestMissingTsharkLoudFail;
var
  StubDir, OldPath, OldBin: string;
  Opt: TPassiveOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  StubDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-pr-m-' + IntToStr(GetProcessID);
  ForceDirectories(StubDir);
  OldPath := KpGetenv('PATH');
  OldBin := GetEnvironmentVariable('KP_TSHARK_BIN');
  try
    KpSetEnv('PATH', StubDir);
    KpSetEnv('KP_TSHARK_BIN', '');
    Opt := ParsePassiveArgs(['lo']);
    AssertFalse(RunPassiveRecon(Opt, OutT, ErrT, Code));
    AssertEquals(ExitPassiveFail, Code);
    AssertTrue(Pos('tshark não encontrado', ErrT) > 0);
    AssertTrue(Pos('TROUBLESHOOTING.md', ErrT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_TSHARK_BIN', OldBin);
    RemoveTestTree(StubDir);
  end;
end;

initialization
  RegisterTest(TTestPassiveRecon);
end.
