program run_fpc_tests;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes, SysUtils, fpcunit, testregistry, consoletestrunner,
  testkpharness, testkpzreview, testkphealth, testkpdoctor, testkpinference, testkpharnessinvoke, testkpcommon,
  testkplayera,
  testkpstage45, testkpinstall, testkppassiverecon, testdeeplynxsage, testkpreview, testkpreviewtier0,
  testkpreconexport, testkpcodereview, testkpphasedreportcomment, testkpvalidate, testkpreviewphased,
  testkpsecuretemp, testkpbuildstamp, testkpphasedlog, testkptier0state, testkpphasedstage1, testkpphasedstage1pool,
  testkpphasedbinary, testkpphasedcallcap, testkpcodereviewset, testkpphasedstage1set,   testkpphasedredaction,
  testkpphasedsyntaxcheck, testkpphasedladderstep, testkpphasedbatch, testkpphasedstage2job, testkpphasedstage2coord,
  testkpphasedstage3coord,
  testkpphasedapply,
  testkpphasedmatrix545, testkpphasedllmpool, testkpphasedprobe545, testkpphasedoutcap545, testkpphasedsyntaxclaim545,
  testkpphasedrunstatus545, testkpgitleaksbare, testkpstdinpump, testkpharnessacp, testkpphasedspend, testkpphasedprissue,
  kpcommon;

type
  TKpTestRunner = class(TTestRunner)
  end;

var
  Application: TKpTestRunner;
begin
  { 5.24/5.25 (docs/desenho/5.24.md, 5.25.md): the tier-1 probe, the breaker (N high) and the
    autodiagnosis history stay off for the whole suite, as in tests/bats/test_helper.bash; only the
    tests of those tasks turn on what they need. The history never touches the runner's real state. }
  KpSetEnv('KP_REVIEW_PHASED_PROBE', '0');
  KpSetEnv('KP_REVIEW_PHASED_BREAKER_N', '100');
  KpSetEnv('KP_REVIEW_PHASED_HISTORY', 'off');
  DefaultRunAllTests := True;
  Application := TKpTestRunner.Create(nil);
  Application.Initialize;
  Application.Title := 'keen-platypus FPC rewrite tests';
  Application.Run;
  Application.Free;
end.
