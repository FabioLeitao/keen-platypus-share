unit testkpstdinpump;

{$mode objfpc}{$H+}

{ 5.53 (keen-platypus#548): RunCapture* feeds the child's stdin from a pump thread. A child that
  exits without reading it closes the pipe, the pump's next write raises SIGPIPE and the default
  action kills the whole runner (exit 141), skipping every finally (kp-remora-to-<pid> left in
  TMPDIR). A body larger than the pipe buffer makes it deterministic: the pump blocks on the full
  pipe until the child exits. Own unit: testkpreviewtier0.pas and kpcommon.pas are at their
  ADR-0023 ceilings. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestKpStdinPump = class(TTestCase)
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestD553ChildIgnoringStdinDoesNotKillTheRunner;
    procedure TestD553StreamsChildIgnoringStdinDoesNotKillTheRunner;
    procedure TestD553MainThreadKeepsDefaultSigPipe;
  end;

implementation

uses
  kpcommon
{$IFDEF UNIX}
  , BaseUnix
{$ENDIF};

const
  { Well above any pipe buffer (64 KiB default, 1 MiB pipe-max-size). }
  BigBody = 4 * 1024 * 1024;

var
  { SIGPIPE disposition of the process before the test, restored in TearDown. }
  SavedSigPipe: SigActionRec;

procedure TTestKpStdinPump.SetUp;
{$IFDEF UNIX}
var
  Act: SigActionRec;
{$ENDIF}
begin
  inherited SetUp;
{$IFDEF UNIX}
  { The D553 tests need the default SIGPIPE action as their precondition: a CI runner may start
    the process with SIGPIPE ignored, and then the child's closed pipe would not kill anything
    even without the fix. The disposition is set here and restored in TearDown. }
  AssertEquals(0, FpSigAction(SIGPIPE, nil, @SavedSigPipe));
  FillChar(Act, SizeOf(Act), 0);
  Act.sa_handler := SigActionHandler(SIG_DFL);
  AssertEquals(0, FpSigAction(SIGPIPE, @Act, nil));
{$ENDIF}
end;

procedure TTestKpStdinPump.TearDown;
begin
{$IFDEF UNIX}
  FpSigAction(SIGPIPE, @SavedSigPipe, nil);
{$ENDIF}
  inherited TearDown;
end;

procedure TTestKpStdinPump.TestD553ChildIgnoringStdinDoesNotKillTheRunner;
{$IFDEF UNIX}
var
  Combined: string;
  Code: Integer;
begin
  { Without the fix the runner dies here with SIGPIPE (141) and no assertion runs. }
  AssertFalse(RunCaptureExDir('/bin/sh', ['-c', 'echo nope; exit 3'], 20000,
    StringOfChar('x', BigBody), '', Combined, Code));
  AssertEquals('child exit code', 3, Code);
  AssertTrue('child output kept: ' + Combined, Pos('nope', Combined) > 0);
end;
{$ELSE}
begin
end;
{$ENDIF}

procedure TTestKpStdinPump.TestD553StreamsChildIgnoringStdinDoesNotKillTheRunner;
{$IFDEF UNIX}
var
  StdOut, StdErr: string;
  Code: Integer;
begin
  AssertFalse(RunCaptureStreamsEx('/bin/sh', ['-c', 'echo nope; exit 4'], 20000,
    StringOfChar('x', BigBody), '', StdOut, StdErr, Code));
  AssertEquals('child exit code', 4, Code);
  AssertTrue('child stdout kept: ' + StdOut, Pos('nope', StdOut) > 0);
end;
{$ELSE}
begin
end;
{$ENDIF}

procedure TTestKpStdinPump.TestD553MainThreadKeepsDefaultSigPipe;
{$IFDEF UNIX}
var
  Combined: string;
  Code: Integer;
  Mask: TSigSet;
  Act: SigActionRec;
begin
  { The fix stays inside the pump thread: a kp CLI whose stdout is closed still ends quietly by
    SIGPIPE, and children do not inherit an ignored SIGPIPE. SetUp puts SIG_DFL in place. }
  RunCaptureExDir('/bin/sh', ['-c', 'exit 0'], 20000, StringOfChar('x', BigBody), '', Combined, Code);
  AssertEquals(0, FpSigProcMask(SIG_BLOCK, nil, @Mask));
  AssertEquals('SIGPIPE not blocked in the main thread', 0, FpSigIsMember(Mask, SIGPIPE));
  AssertEquals(0, FpSigAction(SIGPIPE, nil, @Act));
  AssertTrue('SIGPIPE keeps SIG_DFL', Act.sa_handler = SigActionHandler(SIG_DFL));
end;
{$ELSE}
begin
end;
{$ENDIF}

initialization
  RegisterTest(TTestKpStdinPump);
end.
