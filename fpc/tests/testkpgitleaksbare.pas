unit testkpgitleaksbare;

{$mode objfpc}{$H+}

{ 5.51 (keen-platypus#543): the trusted gitleaks scans a bare clone. With
  safe.bareRepository=explicit in the git config that gitleaks inherits, git refuses the clone
  and gitleaks 8.30.1 still exits 0 with an empty report. These tests set that config in a
  private HOME inside the test, never in the host. Own unit: testkpcodereview.pas is at its
  ADR-0023 ceiling. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestGitleaksBare = class(TTestCase)
  private
    FRepo, FBin, FHome, FJson: string;
    FSaved: TStringList;
    procedure SaveSet(const Name, Value: string);
    procedure WriteFile(const Path, Body: string; Exe: Boolean);
    function Git(const Args: array of string; out OutT: string): Boolean;
    function JsonBody: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestD551HostileHomeKeepsBaseRule;
    procedure TestD551GitRefusalFailsTheScan;
  end;

implementation

uses
  kpcommon, kpcodereview, kpreviewphased, kpsecuretemp, BaseUnix;

const
  { measured stderr of gitleaks 8.30.1 when git refuses the bare clone (colours removed) }
  RefusalStderr = '[git] fatal: cannot use bare repository (safe.bareRepository is explicit)';

function PinnedGitleaks: string;
begin
  Result := ExpandFileName(IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
    '../../scripts/.cache/gitleaks');
end;

procedure TTestGitleaksBare.SaveSet(const Name, Value: string);
begin
  FSaved.Add(Name + '=' + KpGetenv(Name));
  KpSetEnv(Name, Value);
end;

procedure TTestGitleaksBare.WriteFile(const Path, Body: string; Exe: Boolean);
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
  if Exe then
    fpChmod(Path, &755);
end;

function TTestGitleaksBare.Git(const Args: array of string; out OutT: string): Boolean;
var
  Full: array of string;
  i, Code: Integer;
begin
  SetLength(Full, Length(Args) + 2);
  Full[0] := '-C';
  Full[1] := FRepo;
  for i := 0 to High(Args) do
    Full[i + 2] := Args[i];
  Result := RunCapture('git', Full, 20000, OutT, Code) and (Code = 0);
end;

function TTestGitleaksBare.JsonBody: string;
var
  SL: TStringList;
begin
  Result := '';
  if not FileExists(FJson) then
    Exit;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(FJson);
    Result := SL.Text;
  finally
    SL.Free;
  end;
end;

procedure TTestGitleaksBare.SetUp;
const
  Q3 = #39#39#39;
var
  ErrT, OutT, B: string;
begin
  FSaved := TStringList.Create;
  FRepo := '';
  FBin := '';
  FHome := '';
  AssertTrue(MakePrivateTempDir('kp-gl551-repo-', FRepo, ErrT));
  AssertTrue(MakePrivateTempDir('kp-gl551-bin-', FBin, ErrT));
  AssertTrue(MakePrivateTempDir('kp-gl551-home-', FHome, ErrT));
  FJson := IncludeTrailingPathDelimiter(FRepo) + 'gitleaks.json';
  AssertTrue(Git(['init'], OutT));
  AssertTrue(Git(['config', 'user.email', 'kp-test@example.com'], OutT));
  AssertTrue(Git(['config', 'user.name', 'kp-test'], OutT));
  WriteFile(IncludeTrailingPathDelimiter(FRepo) + 'note.txt',
    'note kp-fixture-token-abcdefgh', False);
  WriteFile(IncludeTrailingPathDelimiter(FRepo) + '.gitleaks.toml',
    'title = "fixture"' + LineEnding + '[[rules]]' + LineEnding + 'id = "kp-fixture"' + LineEnding +
    'description = "fixture"' + LineEnding +
    'regex = ' + Q3 + 'kp-fixture-token-[a-z]{8}' + Q3, False);
  AssertTrue(Git(['add', 'note.txt', '.gitleaks.toml'], OutT));
  AssertTrue(Git(['commit', '-m', 'base'], OutT));
  AssertTrue(Git(['rev-parse', 'HEAD'], OutT));
  ArmTrustedReviewConfig(FRepo, Trim(OutT));
  AssertEquals('1', KpGetenv('KP_CODE_REVIEW_SECRET_READY'));
  B := IncludeTrailingPathDelimiter(FBin);
  WriteFile(B + 'ruff', '#!/bin/sh' + LineEnding + 'exit 0', True);
  WriteFile(B + 'bandit', '#!/bin/sh' + LineEnding + 'exit 0', True);
  WriteFile(B + 'shellcheck', '#!/bin/sh' + LineEnding + 'exit 0', True);
  WriteFile(B + 'semgrep', '#!/bin/sh' + LineEnding + 'exit 0', True);
  WriteFile(IncludeTrailingPathDelimiter(FHome) + '.gitconfig',
    '[safe]' + LineEnding + #9'bareRepository = explicit', False);
  SaveSet('PATH', ExcludeTrailingPathDelimiter(FBin) + ':' + KpGetenv('PATH'));
  SaveSet('KP_CODE_REVIEW_GITLEAKS_JSON', FJson);
  SaveSet('GIT_CONFIG_GLOBAL', '');
  SaveSet('HOME', FHome);
end;

procedure TTestGitleaksBare.TearDown;
var
  i: Integer;
begin
  DisarmTrustedReviewConfig;
  for i := FSaved.Count - 1 downto 0 do
    KpSetEnv(FSaved.Names[i], FSaved.ValueFromIndex[i]);
  FSaved.Free;
  RemovePrivateTempDir(FHome);
  RemovePrivateTempDir(FBin);
  RemovePrivateTempDir(FRepo);
end;

{ D5.51: the real gitleaks, the host-like config refusing implicit bare repos in HOME. The base
  rule must still find the token: the scan of the bare clone cannot read that config. }
procedure TTestGitleaksBare.TestD551HostileHomeKeepsBaseRule;
var
  OutT, ErrT: string;
  Code: Integer;
begin
  if not FileExists(PinnedGitleaks) then
  begin
    if KpGetenv('KP_REQUIRE_GITLEAKS') = '1' then
      Fail('scripts/.cache/gitleaks is required');
    Exit;
  end;
  SaveSet('KP_CODE_REVIEW_GITLEAKS_BIN', PinnedGitleaks);
  AssertTrue(RunCodeReview([FRepo], OutT, ErrT, Code));
  AssertEquals('trusted scan skipped: ' + OutT, 0, Pos('pulando', OutT));
  AssertTrue('base rule lost under safe.bareRepository=explicit: ' + JsonBody,
    Pos('kp-fixture', JsonBody) > 0);
end;

{ D5.51: git refuses inside gitleaks, which exits 0 with an empty report. The run must fail
  with a [!] line and leave no report that reads as a clean scan. }
procedure TTestGitleaksBare.TestD551GitRefusalFailsTheScan;
var
  Stub, OutT, ErrT: string;
  Code: Integer;
begin
  Stub := IncludeTrailingPathDelimiter(FBin) + 'gitleaks-refused';
  WriteFile(Stub,
    '#!/bin/sh' + LineEnding +
    'if [ "$1" = "--help" ]; then printf ''  git         scan git repositories\n''; exit 0; fi' + LineEnding +
    'report=""' + LineEnding +
    'prev=""' + LineEnding +
    'for a in "$@"; do' + LineEnding +
    '  if [ "$prev" = "--report-path" ]; then report=$a; fi' + LineEnding +
    '  prev=$a' + LineEnding +
    'done' + LineEnding +
    'printf ''[]\n'' > "$report"' + LineEnding +
    'printf ''%s\n'' ''' + RefusalStderr + ''' >&2' + LineEnding +
    'printf ''INF 0 commits scanned.\nINF no leaks found\n'' >&2' + LineEnding +
    'exit 0', True);
  SaveSet('KP_CODE_REVIEW_GITLEAKS_BIN', Stub);
  AssertTrue(RunCodeReview([FRepo], OutT, ErrT, Code));
  AssertEquals('exit code: ' + OutT, ExitCRFail, Code);
  AssertTrue('no [!] gitleaks line: ' + OutT, Pos('[!] gitleaks: o git falhou', OutT) > 0);
  AssertFalse('empty report left as a clean scan', FileExists(FJson));
end;

initialization
  RegisterTest(TTestGitleaksBare);
end.
