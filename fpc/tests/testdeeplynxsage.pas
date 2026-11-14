unit testdeeplynxsage;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestDeepSageLynx = class(TTestCase)
  published
    procedure TestDeepMissingFlags;
    procedure TestDeepScopeReject;
    procedure TestDeepClassifyTarget;
    procedure TestDeepMissingPathNotHost;
    procedure TestSageEmbeddedNoConfig;
    procedure TestSageHelp;
    procedure TestSageInvalidJsonAccentedErrorIsUtf8;
    procedure TestSageMissingLicenseFileFallsBackEmbedded;
    procedure TestLynxQueryRequired;
  end;

implementation

uses
  kpdeeptest, kpsagetriage, kplynxquery, kpcommon;

procedure TTestDeepSageLynx.TestDeepMissingFlags;
var
  Opt: TDeepTestOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  Opt := ParseDeepTestArgs([]);
  AssertFalse(RunDeepTest(Opt, '/tmp', ParamStr(0), OutT, ErrT, Code));
  AssertEquals(ExitDeepUsage, Code);
  AssertTrue(Pos('--target é obrigatório', ErrT) > 0);
end;

procedure TTestDeepSageLynx.TestDeepScopeReject;
var
  Opt: TDeepTestOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  Opt := ParseDeepTestArgs(['--target', 'h', '--scope', 'auto', '--budget-usd', '1',
    '--max-turns', '2']);
  AssertFalse(RunDeepTest(Opt, '/tmp', ParamStr(0), OutT, ErrT, Code));
  AssertEquals(ExitDeepUsage, Code);
  AssertTrue(Pos('--scope deve ser diff ou full', ErrT) > 0);
end;

procedure TTestDeepSageLynx.TestDeepClassifyTarget;
begin
  AssertTrue(ClassifyDeepTarget('lab.example.com') = dtkHost);
  AssertTrue(ClassifyDeepTarget('https://lab.example.com/login') = dtkHost);
  AssertTrue(ClassifyDeepTarget('/no/such/kp-185-missing') = dtkMissingPath);
  AssertTrue(ClassifyDeepTarget('./no-such-kp-185') = dtkMissingPath);
  AssertTrue(ClassifyDeepTarget('.') = dtkLocalPath);
end;

procedure TTestDeepSageLynx.TestDeepMissingPathNotHost;
var
  Opt: TDeepTestOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  Opt := ParseDeepTestArgs(['--target', '/no/such/kp-185-missing', '--scope', 'diff',
    '--budget-usd', '1', '--max-turns', '2']);
  AssertFalse(RunDeepTest(Opt, '/tmp', ParamStr(0), OutT, ErrT, Code));
  AssertEquals(ExitDeepUsage, Code);
  AssertTrue(Pos('não tratado como host', ErrT) > 0);
  AssertTrue(Pos('modo black-box', ErrT) = 0);
end;

procedure TTestDeepSageLynx.TestSageEmbeddedNoConfig;
var
  OutT, ErrT: string;
  Code: Integer;
  OldE, OldL, OldXdg: string;
begin
  OldE := GetEnvironmentVariable('KP_SAGE_ENDPOINT');
  OldL := GetEnvironmentVariable('KP_SAGE_LICENSE_JWT_FILE');
  OldXdg := GetEnvironmentVariable('XDG_CONFIG_HOME');
  try
    KpSetEnv('KP_SAGE_ENDPOINT', '');
    KpSetEnv('KP_SAGE_LICENSE_JWT_FILE', '');
    { "No config" must hold regardless of what a real machine happens to
      have on disk -- CanonicalLicensePath's fallback (added 2026-09-18)
      checks XDG_CONFIG_HOME/databoar/license.jwt, and this test broke for
      real the moment license-studio's `studio sign -deploy auto` put a
      real file there on this exact machine. Point XDG_CONFIG_HOME at a
      directory that provably has nothing in it, so the test's "no config"
      premise is actually guaranteed, not just usually true. }
    KpSetEnv('XDG_CONFIG_HOME', GetTempDir(False) + 'kp-test-no-xdg-config');
    AssertTrue(RunSageTriage([],
      '{"finding_id":"KP-001","level":"error","message":"x","cve_id":"CVE-1"}',
      ParamStr(0), OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('"embedded"', OutT) > 0);
    AssertTrue(Pos('Sage não configurado', OutT) > 0);
  finally
    KpSetEnv('KP_SAGE_ENDPOINT', OldE);
    KpSetEnv('KP_SAGE_LICENSE_JWT_FILE', OldL);
    KpSetEnv('XDG_CONFIG_HOME', OldXdg);
  end;
end;

{ Regression test for a real bug found 2026-09-17: FPC applies an implicit
  codepage conversion to AnsiString literals that mangled pt-BR accented text
  ('inválido' -> 'inv?lido' mojibake) once concatenated with a runtime string
  (E.Message) -- fixed via a unit-level UTF8 codepage directive + Format()
  instead of '+' concatenation at that call site. Checks the exact UTF-8 byte
  sequence for "á" (0xC3 0xA1), not just that SOME text is present. }
procedure TTestDeepSageLynx.TestSageInvalidJsonAccentedErrorIsUtf8;
var
  OutT, ErrT: string;
  Code: Integer;
begin
  AssertFalse(RunSageTriage([], 'not json', ParamStr(0), OutT, ErrT, Code));
  AssertEquals(ExitSageUsage, Code);
  AssertTrue('error message present', Pos('JSON inv', ErrT) > 0);
  AssertTrue('accented "á" is valid UTF-8 (0xC3 0xA1), not mojibake',
    Pos(#$C3#$A1, ErrT) > 0);
end;

{ A KP_SAGE_LICENSE_JWT_FILE pointing at a file that does not exist must fail
  closed to the embedded fallback -- never crash, never attempt Sage. }
procedure TTestDeepSageLynx.TestSageMissingLicenseFileFallsBackEmbedded;
var
  OutT, ErrT: string;
  Code: Integer;
  OldL: string;
begin
  OldL := GetEnvironmentVariable('KP_SAGE_LICENSE_JWT_FILE');
  try
    KpSetEnv('KP_SAGE_LICENSE_JWT_FILE', '/nonexistent/path/does-not-exist.lic');
    AssertTrue(RunSageTriage([],
      '{"finding_id":"KP-002","level":"critical","cve_id":"CVE-9999"}',
      ParamStr(0), OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('"embedded"', OutT) > 0);
  finally
    KpSetEnv('KP_SAGE_LICENSE_JWT_FILE', OldL);
  end;
end;

procedure TTestDeepSageLynx.TestSageHelp;
var
  OutT, ErrT: string;
  Code: Integer;
begin
  AssertTrue(RunSageTriage(['--help'], '', ParamStr(0), OutT, ErrT, Code));
  AssertEquals(0, Code);
  AssertTrue(Pos('uso: kp-sage-triage', ErrT) > 0);
end;

procedure TTestDeepSageLynx.TestLynxQueryRequired;
var
  Opt: TLynxOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  Opt := ParseLynxArgs([]);
  AssertFalse(RunLynxQuery(Opt, '.', OutT, ErrT, Code));
  AssertEquals(ExitLynxUsage, Code);
  AssertTrue(Pos('--query é obrigatório', ErrT) > 0);
end;

initialization
  RegisterTest(TTestDeepSageLynx);
end.
