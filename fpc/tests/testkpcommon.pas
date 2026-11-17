unit testkpcommon;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, kptesttmp;

type
  TTestKpCommon = class(TTestCase)
  published
    procedure TestResolveRepoRootHonorsKPRoot;
    procedure TestResolveRepoRootFromBinaryLayout;
    procedure TestResolveRepoRootFailClosedNoCwdFallback;
    procedure TestRunKpBinRecordsAbsolutePath;
    procedure TestRunKpBinKpReconEnvOverrideWinsOverRepo;
    procedure TestRunKpBinKpReconIgnoresPathWithoutOverride;
    procedure TestRunKpBinKpCodeReviewRecordsAbsolutePath;
    procedure TestRunKpBinKpCodeReviewEnvOverrideWinsOverRepo;
    procedure TestRunKpBinKpCodeReviewIgnoresPathWithoutOverride;
    procedure TestResolveKpBinKpCodeReviewRejectsRelativeOverride;
    procedure TestResolveKpBinKpReconRejectsRelativeOverride;
    procedure TestResolveKpBinRejectsRelativeOverride;
    procedure TestResolveKpBinRejectsDisallowedName;
    procedure TestBuildKpBinArgvCodeReviewInsertsSep;
    procedure TestBuildKpBinArgvReconNoSep;
    procedure TestLocateGoBinaryPrefersRepoOverPath;
    procedure TestJsonEscapeUtf8Atilde;
    procedure TestJsonEscapeSurrogatePairsAndControls;
    procedure TestRunCaptureRejectsCwdGitHijack;
    procedure TestRunCaptureExCat512KiB;
    procedure TestRunCaptureStreamsExAmplifyingFilter300KiB;
    procedure TestRunCaptureExStdinWriteTimeout;
    procedure TestRunKpBinFailureSurfacesErrMsg;
    procedure TestRunCaptureExSmallInputUnchanged;
    procedure TestRunCaptureExEmptyStdin;
  end;

implementation

uses
  BaseUnix, fpjson, jsonparser, kpcommon;

function JsonEscapeRoundTripBmpUtf8(const Raw: string): string;
var
  J: TJSONData;
begin
  J := GetJSON('"' + JsonEscape(Raw) + '"');
  try
    Result := UTF8Encode(TJSONString(J).AsString);
  finally
    J.Free;
  end;
end;

function Hex4At(const S: string; Start: Integer): Cardinal;
var
  i: Integer;
  D: Cardinal;
  C: Char;
begin
  Result := 0;
  for i := Start to Start + 3 do
  begin
    C := S[i];
    if (C >= '0') and (C <= '9') then
      D := Ord(C) - Ord('0')
    else if (C >= 'a') and (C <= 'f') then
      D := 10 + Ord(C) - Ord('a')
    else if (C >= 'A') and (C <= 'F') then
      D := 10 + Ord(C) - Ord('A')
    else
      D := 0;
    Result := (Result shl 4) or D;
  end;
end;

procedure AppendUtf8Codepoint(var OutS: string; CP: Cardinal);
begin
  if CP < $80 then
    OutS := OutS + Chr(CP)
  else if CP < $800 then
    OutS := OutS + Chr($C0 or (CP shr 6)) + Chr($80 or (CP and $3F))
  else if CP < $10000 then
    OutS := OutS + Chr($E0 or (CP shr 12)) + Chr($80 or ((CP shr 6) and $3F)) +
      Chr($80 or (CP and $3F))
  else
    OutS := OutS + Chr($F0 or (CP shr 18)) + Chr($80 or ((CP shr 12) and $3F)) +
      Chr($80 or ((CP shr 6) and $3F)) + Chr($80 or (CP and $3F));
end;

function DecodeJsonEscapedUtf8(const Escaped: string): string;
var
  i, Len, CP, CP2: Cardinal;
  C: Char;
