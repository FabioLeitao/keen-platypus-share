unit kpsigpipe;

{$mode objfpc}{$H+}

{ 5.53 (keen-platypus#548): a thread that writes to a child's stdin must not die with the process
  when the child closes the pipe. Linux delivers that SIGPIPE to the writing thread, and the
  default action ends the whole process (exit 141), skipping every finally. Blocking SIGPIPE in
  that thread only turns the write into an EPIPE error the caller already handles. The process
  disposition stays SIG_DFL, so a kp CLI with a closed stdout still ends quietly and children do
  not inherit an ignored SIGPIPE. }

interface

{$IFDEF UNIX}
uses
  BaseUnix;
{$ENDIF}

type
  { the signal mask of the calling thread before KpSigPipeGuardBegin }
  TKpSigPipeGuard = record
{$IFDEF UNIX}
    OldMask: TSigSet;
{$ENDIF}
  end;

{ Blocks SIGPIPE for the calling thread only (rt_sigprocmask is per-thread on Linux). Call it
  first thing in the thread's Execute. No-op outside Unix. }
procedure KpBlockSigPipeInThisThread;

{ Around one write from a thread that goes on to start children, the main thread above all: a blocked mask
  is inherited through exec, so it cannot stay. Begin blocks SIGPIPE; End takes the SIGPIPE that the write
  left pending and only then puts the old mask back. A caller that had blocked SIGPIPE itself owns what is
  pending, and End leaves it alone. No-op outside Unix. }
procedure KpSigPipeGuardBegin(out G: TKpSigPipeGuard);
procedure KpSigPipeGuardEnd(const G: TKpSigPipeGuard);

implementation

procedure KpBlockSigPipeInThisThread;
{$IFDEF UNIX}
var
  Mask: TSigSet;
begin
  FpSigEmptySet(Mask);
  FpSigAddSet(Mask, SIGPIPE);
  FpSigProcMask(SIG_BLOCK, @Mask, nil);
end;
{$ELSE}
begin
end;
{$ENDIF}

procedure KpSigPipeGuardBegin(out G: TKpSigPipeGuard);
{$IFDEF UNIX}
var
  Mask: TSigSet;
begin
  FpSigEmptySet(Mask);
  FpSigAddSet(Mask, SIGPIPE);
  FpSigProcMask(SIG_BLOCK, @Mask, @G.OldMask);
end;
{$ELSE}
begin
end;
{$ENDIF}

{$IFDEF UNIX}
{$IFNDEF LINUX}
{ The RTL has FpSigTimedWait on Linux only: elsewhere the pending signal goes to a handler that does
  nothing, and the action is put back. }
procedure DiscardSignal(Sig: cint); cdecl;
begin
end;
{$ENDIF}

procedure TakePendingSigPipe;
var
  Mask: TSigSet;
{$IFDEF LINUX}
  NoWait: TTimeSpec;
{$ELSE}
  Act, OldAct: SigActionRec;
{$ENDIF}
begin
  FpSigEmptySet(Mask);
  FpSigAddSet(Mask, SIGPIPE);
{$IFDEF LINUX}
  NoWait.tv_sec := 0;
  NoWait.tv_nsec := 0;
  while (FpSigTimedWait(Mask, nil, @NoWait) = -1) and (fpgeterrno = ESysEINTR) do
    ;
{$ELSE}
  FillChar(Act, SizeOf(Act), 0);
  Act.sa_handler := SigActionHandler(@DiscardSignal);
  FpSigAction(SIGPIPE, @Act, @OldAct);
  FpSigProcMask(SIG_UNBLOCK, @Mask, nil);
  FpSigProcMask(SIG_BLOCK, @Mask, nil);
  FpSigAction(SIGPIPE, @OldAct, nil);
{$ENDIF}
end;
{$ENDIF}

procedure KpSigPipeGuardEnd(const G: TKpSigPipeGuard);
begin
{$IFDEF UNIX}
  { the mask decides, not FpSigPending: in the FPC 3.2.2 RTL that call fails on Linux x86-64 (-1) }
  if FpSigIsMember(G.OldMask, SIGPIPE) = 0 then
    TakePendingSigPipe;
  FpSigProcMask(SIG_SETMASK, @G.OldMask, nil);
{$ENDIF}
end;

end.
