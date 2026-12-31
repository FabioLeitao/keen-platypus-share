unit testkpharnessacp;

{$mode objfpc}{$H+}

{ keen-platypus#548 (follow-up of 5.53): TAcpHelper.Call writes the request to the stdin of kp-acp from the
  main thread. A helper that closed its stdin makes that write raise SIGPIPE, and the default action kills
  the whole process (exit 141) with no report. The stub closes its stdin BEFORE it answers hello, and stays
  alive until the test lets it go, so FProc.Running is true and the next write always finds a closed pipe:
  no race and no luck. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry
{$IFDEF UNIX}
  , BaseUnix
{$ENDIF};

type
  TTestHarnessAcpSigPipe = class(TTestCase)
{$IFDEF UNIX}
  private
    FDir: string;
    FSavedAct: SigActionRec;
    FSavedMask: TSigSet;
    function StubPath: string;
    procedure ReleaseStub;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
{$ENDIF}
  published
    procedure TestCallToAClosedStdinIsAnErrorNotADeath;
    procedure TestCallLeavesTheSignalStateAsItWas;
    procedure TestGuardLeavesAlonePendingOfACallerThatBlocks;
  end;

implementation

{$IFDEF UNIX}
uses
  fpjson, kpcommon, kptesttmp, kpharnessacp, kpsigpipe;

function TTestHarnessAcpSigPipe.StubPath: string;
begin
  Result := FDir + '/kp-acp-stub';
end;

procedure TTestHarnessAcpSigPipe.ReleaseStub;
var
  H: THandle;
begin
  H := FileCreate(FDir + '/go');
  if H <> THandle(-1) then
    FileClose(H);
end;

procedure TTestHarnessAcpSigPipe.SetUp;
var
  Act: SigActionRec;
  Pipe: TSigSet;
  SL: TStringList;
begin
  inherited SetUp;
  { the precondition is the default SIGPIPE action, not blocked: a CI runner may start the process otherwise }
  FillChar(Act, SizeOf(Act), 0);
  Act.sa_handler := SigActionHandler(SIG_DFL);
  AssertEquals(0, FpSigAction(SIGPIPE, @Act, @FSavedAct));
  FpSigEmptySet(Pipe);
  FpSigAddSet(Pipe, SIGPIPE);
  AssertEquals(0, FpSigProcMask(SIG_UNBLOCK, @Pipe, @FSavedMask));
  FDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-acp-sigpipe-' + IntToStr(GetProcessID);
  ForceDirectories(FDir);
  SL := TStringList.Create;
  try
    SL.Add('#!/usr/bin/env python3');
    SL.Add('import os, sys, time');
    SL.Add('sys.stdin.readline()');
    { TProcess leaves the original descriptor of the pipe open in the child besides 0: both have to go }
    SL.Add('os.close(0)');
    SL.Add('os.closerange(3, 1024)');
    SL.Add('os.write(1, b''{"id":1,"ok":true,"agent":["stub"]}\n'')');
    { bounded: 20 s at most, if the test dies before it lets the stub go }
    SL.Add('end = time.monotonic() + 20');
    SL.Add('while not os.path.exists("' + FDir + '/go") and time.monotonic() < end:');
    SL.Add('    time.sleep(0.02)');
    SL.SaveToFile(StubPath);
  finally
    SL.Free;
  end;
  FpChmod(StubPath, &755);
end;

procedure TTestHarnessAcpSigPipe.TearDown;
begin
  FpSigProcMask(SIG_SETMASK, @FSavedMask, nil);
  FpSigAction(SIGPIPE, @FSavedAct, nil);
  RemoveTestTree(FDir);
  inherited TearDown;
end;
{$ENDIF}

procedure TTestHarnessAcpSigPipe.TestCallToAClosedStdinIsAnErrorNotADeath;
{$IFDEF UNIX}
var
  H: TAcpHelper;
  Req, Resp: TJSONObject;
  Err: string;
begin
  Err := '';
  H := TAcpHelper.Create;
  try
    AssertTrue('hello: ' + Err, H.Start(StubPath, Err));
    Req := TJSONObject.Create;
    Req.Add('op', 'session');
    { without the fix the runner dies here with SIGPIPE (141) and no assertion runs }
    AssertFalse(H.Call(Req, 5000, Resp, Err));
    AssertTrue('no response object', Resp = nil);
    AssertEquals('the write error: ' + Err, 1, Pos('kp-acp: falha ao escrever', Err));
  finally
    ReleaseStub;
    H.Free;
  end;
end;
{$ELSE}
begin
end;
{$ENDIF}

procedure TTestHarnessAcpSigPipe.TestCallLeavesTheSignalStateAsItWas;
{$IFDEF UNIX}
var
  H: TAcpHelper;
  Req, Resp: TJSONObject;
  Err, Combined: string;
  Mask: TSigSet;
  Act: SigActionRec;
  Code: Integer;
begin
  Err := '';
  H := TAcpHelper.Create;
  try
    AssertTrue('hello: ' + Err, H.Start(StubPath, Err));
    Req := TJSONObject.Create;
    Req.Add('op', 'session');
    AssertFalse(H.Call(Req, 5000, Resp, Err));
    AssertEquals(0, FpSigProcMask(SIG_BLOCK, nil, @Mask));
    AssertEquals('SIGPIPE not blocked after the call', 0, FpSigIsMember(Mask, SIGPIPE));
    AssertEquals(0, FpSigAction(SIGPIPE, nil, @Act));
    AssertTrue('SIGPIPE keeps SIG_DFL', Act.sa_handler = SigActionHandler(SIG_DFL));
    { a child started afterwards gets the default action, not a blocked signal }
    RunCapture('/bin/sh', ['-c', 'echo started; kill -PIPE $$; echo survived'], 5000, Combined, Code);
    AssertEquals('the child ran: ' + Combined, 1, Pos('started', Combined));
    AssertEquals('the child died by SIGPIPE: ' + Combined, 0, Pos('survived', Combined));
  finally
    ReleaseStub;
    H.Free;
  end;
end;
{$ELSE}
begin
end;
{$ENDIF}

procedure TTestHarnessAcpSigPipe.TestGuardLeavesAlonePendingOfACallerThatBlocks;
{$IFDEF UNIX}
var
  G: TKpSigPipeGuard;
  Pipe, Mask: TSigSet;
  T: TTimeSpec;
begin
  { a caller that blocked SIGPIPE itself and has one pending gets both back }
  FpSigEmptySet(Pipe);
  FpSigAddSet(Pipe, SIGPIPE);
  AssertEquals(0, FpSigProcMask(SIG_BLOCK, @Pipe, nil));
  FpKill(FpGetPid, SIGPIPE);
  KpSigPipeGuardBegin(G);
  KpSigPipeGuardEnd(G);
  AssertEquals(0, FpSigProcMask(SIG_BLOCK, nil, @Mask));
  AssertEquals('still blocked', 1, FpSigIsMember(Mask, SIGPIPE));
  { still pending; taken here, or TearDown would unblock it and end the runner }
  T.tv_sec := 0;
  T.tv_nsec := 0;
  AssertEquals(SIGPIPE, FpSigTimedWait(Pipe, nil, @T));
end;
{$ELSE}
begin
end;
{$ENDIF}

initialization
  RegisterTest(TTestHarnessAcpSigPipe);
end.
