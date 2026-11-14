program zero_review;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils, kpbuildstamp;

{ The tmux single-prompt session is retired (keen-platypus#390). }

begin
  KpHaltIfBuildStampRequested;
  if (ParamCount >= 1) and ((ParamStr(1) = '--help') or (ParamStr(1) = '-h')) then
  begin
    Write('zero-review foi aposentado. A revisão é só faseada: kp-review-phased --pr ou --base.' +
      LineEnding);
    Halt(0);
  end;
  Write(StdErr, 'zero-review: revisão de prompt único foi aposentada; use kp-review-phased --pr ou --base' +
    LineEnding);
  Halt(2);
end.
