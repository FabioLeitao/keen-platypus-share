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
    procedure TestLynxCandlePassesModelDirToIndexAndQuery;
    procedure TestLynxInvalidEmbedderKeepsDbAndNeverRunsLynx;
    procedure TestLynxMockIsDeclaredNotSemantic;
    procedure TestLynxAccentedHitIsValidJson;
    procedure TestLynxReasonCutInsideACharacterIsValidJson;
  end;

implementation

uses
{$IFDEF UNIX}
  BaseUnix,
{$ENDIF}
  fpjson, kpdeeptest, kpsagetriage, kplynxquery, kpcommon, kpjsonutf8, kptesttmp;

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

const
  LynxEnvNames: array[0..6] of string = ('KP_LYNX_BIN', 'KP_LYNX_DB', 'KP_LYNX_SOURCE_DIR',
    'KP_LYNX_EMBEDDER', 'KP_LYNX_MODEL_DIR', 'KP_QUATI_INV_PS1', 'KP_PWSH_BIN');

type
  TLynxRun = record
    Json, Err, Argv: string;
    DbKept: Boolean;
  end;

procedure WriteTextFile(const Path, Text: string; Executable: Boolean);
var
  S: TFileStream;
begin
  S := TFileStream.Create(Path, fmCreate);
  try
    S.WriteBuffer(Text[1], Length(Text));
  finally
    S.Free;
  end;
{$IFDEF UNIX}
  if Executable then
    FpChmod(Path, &755);
{$ENDIF}
end;

{ #545: runs kp-lynx-query --reindex over an existing DB with a fake pwsh and a fake latent-lynx
  that logs its argv, one call per line. ModelDir '@' means an existing directory; QueryTail is
  shell code that the fake latent-lynx runs in query mode. }
function RunFakeLynx(const Embedder, ModelDir: string; const QueryTail: string = ''): TLynxRun;
const
  OldDb = 'old index';
var
  Dir: string;
  Saved: array[0..6] of string;
  i, Code: Integer;
  L: TStringList;
begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'kp-lynx-545-' + IntToStr(GetProcessID);
  ForceDirectories(Dir + '/model');
  for i := 0 to High(LynxEnvNames) do
    Saved[i] := KpGetenv(LynxEnvNames[i]);
  L := TStringList.Create;
  try
    WriteTextFile(Dir + '/kp.db', OldDb, False);
    WriteTextFile(Dir + '/inv.ps1', '#', False);
    WriteTextFile(Dir + '/source.md', 'report', False);
    WriteTextFile(Dir + '/pwsh', '#!/bin/sh' + LineEnding +
      'while [ $# -gt 0 ]; do [ "$1" = -OutputBase ] && echo "{}" > "$2.jsonl"; shift; done' +
      LineEnding + 'exit 0' + LineEnding, True);
    WriteTextFile(Dir + '/lynx', '#!/bin/sh' + LineEnding +
      'echo "$*" >> "' + Dir + '/argv"' + LineEnding +
      'case "$*" in *--query*) ;; *) : > "' + Dir + '/kp.db"; exit 0 ;; esac' + LineEnding +
      QueryTail + LineEnding, True);
    KpSetEnv('KP_LYNX_BIN', Dir + '/lynx');
    KpSetEnv('KP_LYNX_DB', Dir + '/kp.db');
    KpSetEnv('KP_LYNX_SOURCE_DIR', Dir + '/source.md');
    KpSetEnv('KP_QUATI_INV_PS1', Dir + '/inv.ps1');
    KpSetEnv('KP_PWSH_BIN', Dir + '/pwsh');
    KpSetEnv('KP_LYNX_EMBEDDER', Embedder);
    KpSetEnv('KP_LYNX_MODEL_DIR', StringReplace(ModelDir, '@', Dir + '/model', []));
    RunLynxQuery(ParseLynxArgs(['--query', 'x', '--reindex']), Dir, Result.Json, Result.Err, Code);
    Result.Argv := '';
    if FileExists(Dir + '/argv') then
    begin
      L.LoadFromFile(Dir + '/argv');
      Result.Argv := StringReplace(L.Text, Dir, '@', [rfReplaceAll]);
    end;
    Result.DbKept := False;
    if FileExists(Dir + '/kp.db') then
    begin
      L.LoadFromFile(Dir + '/kp.db');
      Result.DbKept := Trim(L.Text) = OldDb;
    end;
  finally
    for i := 0 to High(LynxEnvNames) do
      KpSetEnv(LynxEnvNames[i], Saved[i]);
    L.Free;
    RemoveTestTree(Dir);
  end;
end;

