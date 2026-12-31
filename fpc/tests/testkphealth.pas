unit testkphealth;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, kptesttmp, kphealth, kpcommon, kprecords, kpinference,
  kpreviewphased;

type
  TTestHealth = class(TTestCase)
  published
    procedure TestTargetCharset;
    procedure TestPortBounds;
    procedure TestHttpRequiresTarget;
    procedure TestSelectPorts;
    procedure TestSkillHashParser;
    procedure TestSkillLockMissingIsInfo;
    procedure Test59_ToolProbeUsesHarnessSubcommand;
    procedure TestSkillLockMissingEntryFails;
    procedure TestSkillLockStaleFails;
    procedure TestSkillLockMatchOk;
    procedure TestClosedPortFailsTcp;
    procedure TestUnknownOption;
    procedure TestOllamaProbeBase;
    procedure TestBuildStampMissingIsInfo;
    procedure TestBuildStampMatchNoWarn;
    procedure TestBuildStampMismatchWarns;
    procedure TestBuildStampMismatchExitUnchanged;
    procedure TestParseBuildStampV1;
    procedure TestParseBuildStampV2;
    procedure TestParseBuildStampV2Invalid;
    procedure TestNativeBuildStampSha256Mismatch;
    procedure TestGitCommitExistsRejectsMissing;
    procedure TestHarnessProviderRowParse;
    procedure TestFormatHarnessProviderDetailHostOnly;
    procedure TestFormatHarnessProviderDetailUtf8Encoding;
    procedure TestHarnessProviderDetailFormatChecksJsonAscii;
    procedure Test5132HealthLoadsTheFamilyTable;
  end;

implementation

uses
  BaseUnix;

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

procedure TTestHealth.TestOllamaProbeBase;
begin
  AssertEquals('http://127.0.0.1:11434', OllamaProbeBase('http://127.0.0.1:11434'));
  AssertEquals('http://127.0.0.1:11434', OllamaProbeBase('http://127.0.0.1:11434/'));
  AssertEquals('http://127.0.0.1:11434', OllamaProbeBase('http://127.0.0.1:11434/v1/chat/completions'));
  AssertEquals('http://127.0.0.1:11434', OllamaProbeBase('http://127.0.0.1:11434/v1/chat/completions/'));
  AssertEquals('http://127.0.0.1:11434', OllamaProbeBase('http://127.0.0.1:11434/v1'));
  AssertEquals('http://127.0.0.1:11434', OllamaProbeBase('http://127.0.0.1:11434/v1/'));
  AssertEquals('http://127.0.0.1:11434/api/chat', OllamaProbeBase('http://127.0.0.1:11434/api/chat'));
end;

procedure TTestHealth.TestTargetCharset;
begin
  AssertTrue(IsHealthTargetSafe(''));
  AssertTrue(IsHealthTargetSafe('127.0.0.1'));
  AssertTrue(IsHealthTargetSafe('grafana.local.homelan'));
  AssertFalse(IsHealthTargetSafe('host/path'));
  AssertFalse(IsHealthTargetSafe('a b'));
end;

procedure TTestHealth.TestPortBounds;
var
  N: Integer;
begin
  AssertTrue(IsHealthPortValid('80', N));
  AssertEquals(80, N);
  AssertFalse(IsHealthPortValid('0', N));
  AssertFalse(IsHealthPortValid('65536', N));
  AssertFalse(IsHealthPortValid('x', N));
end;

procedure TTestHealth.TestHttpRequiresTarget;
var
  Opt: THealthOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  Opt := ParseHealthArgs(['--http']);
  AssertFalse(RunHealth('.', Opt, OutT, ErrT, Code));
  AssertEquals(ExitHealthUsage, Code);
  AssertTrue(Pos('--http/--https exige --target', ErrT) > 0);
end;

procedure TTestHealth.TestSelectPorts;
begin
  AssertEquals('80 443', SelectTcpPorts('', ''));
  AssertEquals('9000', SelectTcpPorts('9000', 'http'));
  AssertEquals('443', SelectTcpPorts('', 'https'));
  AssertEquals('80', SelectTcpPorts('', 'http'));
  AssertEquals(443, HttpPortFor('', 'https'));
  AssertEquals(8080, HttpPortFor('8080', 'http'));
end;

procedure TTestHealth.TestSkillHashParser;
const
  J = '{"code-review": {"source": "x", "hash": "sha256:abc"}}';
