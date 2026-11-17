unit testkpzreview;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, kptesttmp, kpzreview, kpcommon;

type
  TTestZReview = class(TTestCase)
  published
    procedure TestSanitizeProvider;
    procedure TestExpandTilde;
    procedure TestParseOllamaTags;
    procedure TestModelsToStop;
    procedure TestMissingCwd;
    procedure TestModelNotInList;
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

procedure TTestZReview.TestSanitizeProvider;
begin
  AssertEquals('qwen3-8b-agent-gpu50-latest',
    SanitizeProviderName('qwen3-8b-agent-gpu50:latest'));
  AssertEquals('abc', SanitizeProviderName('abc'));
  AssertEquals('a-b', SanitizeProviderName('a--b'));
end;

procedure TTestZReview.TestExpandTilde;
var
  Home: string;
begin
  Home := GetEnvironmentVariable('HOME');
  AssertEquals(Home, ExpandTildePath('~'));
  AssertEquals(Home + '/proj', ExpandTildePath('~/proj'));
  AssertEquals('/abs', ExpandTildePath('/abs'));
end;

procedure TTestZReview.TestParseOllamaTags;
var
  Tags: TStringList;
begin
  Tags := ParseOllamaListTags('NAME' + LineEnding + 'stub:latest' + LineEnding +
    'other:tag    7B' + LineEnding);
  try
    AssertEquals(2, Tags.Count);
    AssertEquals('stub:latest', Tags[0]);
    AssertEquals('other:tag', Tags[1]);
  finally
    Tags.Free;
  end;
end;

procedure TTestZReview.TestModelsToStop;
var
  Loaded, StopL: TStringList;
begin
  Loaded := TStringList.Create;
  try
    Loaded.Add('keep:latest');
    Loaded.Add('other:latest');
    StopL := ModelsToStop(Loaded, 'keep:latest');
    try
      AssertEquals(1, StopL.Count);
      AssertEquals('other:latest', StopL[0]);
    finally
      StopL.Free;
    end;
  finally
    Loaded.Free;
  end;
end;

procedure TTestZReview.TestMissingCwd;
var
  ErrT: string;
  Code: Integer;
begin
  AssertFalse(RunZeroReview('m', '/no/such/kp-cwd-dir-xyz', '', '', ErrT, Code));
  AssertEquals(ExitReviewFail, Code);
  AssertTrue(Pos('diretório não existe', ErrT) > 0);
end;

procedure TTestZReview.TestModelNotInList;
var
  ErrT: string;
  Code: Integer;
  StubDir, OldPath, Cwd: string;
begin
  Cwd := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-zr-cwd-' + IntToStr(GetProcessID);
  ForceDirectories(Cwd);
  StubDir := Cwd + '-bin';
  ForceDirectories(StubDir);
  WriteExec(IncludeTrailingPathDelimiter(StubDir) + 'ollama',
    '#!/bin/sh' + LineEnding +
    'if [ "$1" = "list" ]; then echo NAME; echo keep:latest; exit 0; fi' + LineEnding +
    'exit 0' + LineEnding);
  OldPath := KpGetenv('PATH');
  try
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    AssertFalse(RunZeroReview('missing:latest', Cwd, '', '', ErrT, Code));
    AssertEquals(ExitReviewFail, Code);
    AssertTrue(Pos('não está em', ErrT) > 0);
    AssertTrue(Pos('keep:latest', ErrT) > 0);
  finally
    KpSetEnv('PATH', OldPath);
    RemoveTestTree(Cwd);
    RemoveTestTree(StubDir);
  end;
end;

initialization
  RegisterTest(TTestZReview);
end.