procedure TTestDeepSageLynx.TestLynxCandlePassesModelDirToIndexAndQuery;
var
  R: TLynxRun;
  L: TStringList;
begin
  R := RunFakeLynx('candle', '@');
  AssertTrue(R.Json, Pos('"available": true', R.Json) > 0);
  L := TStringList.Create;
  try
    L.Text := R.Argv;
    AssertEquals('index + query', 2, L.Count);
    AssertTrue(L[0], Pos('--input', L[0]) = 1);
    AssertTrue(L[0], Pos('--embedder candle --model-dir @/model', L[0]) > 0);
    AssertTrue(L[1], Pos('--query x', L[1]) = 1);
    AssertTrue(L[1], Pos('--embedder candle --model-dir @/model', L[1]) > 0);
  finally
    L.Free;
  end;
  AssertTrue(R.Json, Pos('"semantic": true', R.Json) > 0);
  AssertEquals('', R.Err);
end;

procedure TTestDeepSageLynx.TestLynxInvalidEmbedderKeepsDbAndNeverRunsLynx;

  procedure Check(const Embedder, ModelDir, Want: string);
  var
    R: TLynxRun;
  begin
    R := RunFakeLynx(Embedder, ModelDir);
    AssertEquals('latent-lynx must not run', '', R.Argv);
    AssertTrue('the existing index must survive', R.DbKept);
    AssertTrue(R.Json, Pos('"available": false', R.Json) > 0);
    AssertTrue(R.Json, Pos(Want, R.Json) > 0);
  end;

begin
  Check('candle', '', 'KP_LYNX_MODEL_DIR');
  Check('candle', '/no/such/kp-545', 'KP_LYNX_MODEL_DIR');
  Check('openai', '', 'KP_LYNX_EMBEDDER');
end;

procedure TTestDeepSageLynx.TestLynxMockIsDeclaredNotSemantic;
var
  R: TLynxRun;
begin
  R := RunFakeLynx('', '');
  AssertTrue(R.Json, Pos('"available": true', R.Json) > 0);
  AssertTrue(R.Argv, Pos('--embedder mock', R.Argv) > 0);
  AssertTrue(R.Argv, Pos('--model-dir', R.Argv) = 0);
  AssertTrue(R.Json, Pos('"embedder": "mock"', R.Json) > 0);
  AssertTrue(R.Json, Pos('"semantic": false', R.Json) > 0);
  AssertTrue(R.Err, Pos('embedder=mock não é semântico', R.Err) > 0);
end;

procedure AssertAscii(const S: string);
var
  i: Integer;
begin
  for i := 1 to Length(S) do
    TAssert.AssertTrue('byte ' + IntToStr(Ord(S[i])) + ' at ' + IntToStr(i), Ord(S[i]) < 128);
end;

{ The hit used to leave as Latin-1 bytes, which no JSON reader accepts. ASCII with \uXXXX escapes is
  valid UTF-8 whatever the input. }
procedure TTestDeepSageLynx.TestLynxAccentedHitIsValidJson;
const
  Text = 'relatório não 😀';
var
  R: TLynxRun;
  D: TJSONData;
  Hit: TJSONObject;
begin
  R := RunFakeLynx('mock', '', 'printf ''%s'' ''{"contract_version":"1.0.0","kind":"lynx_query_hits",' +
    '"hits":[{"id":"x","excerpt":"' + Text + '","locator":{"path":"ação.md"},"score":0.5,"distance":1}]}''');
  AssertAscii(R.Json);
  D := KpJsonParseUtf8(R.Json);
  try
    Hit := TJSONObject(D).Arrays['hits'].Objects[0];
    AssertEquals(Text, KpJsonGetUtf8(Hit, 'excerpt'));
    AssertEquals('ação.md', KpJsonGetUtf8(Hit, 'path'));
  finally
    D.Free;
  end;
end;

{ DiagSuffix cuts the stderr at 400 bytes, which can split a character. }
procedure TTestDeepSageLynx.TestLynxReasonCutInsideACharacterIsValidJson;
var
  R: TLynxRun;
  D: TJSONData;
begin
  R := RunFakeLynx('mock', '', 'printf ''x'' >&2; i=0; while [ $i -lt 300 ]; do printf ''ã'' >&2; i=$((i+1)); done; exit 1');
  AssertAscii(R.Json);
  D := KpJsonParseUtf8(R.Json);
  try
    AssertFalse(TJSONObject(D).Booleans['available']);
    AssertTrue(Pos('latent-lynx query falhou: xãã', KpJsonGetUtf8(TJSONObject(D), 'reason')) = 1);
  finally
    D.Free;
  end;
end;

initialization
  RegisterTest(TTestDeepSageLynx);
end.