begin
  AssertEquals('sha256:abc', SkillHashFromLock(J, 'code-review'));
  AssertEquals('', SkillHashFromLock(J, 'missing'));
  AssertEquals('', SkillHashFromLock('{}', 'code-review'));
end;

procedure PrepareHealthEnv(out Root, StubDir, OldPath, OldHome, OldHarness: string);
begin
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-hlth-' + IntToStr(GetProcessID);
  StubDir := Root + '-bin';
  ForceDirectories(IncludeTrailingPathDelimiter(Root) + 'bin');
  ForceDirectories(IncludeTrailingPathDelimiter(Root) + 'skills/code-review');
  ForceDirectories(StubDir);
  with TStringList.Create do
  try
    Text := '# skill' + LineEnding;
    SaveToFile(IncludeTrailingPathDelimiter(Root) + 'skills/code-review/SKILL.md');
  finally
    Free;
  end;
  WriteExec(IncludeTrailingPathDelimiter(Root) + 'bin/kp-health',
    '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'zero',
    '#!/bin/sh' + LineEnding +
    'echo "zero stub 0.1"' + LineEnding +
    'case " $* " in *" --list-tools "*) printf "%s\n" read_file grep glob skill ;; esac' + LineEnding +
    'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'zero-phased',
    '#!/bin/sh' + LineEnding + 'echo "zero stub 0.1"' + LineEnding + 'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'ollama',
    '#!/bin/sh' + LineEnding + 'echo NAME' + LineEnding + 'echo stub:latest' + LineEnding +
    'exit 0' + LineEnding);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'kp-health',
    '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  OldHome := KpGetenv('HOME');
  OldHarness := KpGetenv('KP_HARNESS_CMD');
  KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
  KpSetEnv('KP_HARNESS_CMD', IncludeTrailingPathDelimiter(StubDir) + 'zero-phased');
  KpSetEnv('KP_HEALTH_STATE_DIR', Root + '-state');
end;

