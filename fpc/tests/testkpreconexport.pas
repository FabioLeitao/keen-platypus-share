unit testkpreconexport;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestReconExport = class(TTestCase)
  published
    procedure TestSlug;
    procedure TestWrapSkipsExistingFrontmatter;
    procedure TestWrapAddsFrontmatter;
    procedure TestMissingTarget;
    procedure TestAudienceMissingTarget;
    procedure TestFrontmatterValue;
    procedure TestDurationRequiresValue;
  end;

implementation

uses
  kpreconexport, kpreconexportaud, kpcommon;

procedure TTestReconExport.TestSlug;
begin
  AssertEquals('lab-host-1', SafeTargetSlug('lab host!!1'));
end;

procedure TTestReconExport.TestWrapSkipsExistingFrontmatter;
var
  B: string;
begin
  B := '---' + LineEnding + 'title: x' + LineEnding + '---' + LineEnding + 'body';
  AssertEquals(B, WrapFrontmatter(B, 't', '2026-01-01', '', ''));
end;

procedure TTestReconExport.TestWrapAddsFrontmatter;
var
  W: string;
begin
  W := WrapFrontmatter('hello', 'lab', '2026-01-02', '1s', 'nmap');
  AssertTrue(Pos('title: "Recon Report — lab"', W) > 0);
  AssertTrue(Pos('hello', W) > 0);
  { ADR-0009, amendment of 2026-10-09: recon and vuln scan are blue; purple is not a stage (#452). }
  AssertTrue(Pos('blue-team recon exercise', W) > 0);
  AssertTrue(Pos('purple', W) = 0);
end;

procedure TTestReconExport.TestMissingTarget;
var
  OutT, ErrT: string;
  Code: Integer;
begin
  AssertFalse(RunReconExport([], ParamStr(0), '', OutT, ErrT, Code));
  AssertEquals(ExitExportFail, Code);
end;

procedure TTestReconExport.TestAudienceMissingTarget;
var
  OutT, ErrT: string;
  Code: Integer;
begin
  AssertFalse(RunAudienceExport([], ParamStr(0), '', OutT, ErrT, Code));
  AssertEquals(ExitAudUsage, Code);
end;

procedure TTestReconExport.TestFrontmatterValue;
var
  S: string;
begin
  S := '---' + LineEnding + 'cve: "CVE-1"' + LineEnding + '---' + LineEnding + 'body';
  AssertEquals('CVE-1', FrontmatterValue(S, 'cve'));
  AssertEquals('body', Trim(StripFrontmatterBody(S)));
end;

procedure TTestReconExport.TestDurationRequiresValue;
var
  Opt: TReconExportOptions;
  Aud: TAudienceExportOptions;
begin
  Opt := ParseReconExportArgs(['--target', 'x', '--duration']);
  AssertTrue(Opt.UsageError);
  Aud := ParseAudienceArgs(['--target', 'x', '--tool']);
  AssertTrue(Aud.UsageError);
end;

initialization
  RegisterTest(TTestReconExport);
end.
