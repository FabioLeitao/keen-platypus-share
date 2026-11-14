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
  testkpsecuretemp, testkpbuildstamp;

type
  TKpTestRunner = class(TTestRunner)
  end;

var
  Application: TKpTestRunner;
begin
  DefaultRunAllTests := True;
  Application := TKpTestRunner.Create(nil);
  Application.Initialize;
  Application.Title := 'keen-platypus FPC rewrite tests';
  Application.Run;
  Application.Free;
end.