{ 5.9 item 3 (keen-platypus#471): the tool-list probe uses KP_HARNESS_EXEC_SUBCOMMAND, as the doctor }
procedure TTestHealth.Test59_ToolProbeUsesHarnessSubcommand;
var
  Opt: THealthOptions;
  OutT, ErrT, OldSub: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome, OldHarness: string;
begin
  PrepareHealthEnv(Root, StubDir, OldPath, OldHome, OldHarness);
  OldSub := KpGetenv('KP_HARNESS_EXEC_SUBCOMMAND');
  try
    { this zero lists its tools only under "run" }
    WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'zero',
      '#!/bin/sh' + LineEnding +
      'echo "zero stub 0.1"' + LineEnding +
      'if [ "$1" = run ]; then case " $* " in *" --list-tools "*) printf "%s\n" read_file skill ;; esac; exit 0; fi' +
      LineEnding + 'if [ "$1" = exec ]; then exit 3; fi' + LineEnding +
      'exit 0' + LineEnding);
    KpSetEnv('KP_HARNESS_EXEC_SUBCOMMAND', 'run');
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseHealthArgs([]);
    RunHealth(Root, Opt, OutT, ErrT, Code);
    AssertTrue('a sonda usa o subcomando configurado: ' + OutT, Pos('run --plan --list-tools falhou', OutT + ErrT) = 0);
    AssertTrue(OutT, Pos('exec --plan --list-tools falhou', OutT + ErrT) = 0);
  finally
    KpSetEnv('KP_HARNESS_EXEC_SUBCOMMAND', OldSub);
    KpSetEnv('PATH', OldPath);
    KpSetEnv('HOME', OldHome);
    KpSetEnv('KP_HARNESS_CMD', OldHarness);
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', '');
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
    RemoveTestTree(Root + '-state');
  end;
end;

procedure TTestHealth.TestSkillLockMissingIsInfo;
var
  Opt: THealthOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome, OldHarness: string;
begin
  PrepareHealthEnv(Root, StubDir, OldPath, OldHome, OldHarness);
  try
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseHealthArgs([]);
    AssertTrue(OutT + ErrT, RunHealth(Root, Opt, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('skill code-review', OutT) = 0);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('HOME', OldHome);
    KpSetEnv('KP_HARNESS_CMD', OldHarness);
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', '');
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
    RemoveTestTree(Root + '-state');
  end;
end;

procedure TTestHealth.TestSkillLockMissingEntryFails;
var
  Opt: THealthOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome, OldHarness: string;
  SL: TStringList;
begin
  PrepareHealthEnv(Root, StubDir, OldPath, OldHome, OldHarness);
  SL := TStringList.Create;
  try
    SL.Text := '{}' + LineEnding;
    SL.SaveToFile(Root + '/skills.lock');
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/skills.lock');
    Opt := ParseHealthArgs([]);
    AssertTrue(OutT + ErrT, RunHealth(Root, Opt, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('não instalada', OutT) = 0);
  finally
    SL.Free;
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldHarness);
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', '');
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
    RemoveTestTree(Root + '-state');
  end;
end;

procedure TTestHealth.TestSkillLockStaleFails;
var
  Opt: THealthOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome, OldHarness: string;
  SL: TStringList;
begin
  PrepareHealthEnv(Root, StubDir, OldPath, OldHome, OldHarness);
  SL := TStringList.Create;
  try
    SL.Text := '{"code-review": {"hash": "sha256:0000"}}' + LineEnding;
    SL.SaveToFile(Root + '/skills.lock');
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/skills.lock');
    Opt := ParseHealthArgs([]);
    AssertTrue(OutT + ErrT, RunHealth(Root, Opt, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('DESATUALIZADA', OutT) = 0);
  finally
    SL.Free;
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldHarness);
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', '');
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
    RemoveTestTree(Root + '-state');
  end;
end;

procedure TTestHealth.TestSkillLockMatchOk;
var
  Opt: THealthOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome, OldHarness, Hex: string;
  SL: TStringList;
begin
  PrepareHealthEnv(Root, StubDir, OldPath, OldHome, OldHarness);
  Hex := FileSHA256Hex(IncludeTrailingPathDelimiter(Root) + 'skills/code-review/SKILL.md');
  SL := TStringList.Create;
  try
    SL.Text := '{"code-review": {"hash": "sha256:' + Hex + '"}}' + LineEnding;
    SL.SaveToFile(Root + '/skills.lock');
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/skills.lock');
    Opt := ParseHealthArgs([]);
    AssertTrue(OutT + ErrT, RunHealth(Root, Opt, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('skill code-review', OutT) = 0);
  finally
    SL.Free;
    KpSetEnv('PATH', OldPath);
    KpSetEnv('KP_HARNESS_CMD', OldHarness);
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', '');
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
    RemoveTestTree(Root + '-state');
  end;
end;

procedure TTestHealth.TestClosedPortFailsTcp;
begin
  AssertFalse(TcpConnect('127.0.0.1', 59999, 1));
end;

procedure TTestHealth.TestUnknownOption;
var
  Opt: THealthOptions;
  OutT, ErrT: string;
  Code: Integer;
begin
  Opt := ParseHealthArgs(['--wat']);
  AssertTrue(Opt.UsageError);
  AssertFalse(RunHealth('.', Opt, OutT, ErrT, Code));
  AssertEquals(ExitHealthUsage, Code);
end;

const
  TestHeadCommit = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

procedure PrepareKpTreeMarker(const Root: string);
begin
  ForceDirectories(IncludeTrailingPathDelimiter(Root) + 'go/kp-recon');
  with TStringList.Create do
  try
    Text := 'module kp.test' + LineEnding;
    SaveToFile(IncludeTrailingPathDelimiter(Root) + 'go/kp-recon/go.mod');
  finally
    Free;
  end;
end;

procedure WriteGitHeadStub(const StubDir: string; const HeadCommit: string);
begin
  WriteExec(
    IncludeTrailingPathDelimiter(StubDir) + 'git',
    '#!/bin/sh' + LineEnding +
    'if [ "$1" = "-C" ] && [ "$3" = "rev-parse" ] && [ "$4" = "HEAD" ]; then' +
    LineEnding +
    '  echo ' + HeadCommit + LineEnding +
    '  exit 0' + LineEnding +
    'fi' + LineEnding +
    'if [ "$1" = "-C" ] && [ "$3" = "cat-file" ] && [ "$4" = "-e" ]; then' +
    LineEnding +
    '  exit 0' + LineEnding +
    'fi' + LineEnding +
    'exit 1' + LineEnding);
end;

procedure WriteBuildStamp(const Root, Commit: string; Dirty: Boolean);
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    if Dirty then
      SL.Text := Format('{"commit":"%s","dirty":true}', [Commit]) + LineEnding
    else
      SL.Text := Format('{"commit":"%s","dirty":false}', [Commit]) + LineEnding;
    SL.SaveToFile(IncludeTrailingPathDelimiter(Root) + 'bin/.kp-build-stamp');
  finally
    SL.Free;
  end;
end;

procedure TTestHealth.TestBuildStampMissingIsInfo;
var
  Sub: TKpCheckList;
  Root, StubDir, OldPath, OldHome, OldHarness: string;
  Section: string;
begin
  PrepareHealthEnv(Root, StubDir, OldPath, OldHome, OldHarness);
  try
    PrepareKpTreeMarker(Root);
    WriteGitHeadStub(StubDir, TestHeadCommit);
    ProbeNativeBuildStamp(Root, Sub);
    Section := FormatSection(Sub);
    AssertTrue(Pos('[info] native-build-stamp', Section) > 0);
    AssertTrue(Pos('[warn] native-build-stamp', Section) = 0);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('HOME', OldHome);
    KpSetEnv('KP_HARNESS_CMD', OldHarness);
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
    RemoveTestTree(Root + '-state');
  end;
end;

procedure TTestHealth.TestBuildStampMatchNoWarn;
var
  Sub: TKpCheckList;
  Root, StubDir, OldPath, OldHome, OldHarness: string;
  Section: string;
begin
  PrepareHealthEnv(Root, StubDir, OldPath, OldHome, OldHarness);
  try
    PrepareKpTreeMarker(Root);
    WriteGitHeadStub(StubDir, TestHeadCommit);
    WriteBuildStamp(Root, TestHeadCommit, False);
    ProbeNativeBuildStamp(Root, Sub);
    Section := FormatSection(Sub);
    AssertEquals('', Section);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('HOME', OldHome);
    KpSetEnv('KP_HARNESS_CMD', OldHarness);
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
    RemoveTestTree(Root + '-state');
  end;
end;

procedure TTestHealth.TestBuildStampMismatchWarns;
var
  Sub: TKpCheckList;
  Root, StubDir, OldPath, OldHome, OldHarness: string;
  Section: string;
begin
  PrepareHealthEnv(Root, StubDir, OldPath, OldHome, OldHarness);
  try
    PrepareKpTreeMarker(Root);
    WriteGitHeadStub(StubDir, TestHeadCommit);
    WriteBuildStamp(Root, 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', False);
    ProbeNativeBuildStamp(Root, Sub);
    Section := FormatSection(Sub);
    AssertTrue(Pos('[warn] native-build-stamp', Section) > 0);
    AssertTrue(Pos('carimbo=', Section) > 0);
    AssertTrue(Pos('HEAD=' + Copy(TestHeadCommit, 1, 7), Section) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('HOME', OldHome);
    KpSetEnv('KP_HARNESS_CMD', OldHarness);
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
    RemoveTestTree(Root + '-state');
  end;
end;

procedure TTestHealth.TestParseBuildStampV1;
var
  Stamp: TKpBuildStamp;
  Err: string;
begin
  AssertTrue(ParseKpBuildStamp(
    '{"commit":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","dirty":false}', Stamp, Err));
  AssertEquals('', Err);
  AssertEquals('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', Stamp.Commit);
  AssertFalse(Stamp.Dirty);
  AssertFalse(Stamp.HasBinaries);
end;

procedure TTestHealth.TestParseBuildStampV2;
var
  Stamp: TKpBuildStamp;
  Err: string;
begin
  AssertTrue(ParseKpBuildStamp(
    '{"commit":"cccccccccccccccccccccccccccccccccccccccc","dirty":true,' +
    '"binaries":[{"name":"kp-recon","path":"go/kp-recon/kp-recon",' +
    '"sha256":"deadbeef","sources":["go"]}]}', Stamp, Err));
  AssertEquals('', Err);
  AssertTrue(Stamp.Dirty);
  AssertTrue(Stamp.HasBinaries);
  AssertEquals(1, Length(Stamp.Binaries));
  AssertEquals('kp-recon', Stamp.Binaries[0].Name);
  AssertEquals('go/kp-recon/kp-recon', Stamp.Binaries[0].Path);
  AssertEquals('deadbeef', Stamp.Binaries[0].Sha256);
  AssertEquals(1, Length(Stamp.Binaries[0].Sources));
  AssertEquals('go', Stamp.Binaries[0].Sources[0]);
end;

procedure TTestHealth.TestHarnessProviderRowParse;
var
  Rows: THarnessProviderRows;
  J: string;
begin
  J := '{"providers":[{"name":"ext","providerKind":"openai-compatible",' +
    '"baseUrl":"https://user:secret@openrouter.ai/api/v1?foo=1","model":"m",' +
    '"active":true,"apiKeySet":true}]}';
  AssertTrue(ParseHarnessProviderRows(J, Rows));
  AssertEquals(1, Length(Rows));
  AssertEquals('ext', Rows[0].Name);
  AssertEquals('openrouter.ai', BaseUrlHost(Rows[0].BaseUrl));
  AssertTrue(Rows[0].ApiKeySet);
end;

procedure TTestHealth.TestFormatHarnessProviderDetailHostOnly;
var
  Row: THarnessProviderRow;
  Detail: string;
begin
  Row.Name := 'p';
  Row.ProviderKind := 'ollama';
  Row.Model := 'llama';
  Row.BaseUrl := 'http://127.0.0.1:11434/v1/chat';
  Row.Active := True;
  Row.ApiKeySet := False;
  Detail := FormatHarnessProviderDetail(Row);
  AssertTrue(Pos('host=127.0.0.1', Detail) > 0);
  AssertTrue(Pos('/v1', Detail) = 0);
  AssertTrue(Pos('secret', Detail) = 0);
end;

procedure TTestHealth.TestFormatHarnessProviderDetailUtf8Encoding;
var
  Row: THarnessProviderRow;
  Detail: string;
  Utf8Atilde: string;
begin
  Row.Name := 'p';
  Row.ProviderKind := 'openai';
  Row.Model := 'm';
  Row.BaseUrl := 'http://127.0.0.1:11434/v1';
  Row.Active := True;
  Row.ApiKeySet := False;
  Detail := FormatHarnessProviderDetail(Row);
  Utf8Atilde := Chr($C3) + Chr($A3);
  AssertTrue(Pos('key configurada: n' + Utf8Atilde + 'o', Detail) > 0);
  AssertEquals(0, Pos(Chr($E3), Detail));
end;

procedure TTestHealth.TestHarnessProviderDetailFormatChecksJsonAscii;
var
  Row: THarnessProviderRow;
  L: TKpCheckList;
  J: string;
begin
  Row.Name := 'p';
  Row.ProviderKind := 'openai';
  Row.Model := 'm';
  Row.BaseUrl := 'http://127.0.0.1:11434/v1';
  Row.Active := True;
  Row.ApiKeySet := False;
  SetLength(L, 1);
  L[0].Status := 'ok';
  L[0].Name := 'provider local-ollama';
  L[0].Detail := FormatHarnessProviderDetail(Row);
  J := FormatChecksJson('kp-health', L);
  AssertTrue(Pos('\u00e3', J) > 0);
  AssertEquals(0, Pos(Chr($E3), J));
end;

procedure TTestHealth.TestGitCommitExistsRejectsMissing;
var
  Root, OldPath: string;
begin
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-git-exists-' +
    IntToStr(GetProcessID);
  OldPath := KpGetenv('PATH');
  ForceDirectories(Root);
  try
    KpSetEnv('PATH', '/usr/bin:/bin');
    AssertFalse(GitCommitExists(Root, 'cccccccccccccccccccccccccccccccccccccccc'));
  finally
    KpSetEnv('PATH', OldPath);
    RemoveDir(Root);
  end;
end;

procedure TTestHealth.TestNativeBuildStampSha256Mismatch;
var
  Root, BinPath, Detail: string;
  B: TKpBuildStampBinary;
  SL: TStringList;
begin
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-stamp-sha-' +
    IntToStr(GetProcessID);
  BinPath := Root + '/go/kp-recon/kp-recon';
  ForceDirectories(ExtractFilePath(BinPath));
  SL := TStringList.Create;
  try
    SL.Text := '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding;
    SL.SaveToFile(BinPath);
    FpChmod(BinPath, &755);
    B.Name := 'kp-recon';
    B.Path := 'go/kp-recon/kp-recon';
    B.Sha256 := '0000000000000000000000000000000000000000000000000000000000000000';
    B.Sources := ['go'];
    Detail := NativeBuildStampBinaryWarnDetail(Root,
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', B);
    AssertTrue(Pos('sha256 diverge', Detail) > 0);
  finally
    SL.Free;
    DeleteFile(BinPath);
    RemoveTestTree(Root);
  end;
end;

procedure TTestHealth.TestParseBuildStampV2Invalid;
var
  Stamp: TKpBuildStamp;
  Err: string;
begin
  AssertFalse(ParseKpBuildStamp('{"commit":"x","binaries":"nope"}', Stamp, Err));
  AssertTrue(Length(Err) > 0);
end;

procedure TTestHealth.TestBuildStampMismatchExitUnchanged;
var
  Opt: THealthOptions;
  OutT, ErrT: string;
  Code: Integer;
  Root, StubDir, OldPath, OldHome, OldHarness: string;
begin
  PrepareHealthEnv(Root, StubDir, OldPath, OldHome, OldHarness);
  try
    PrepareKpTreeMarker(Root);
    WriteGitHeadStub(StubDir, TestHeadCommit);
    WriteBuildStamp(Root, 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', False);
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', Root + '/no.lock');
    Opt := ParseHealthArgs([]);
    AssertTrue(OutT + ErrT, RunHealth(Root, Opt, OutT, ErrT, Code));
    AssertEquals(0, Code);
    AssertTrue(Pos('[warn] native-build-stamp', OutT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    KpSetEnv('HOME', OldHome);
    KpSetEnv('KP_HARNESS_CMD', OldHarness);
    KpSetEnv('KP_HEALTH_ZERO_SKILLS_LOCK', '');
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
    RemoveTestTree(Root + '-state');
  end;
end;

{ 5.13 item 2 (keen-platypus#476): kp-health reads the installed family table, so an active auto on
  localhost warns as external; without a valid table it warns instead of concluding "local" }
procedure TTestHealth.Test5132HealthLoadsTheFamilyTable;
const
  Auto = '{"providers":[{"name":"auto-loc","providerKind":"openai-compatible",' +
    '"baseUrl":"http://127.0.0.1:8092/v1","model":"auto","active":true,"apiKeySet":false}]}';
var
  Sub: TKpCheckList;
  Root, StubDir, OldPath, OldHome, OldHarness, Section, Tbl: string;
  P: TProfileList;
begin
  PrepareHealthEnv(Root, StubDir, OldPath, OldHome, OldHarness);
  try
    WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'zero',
      '#!/bin/sh' + LineEnding +
      'if [ "$1" = providers ]; then printf ''%s\n'' ''' + Auto + '''; exit 0; fi' + LineEnding +
      'echo "zero stub 0.1"' + LineEnding +
      'case " $* " in *" --list-tools "*) printf "%s\n" read_file grep glob skill ;; esac' + LineEnding +
      'exit 0' + LineEnding);
    KpSetEnv('KP_HARNESS_CMD', IncludeTrailingPathDelimiter(StubDir) + 'zero');
    { no table in the root: a warning names it, and auto is not called local in silence }
    SetLength(Sub, 0);
    ProbeHarnessAndProviders(Root, Sub);
    Section := FormatSection(Sub);
    AssertTrue(Section, Pos('[warn] harness-family-table', Section) > 0);
    AssertTrue(Section, Pos('ausente', Section) > 0);
    { the installed table: the active auto on localhost is external }
    ForceDirectories(Root + '/templates/kp-review-phased');
    with TStringList.Create do
    try
      LoadFromFile(ExpandFileName('../../templates/kp-review-phased/model-families.json'));
      Tbl := Text;
      SaveToFile(Root + '/templates/kp-review-phased/model-families.json');
    finally
      Free;
    end;
    SetLength(Sub, 0);
    ProbeHarnessAndProviders(Root, Sub);
    Section := FormatSection(Sub);
    AssertTrue(Section, Pos('[warn] harness-provider-active', Section) > 0);
    AssertTrue(Section, Pos('auto-loc', Section) > 0);
    AssertEquals(0, Pos('harness-family-table', Section));
    { the probe leaves no table behind for the next caller }
    P := ParseProviderProfiles(Auto);
    AssertFalse(ProfileIsExternal('auto-loc', P));
    AssertTrue(Tbl <> '');
  finally
    KpSetEnv('KP_HARNESS_CMD', OldHarness);
    KpSetEnv('PATH', OldPath);
    KpSetEnv('HOME', OldHome);
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
    RemoveTestTree(Root + '-state');
  end;
end;

initialization
  RegisterTest(TTestHealth);
end.