begin
  Result := '';
  Len := Length(Escaped);
  i := 1;
  while i <= Len do
  begin
    C := Escaped[i];
    if C <> '\' then
    begin
      Result := Result + C;
      Inc(i);
      Continue;
    end;
    if i + 1 > Len then
      Break;
    C := Escaped[i + 1];
    case C of
      '"':
        begin
          Result := Result + '"';
          i := i + 2;
        end;
      '\':
        begin
          Result := Result + '\';
          i := i + 2;
        end;
      'n':
        begin
          Result := Result + #10;
          i := i + 2;
        end;
      'r':
        begin
          Result := Result + #13;
          i := i + 2;
        end;
      't':
        begin
          Result := Result + #9;
          i := i + 2;
        end;
      'u':
        begin
          if i + 5 > Len then
            Break;
          CP := Hex4At(Escaped, i + 2);
          i := i + 6;
          if (CP >= $D800) and (CP <= $DBFF) and (i + 5 <= Len) and (Escaped[i] = '\') and
            (Escaped[i + 1] = 'u') then
          begin
            CP2 := Hex4At(Escaped, i + 2);
            if (CP2 >= $DC00) and (CP2 <= $DFFF) then
            begin
              CP := $10000 + ((CP - $D800) shl 10) + (CP2 - $DC00);
              i := i + 6;
            end;
          end;
          AppendUtf8Codepoint(Result, CP);
        end;
    else
      begin
        Result := Result + C;
        i := i + 2;
      end;
    end;
  end;
end;

procedure WriteExecStub(const Path, Body: string);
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

procedure TTestKpCommon.TestResolveRepoRootHonorsKPRoot;
var
  OldRoot, Want, Got: string;
begin
  OldRoot := KpGetenv('KP_ROOT');
  Want := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-root-override-' + IntToStr(GetProcessID);
  try
    KpSetEnv('KP_ROOT', Want);
    Got := ResolveRepoRoot('/tmp/nowhere/kp_health');
    AssertEquals(ExpandFileName(Want), Got);
  finally
    KpSetEnv('KP_ROOT', OldRoot);
  end;
end;

procedure TTestKpCommon.TestResolveRepoRootFromBinaryLayout;
var
  OldRoot, FakeBin, Got, Want: string;
  SL: TStringList;
begin
  OldRoot := KpGetenv('KP_ROOT');
  Want := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-layout-' + IntToStr(GetProcessID);
  FakeBin := IncludeTrailingPathDelimiter(Want) + 'fpc' + DirectorySeparator + 'kp-health' +
    DirectorySeparator + 'kp_health';
  try
    KpSetEnv('KP_ROOT', '');
    ForceDirectories(ExtractFilePath(FakeBin));
    ForceDirectories(IncludeTrailingPathDelimiter(Want) + 'skills' + DirectorySeparator + 'stub');
    SL := TStringList.Create;
    try
      SL.Text := '# stub' + LineEnding;
      SL.SaveToFile(IncludeTrailingPathDelimiter(Want) + 'skills' + DirectorySeparator + 'stub' +
        DirectorySeparator + 'SKILL.md');
    finally
      SL.Free;
    end;
    Got := ResolveRepoRoot(FakeBin);
    AssertEquals(ExpandFileName(Want), Got);
  finally
    KpSetEnv('KP_ROOT', OldRoot);
    RemoveTestTree(Want);
  end;
end;

procedure TTestKpCommon.TestResolveRepoRootFailClosedNoCwdFallback;
var
  OldRoot, OldCwd, Got: string;
begin
  OldRoot := KpGetenv('KP_ROOT');
  OldCwd := GetCurrentDir;
  try
    KpSetEnv('KP_ROOT', '');
    SetCurrentDir('/tmp');
    Got := ResolveRepoRoot('/tmp/nowhere/kp_health');
    AssertEquals('must not fall back to CWD', '', Got);
    AssertFalse('must not return current directory', CompareText(Got, GetCurrentDir) = 0);
    AssertTrue('operator hint must mention KP_ROOT', Pos('KP_ROOT', ResolveRepoRootErrMsg) > 0);
  finally
    SetCurrentDir(OldCwd);
    KpSetEnv('KP_ROOT', OldRoot);
  end;
end;

procedure TTestKpCommon.TestRunKpBinRecordsAbsolutePath;
var
  Root, StubDir, OldRoot, OldPath, Native, AbsPath, Combined, ErrMsg: string;
  Code: Integer;
begin
  OldRoot := KpGetenv('KP_ROOT');
  OldPath := KpGetenv('PATH');
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-runkpbin-' + IntToStr(GetProcessID);
  StubDir := Root + '-path';
  Native := IncludeTrailingPathDelimiter(Root) + 'go' + DirectorySeparator + 'kp-recon' +
    DirectorySeparator + 'kp-recon';
  try
    ForceDirectories(ExtractFilePath(Native));
    WriteExecStub(Native, '#!/bin/sh' + LineEnding + 'echo recon-ok' + LineEnding + 'exit 0' + LineEnding);
    ForceDirectories(StubDir);
    WriteExecStub(IncludeTrailingPathDelimiter(StubDir) + 'kp-recon',
      '#!/bin/sh' + LineEnding + 'echo wrong-bin' + LineEnding + 'exit 9' + LineEnding);
    KpSetEnv('KP_ROOT', Root);
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    AssertTrue(RunKpBin('kp-recon', '/tmp/fake/kp_health', 'KP_RECON_BIN', ['127.0.0.1'], 5000,
      AbsPath, Combined, Code, ErrMsg));
    AssertTrue(PathIsAbsolute(AbsPath));
    AssertEquals(ExpandFileName(Native), AbsPath);
    AssertEquals(0, Code);
    AssertTrue('kp-recon stub output', Pos('recon-ok', Combined) > 0);
  finally
    KpSetEnv('KP_ROOT', OldRoot);
    KpSetEnv('PATH', OldPath);
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
  end;
end;

procedure TTestKpCommon.TestRunKpBinKpReconEnvOverrideWinsOverRepo;
var
  Root, OverrideBin, RepoBin, OldRoot, OldOverride, AbsPath, Combined, ErrMsg: string;
  Code: Integer;
begin
  OldRoot := KpGetenv('KP_ROOT');
  OldOverride := KpGetenv('KP_RECON_BIN');
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-recon-override-' + IntToStr(GetProcessID);
  RepoBin := IncludeTrailingPathDelimiter(Root) + 'go' + DirectorySeparator + 'kp-recon' +
    DirectorySeparator + 'kp-recon';
  OverrideBin := IncludeTrailingPathDelimiter(Root) + 'override-kp-recon';
  try
    ForceDirectories(ExtractFilePath(RepoBin));
    WriteExecStub(RepoBin, '#!/bin/sh' + LineEnding + 'echo repo-recon' + LineEnding + 'exit 0' +
      LineEnding);
    WriteExecStub(OverrideBin, '#!/bin/sh' + LineEnding + 'echo override-recon' + LineEnding +
      'exit 0' + LineEnding);
    KpSetEnv('KP_ROOT', Root);
    KpSetEnv('KP_RECON_BIN', OverrideBin);
    AssertTrue(RunKpBin('kp-recon', '/tmp/fake/kp_health', 'KP_RECON_BIN', ['127.0.0.1'], 5000,
      AbsPath, Combined, Code, ErrMsg));
    AssertEquals(ExpandFileName(OverrideBin), AbsPath);
    AssertEquals(0, Code);
    AssertTrue('override output wins', Pos('override-recon', Combined) > 0);
  finally
    KpSetEnv('KP_ROOT', OldRoot);
    KpSetEnv('KP_RECON_BIN', OldOverride);
    RemoveTestTree(Root);
  end;
end;

procedure TTestKpCommon.TestRunKpBinKpReconIgnoresPathWithoutOverride;
var
  Root, StubDir, RepoBin, OldRoot, OldPath, OldOverride, AbsPath, Combined, ErrMsg: string;
  Code: Integer;
begin
  OldRoot := KpGetenv('KP_ROOT');
  OldPath := KpGetenv('PATH');
  OldOverride := KpGetenv('KP_RECON_BIN');
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-recon-nopath-' + IntToStr(GetProcessID);
  StubDir := Root + '-path';
  RepoBin := IncludeTrailingPathDelimiter(Root) + 'go' + DirectorySeparator + 'kp-recon' +
    DirectorySeparator + 'kp-recon';
  try
    ForceDirectories(ExtractFilePath(RepoBin));
    WriteExecStub(RepoBin, '#!/bin/sh' + LineEnding + 'echo repo-recon' + LineEnding + 'exit 0' +
      LineEnding);
    ForceDirectories(StubDir);
    WriteExecStub(IncludeTrailingPathDelimiter(StubDir) + 'kp-recon',
      '#!/bin/sh' + LineEnding + 'echo path-hijack' + LineEnding + 'exit 9' + LineEnding);
    KpSetEnv('KP_ROOT', Root);
    KpSetEnv('KP_RECON_BIN', '');
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    AssertTrue(RunKpBin('kp-recon', '/tmp/fake/kp_health', 'KP_RECON_BIN', ['127.0.0.1'], 5000,
      AbsPath, Combined, Code, ErrMsg));
    AssertEquals(ExpandFileName(RepoBin), AbsPath);
    AssertEquals(0, Code);
    AssertTrue('PATH stub must not run', Pos('path-hijack', Combined) = 0);
    AssertTrue('repo native runs', Pos('repo-recon', Combined) > 0);
  finally
    KpSetEnv('KP_ROOT', OldRoot);
    KpSetEnv('KP_RECON_BIN', OldOverride);
    KpSetEnv('PATH', OldPath);
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
  end;
end;

procedure TTestKpCommon.TestRunKpBinKpCodeReviewRecordsAbsolutePath;
var
  Root, StubDir, OldRoot, OldPath, Native, AbsPath, Combined, ErrMsg: string;
  Code: Integer;
begin
  OldRoot := KpGetenv('KP_ROOT');
  OldPath := KpGetenv('PATH');
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-runkpbin-cr-' + IntToStr(GetProcessID);
  StubDir := Root + '-path';
  Native := IncludeTrailingPathDelimiter(Root) + 'fpc' + DirectorySeparator + 'kp-code-review' +
    DirectorySeparator + 'kp_code_review';
  try
    ForceDirectories(ExtractFilePath(Native));
    WriteExecStub(Native, '#!/bin/sh' + LineEnding + 'echo code-review-ok' + LineEnding + 'exit 0' +
      LineEnding);
    ForceDirectories(StubDir);
    WriteExecStub(IncludeTrailingPathDelimiter(StubDir) + 'kp-code-review',
      '#!/bin/sh' + LineEnding + 'echo wrong-bin' + LineEnding + 'exit 9' + LineEnding);
    KpSetEnv('KP_ROOT', Root);
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    AssertTrue(RunKpBin('kp-code-review', '/tmp/fake/kp_health', 'KP_CODE_REVIEW_BIN', ['scanme.txt'],
      5000, AbsPath, Combined, Code, ErrMsg));
    AssertTrue(PathIsAbsolute(AbsPath));
    AssertEquals(ExpandFileName(Native), AbsPath);
    AssertEquals(0, Code);
    AssertTrue('kp-code-review stub output', Pos('code-review-ok', Combined) > 0);
  finally
    KpSetEnv('KP_ROOT', OldRoot);
    KpSetEnv('PATH', OldPath);
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
  end;
end;

procedure TTestKpCommon.TestRunKpBinKpCodeReviewEnvOverrideWinsOverRepo;
var
  Root, OverrideBin, RepoBin, OldRoot, OldOverride, AbsPath, Combined, ErrMsg: string;
  Code: Integer;
begin
  OldRoot := KpGetenv('KP_ROOT');
  OldOverride := KpGetenv('KP_CODE_REVIEW_BIN');
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-code-review-override-' +
    IntToStr(GetProcessID);
  RepoBin := IncludeTrailingPathDelimiter(Root) + 'fpc' + DirectorySeparator + 'kp-code-review' +
    DirectorySeparator + 'kp_code_review';
  OverrideBin := IncludeTrailingPathDelimiter(Root) + 'override-kp-code-review';
  try
    ForceDirectories(ExtractFilePath(RepoBin));
    WriteExecStub(RepoBin, '#!/bin/sh' + LineEnding + 'echo repo-code-review' + LineEnding + 'exit 0' +
      LineEnding);
    WriteExecStub(OverrideBin, '#!/bin/sh' + LineEnding + 'echo override-code-review' + LineEnding +
      'exit 0' + LineEnding);
    KpSetEnv('KP_ROOT', Root);
    KpSetEnv('KP_CODE_REVIEW_BIN', OverrideBin);
    AssertTrue(RunKpBin('kp-code-review', '/tmp/fake/kp_health', 'KP_CODE_REVIEW_BIN',
      ['scanme.txt'], 5000, AbsPath, Combined, Code, ErrMsg));
    AssertEquals(ExpandFileName(OverrideBin), AbsPath);
    AssertEquals(0, Code);
    AssertTrue('override output wins', Pos('override-code-review', Combined) > 0);
  finally
    KpSetEnv('KP_ROOT', OldRoot);
    KpSetEnv('KP_CODE_REVIEW_BIN', OldOverride);
    RemoveTestTree(Root);
  end;
end;

procedure TTestKpCommon.TestRunKpBinKpCodeReviewIgnoresPathWithoutOverride;
var
  Root, StubDir, RepoBin, OldRoot, OldPath, OldOverride, AbsPath, Combined, ErrMsg: string;
  Code: Integer;
begin
  OldRoot := KpGetenv('KP_ROOT');
  OldPath := KpGetenv('PATH');
  OldOverride := KpGetenv('KP_CODE_REVIEW_BIN');
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-code-review-nopath-' +
    IntToStr(GetProcessID);
  StubDir := Root + '-path';
  RepoBin := IncludeTrailingPathDelimiter(Root) + 'fpc' + DirectorySeparator + 'kp-code-review' +
    DirectorySeparator + 'kp_code_review';
  try
    ForceDirectories(ExtractFilePath(RepoBin));
    WriteExecStub(RepoBin, '#!/bin/sh' + LineEnding + 'echo repo-code-review' + LineEnding + 'exit 0' +
      LineEnding);
    ForceDirectories(StubDir);
    WriteExecStub(IncludeTrailingPathDelimiter(StubDir) + 'kp-code-review',
      '#!/bin/sh' + LineEnding + 'echo path-hijack' + LineEnding + 'exit 9' + LineEnding);
    KpSetEnv('KP_ROOT', Root);
    KpSetEnv('KP_CODE_REVIEW_BIN', '');
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    AssertTrue(RunKpBin('kp-code-review', '/tmp/fake/kp_health', 'KP_CODE_REVIEW_BIN',
      ['scanme.txt'], 5000, AbsPath, Combined, Code, ErrMsg));
    AssertEquals(ExpandFileName(RepoBin), AbsPath);
    AssertEquals(0, Code);
    AssertTrue('PATH stub must not run', Pos('path-hijack', Combined) = 0);
    AssertTrue('repo native runs', Pos('repo-code-review', Combined) > 0);
  finally
    KpSetEnv('KP_ROOT', OldRoot);
    KpSetEnv('KP_CODE_REVIEW_BIN', OldOverride);
    KpSetEnv('PATH', OldPath);
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
  end;
end;

procedure TTestKpCommon.TestResolveKpBinKpCodeReviewRejectsRelativeOverride;
var
  AbsPath, ErrMsg: string;
begin
  KpSetEnv('KP_CODE_REVIEW_BIN', 'relative/kp-code-review');
  try
    AssertFalse(ResolveKpBinPath('kp-code-review', '/tmp/x', 'KP_CODE_REVIEW_BIN', AbsPath, ErrMsg));
    AssertTrue(Pos('absoluto', ErrMsg) > 0);
  finally
    KpSetEnv('KP_CODE_REVIEW_BIN', '');
  end;
end;

procedure TTestKpCommon.TestResolveKpBinKpReconRejectsRelativeOverride;
var
  AbsPath, ErrMsg: string;
begin
  KpSetEnv('KP_RECON_BIN', 'relative/kp-recon');
  try
    AssertFalse(ResolveKpBinPath('kp-recon', '/tmp/x', 'KP_RECON_BIN', AbsPath, ErrMsg));
    AssertTrue(Pos('absoluto', ErrMsg) > 0);
  finally
    KpSetEnv('KP_RECON_BIN', '');
  end;
end;

procedure TTestKpCommon.TestResolveKpBinRejectsRelativeOverride;
var
  AbsPath, ErrMsg: string;
begin
  KpSetEnv('KP_REDACT_BIN', 'relative/kp-redact');
  try
    AssertFalse(ResolveKpBinPath('kp-recon', '/tmp/x', 'KP_REDACT_BIN', AbsPath, ErrMsg));
    AssertTrue(Pos('absoluto', ErrMsg) > 0);
  finally
    KpSetEnv('KP_REDACT_BIN', '');
  end;
end;

procedure TTestKpCommon.TestResolveKpBinRejectsDisallowedName;
var
  AbsPath, ErrMsg: string;
begin
  AssertFalse(ResolveKpBinPath('kp-evil', '/tmp/x', '', AbsPath, ErrMsg));
  AssertTrue(Pos('allowlist', ErrMsg) > 0);
end;

procedure TTestKpCommon.TestBuildKpBinArgvCodeReviewInsertsSep;
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    BuildKpBinArgv('kp-code-review', ['/tmp/x'], SL);
    AssertEquals(2, SL.Count);
    AssertEquals('--', SL[0]);
    AssertEquals('/tmp/x', SL[1]);
    BuildKpBinArgv('kp-code-review', ['--foo', '/tmp/x'], SL);
    AssertEquals(3, SL.Count);
    AssertEquals('--foo', SL[0]);
    AssertEquals('--', SL[1]);
    AssertEquals('/tmp/x', SL[2]);
  finally
    SL.Free;
  end;
end;

procedure TTestKpCommon.TestBuildKpBinArgvReconNoSep;
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    BuildKpBinArgv('kp-recon', ['10.0.0.1'], SL);
    AssertEquals(1, SL.Count);
    AssertEquals('10.0.0.1', SL[0]);
  finally
    SL.Free;
  end;
end;

procedure TTestKpCommon.TestJsonEscapeSurrogatePairsAndControls;
var
  Grin, Pile, NaoUtf8, Escaped: string;
begin
  Grin := Chr($F0) + Chr($9F) + Chr($98) + Chr($80);
  Escaped := JsonEscape(Grin);
  AssertEquals('\ud83d\ude00', Escaped);
  AssertEquals(Grin, DecodeJsonEscapedUtf8(Escaped));

  Pile := Chr($F0) + Chr($9F) + Chr($92) + Chr($A9);
  Escaped := JsonEscape(Pile);
  AssertEquals('\ud83d\udca9', Escaped);
  AssertEquals(Pile, DecodeJsonEscapedUtf8(Escaped));

  NaoUtf8 := 'n' + Chr($C3) + Chr($A3) + 'o';
  Escaped := JsonEscape(NaoUtf8);
  AssertTrue(Pos('\u00e3', Escaped) > 0);
  AssertEquals(NaoUtf8, JsonEscapeRoundTripBmpUtf8(NaoUtf8));
  AssertEquals(NaoUtf8, DecodeJsonEscapedUtf8(Escaped));

  AssertEquals('\u0001', JsonEscape(#1));
  AssertEquals('\t', JsonEscape(#9));
  AssertEquals('\n', JsonEscape(#10));
  AssertEquals('\r', JsonEscape(#13));
  AssertEquals('\"quoted\"', JsonEscape('"quoted"'));
  AssertEquals('plain ascii 123', JsonEscape('plain ascii 123'));
  AssertEquals('line\nbreak', JsonEscape('line'#10'break'));
end;

procedure TTestKpCommon.TestJsonEscapeUtf8Atilde;
var
  NaoUtf8, Escaped: string;
begin
  NaoUtf8 := 'n' + Chr($C3) + Chr($A3) + 'o';
  Escaped := JsonEscape(NaoUtf8);
  AssertTrue(Pos('\u00e3', Escaped) > 0);
  AssertEquals(0, Pos(Chr($E3), Escaped));
  AssertEquals('\"quoted\"', JsonEscape('"quoted"'));
  AssertEquals('line\nbreak', JsonEscape('line'#10'break'));
end;

function UnixCatExe: string;
begin
  Result := Which('cat');
  if Result = '' then
    Result := '/bin/cat';
end;

function UnixPython3Exe: string;
begin
  Result := Which('python3');
  if Result = '' then
    Result := '/usr/bin/python3';
end;

function RepeatChar(C: Char; N: Integer): string;
var
  i: Integer;
begin
  Result := '';
  for i := 1 to N do
    Result := Result + C;
end;

procedure TTestKpCommon.TestRunCaptureExCat512KiB;
const
  N = 512 * 1024;
var
  Payload, OutS: string;
  Code: Integer;
  Cat: string;
begin
  Cat := UnixCatExe;
  if not FileExists(Cat) then
    Exit;
  Payload := RepeatChar('x', N);
  AssertTrue(RunCaptureEx(Cat, [], 120000, Payload, OutS, Code));
  AssertEquals(0, Code);
  AssertEquals(N, Length(OutS));
  AssertEquals(Payload, OutS);
end;

procedure TTestKpCommon.TestRunCaptureStreamsExAmplifyingFilter300KiB;
const
  N = 300 * 1024;
var
  Payload, OutS, ErrS: string;
  Code: Integer;
  Py: string;
begin
  Py := UnixPython3Exe;
  if not FileExists(Py) then
    Exit;
  Payload := RepeatChar('y', N);
  AssertTrue(RunCaptureStreamsEx(Py,
    ['-c', 'import sys; d=sys.stdin.buffer.read(); sys.stdout.buffer.write(d+d)'],
    120000, Payload, '', OutS, ErrS, Code));
  AssertEquals(0, Code);
  AssertEquals(N * 2, Length(OutS));
end;

procedure TTestKpCommon.TestRunCaptureExStdinWriteTimeout;
var
  OutS: string;
  Code: Integer;
  SleepBin: string;
  T0: QWord;
begin
  SleepBin := Which('sleep');
  if SleepBin = '' then
    SleepBin := '/bin/sleep';
  if not FileExists(SleepBin) then
    Exit;
  T0 := GetTickCount64;
  AssertFalse(RunCaptureEx(SleepBin, ['30'], 2000, 'fill-pipe', OutS, Code));
  AssertEquals(124, Code);
  AssertEquals('timeout', OutS);
  if GetTickCount64 - T0 >= 10000 then
    Fail('must return within a few seconds, not hang until sleep ends');
end;

procedure TTestKpCommon.TestRunKpBinFailureSurfacesErrMsg;
var
  Stub, OldOverride, AbsPath, Combined, ErrMsg: string;
  Code: Integer;
begin
  OldOverride := KpGetenv('KP_CODE_REVIEW_BIN');
  Stub := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-cr-fail-' + IntToStr(GetProcessID);
  try
    WriteExecStub(Stub, '#!/bin/sh' + LineEnding +
      'echo "cthreads regression stub" >&2' + LineEnding + 'exit 211' + LineEnding);
    KpSetEnv('KP_CODE_REVIEW_BIN', Stub);
    AssertFalse(RunKpBin('kp-code-review', '/tmp/fake/kp_health', 'KP_CODE_REVIEW_BIN',
      ['/tmp/scanme.py'], 5000, AbsPath, Combined, Code, ErrMsg));
    AssertEquals(211, Code);
    AssertTrue('stderr snippet in ErrMsg', Pos('cthreads regression stub', ErrMsg) > 0);
    AssertTrue('rc in ErrMsg', Pos('rc=211', ErrMsg) > 0);
    AssertTrue('file in ErrMsg', Pos('scanme.py', ErrMsg) > 0);
  finally
    KpSetEnv('KP_CODE_REVIEW_BIN', OldOverride);
    RemoveTestTree(Stub);
  end;
end;

procedure TTestKpCommon.TestRunCaptureExSmallInputUnchanged;
var
  OutS: string;
  Code: Integer;
  Cat: string;
begin
  Cat := UnixCatExe;
  if not FileExists(Cat) then
    Exit;
  AssertTrue(RunCaptureEx(Cat, [], 30000, 'hello', OutS, Code));
  AssertEquals(0, Code);
  AssertEquals('hello', OutS);
end;

procedure TTestKpCommon.TestRunCaptureExEmptyStdin;
var
  OutS: string;
  Code: Integer;
begin
  AssertTrue(RunCaptureEx('/bin/true', [], 30000, '', OutS, Code));
  AssertEquals(0, Code);
  AssertEquals('', OutS);
end;

procedure TTestKpCommon.TestRunCaptureRejectsCwdGitHijack;
var
  HijackDir, Marker, OldCwd, Combined: string;
  Code: Integer;
begin
  OldCwd := GetCurrentDir;
  HijackDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-git-hijack-' +
    IntToStr(GetProcessID);
  Marker := IncludeTrailingPathDelimiter(HijackDir) + 'cwd-git-ran.marker';
  try
    ForceDirectories(HijackDir);
    WriteExecStub(IncludeTrailingPathDelimiter(HijackDir) + 'git',
      '#!/bin/sh' + LineEnding + 'touch ' + Marker + LineEnding + 'echo fake-git' + LineEnding +
      'exit 0' + LineEnding);
    SetCurrentDir(HijackDir);
    AssertTrue(RunCapture('git', ['--version'], 30000, Combined, Code));
    AssertEquals(0, Code);
    AssertTrue('real git output', Pos('git version', Combined) > 0);
    AssertFalse('cwd git stub must not run', FileExists(Marker));
  finally
    SetCurrentDir(OldCwd);
    if FileExists(Marker) then
      DeleteFile(Marker);
    if FileExists(IncludeTrailingPathDelimiter(HijackDir) + 'git') then
      DeleteFile(IncludeTrailingPathDelimiter(HijackDir) + 'git');
    if DirectoryExists(HijackDir) then
      RemoveDir(HijackDir);
  end;
end;

procedure TTestKpCommon.TestLocateGoBinaryPrefersRepoOverPath;
var
  Root, StubDir, OldRoot, OldPath, RepoBin, PathBin, Got: string;
begin
  OldRoot := KpGetenv('KP_ROOT');
  OldPath := KpGetenv('PATH');
  Root := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-locatego-' + IntToStr(GetProcessID);
  StubDir := Root + '-path';
  RepoBin := IncludeTrailingPathDelimiter(Root) + 'go' + DirectorySeparator + 'kp-redact' +
    DirectorySeparator + 'kp-redact';
  PathBin := IncludeTrailingPathDelimiter(StubDir) + 'kp-redact';
  try
    ForceDirectories(ExtractFilePath(RepoBin));
    WriteExecStub(RepoBin, '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
    ForceDirectories(StubDir);
    WriteExecStub(PathBin, '#!/bin/sh' + LineEnding + 'exit 0' + LineEnding);
    KpSetEnv('KP_ROOT', Root);
    KpSetEnv('KP_REDACT_BIN', '');
    KpSetEnv('PATH', StubDir + PathSeparator + OldPath);
    Got := LocateGoBinary('kp-redact', 'KP_REDACT_BIN', Root, '/tmp/fake/kp_health');
    AssertEquals(ExpandFileName(RepoBin), ExpandFileName(Got));
  finally
    KpSetEnv('KP_ROOT', OldRoot);
    KpSetEnv('PATH', OldPath);
    RemoveTestTree(Root);
    RemoveTestTree(StubDir);
  end;
end;

initialization
  RegisterTest(TTestKpCommon);

end.
