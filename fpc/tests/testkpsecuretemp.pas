unit testkpsecuretemp;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestKpSecureTemp = class(TTestCase)
  published
    procedure TestPrivateDirModeAndOwner;
    procedure TestTwoCallsGiveDifferentDirs;
    procedure TestPreexistingNameRetries;
    procedure TestRemoveDoesNotFollowSymlink;
    procedure TestRemoveNestedCloneLeavesOutsideTarget;
    procedure TestWritePrivateFileExclusive;
    procedure TestRemoveRefusesRootDotCwdAndForeignDir;
    procedure TestRemoveRefusesRegularFile;
    procedure TestRemoveRefusesSymlinkToPrivateDir;
    procedure TestRemoveDeletesDotfileDotdirDanglingAndLoop;
    procedure TestRemoveLockedSubdirReportsWithoutRaising;
    procedure TestMakeFailureClearsDir;
    procedure TestDefaultNameEndsWithSixteenHexDigits;
  end;

implementation

uses
  BaseUnix, kpsecuretemp;

function StatMode(const Path: string): LongWord;
var
  St: stat;
begin
  if FpLstat(Path, St) <> 0 then
    RaiseLastOSError;
  Result := St.st_mode and &777;
end;

function StatUid(const Path: string): Uid_t;
var
  St: stat;
begin
  if FpLstat(Path, St) <> 0 then
    RaiseLastOSError;
  Result := St.st_uid;
end;

procedure TTestKpSecureTemp.TestPrivateDirModeAndOwner;
var
  Dir, Err: string;
begin
  if not MakePrivateTempDir('kp-securetemp-test', Dir, Err) then
    Fail(Err);
  try
    AssertTrue((Dir <> '') and (Dir[1] = '/'));
    AssertEquals(&700, StatMode(Dir));
    AssertEquals(fpGetUID, StatUid(Dir));
  finally
    RemovePrivateTempDir(Dir);
  end;
end;

procedure TTestKpSecureTemp.TestTwoCallsGiveDifferentDirs;
var
  D1, D2, Err: string;
begin
  if not MakePrivateTempDir('kp-securetemp-test', D1, Err) then
    Fail(Err);
  if not MakePrivateTempDir('kp-securetemp-test', D2, Err) then
    Fail(Err);
  try
    AssertFalse(SameText(D1, D2));
  finally
    RemovePrivateTempDir(D1);
    RemovePrivateTempDir(D2);
  end;
end;

var
  GHookAttempt: Integer;
  GHookCollide: string;

function CollideNameHook(const Prefix: string): string;
begin
  GHookAttempt := GHookAttempt + 1;
  if GHookAttempt = 1 then
    Exit(GHookCollide);
  Result := IncludeTrailingPathDelimiter(GetTempDir) + Prefix + '.retry-' +
    IntToStr(GetProcessID) + '-' + IntToStr(GHookAttempt);
end;

procedure TTestKpSecureTemp.TestPreexistingNameRetries;
var
  Dir, Err: string;
  OldHook: TKpSecureTempNameGen;
begin
  GHookCollide := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-securetemp-collide-' +
    IntToStr(GetProcessID);
  AssertTrue(ForceDirectories(GHookCollide));
  GHookAttempt := 0;
  OldHook := KpSecureTempNameGen;
  KpSecureTempNameGen := @CollideNameHook;
  try
    if not MakePrivateTempDir('kp-securetemp-test', Dir, Err) then
      Fail(Err);
    AssertFalse(SameText(GHookCollide, Dir));
    AssertEquals(2, GHookAttempt);
  finally
    KpSecureTempNameGen := OldHook;
    RemovePrivateTempDir(Dir);
    RemoveDir(GHookCollide);
  end;
end;

procedure TTestKpSecureTemp.TestRemoveNestedCloneLeavesOutsideTarget;
var
  Dir, Err, OutsideDir, OutsideFile, Nested, LinkPath: string;
  St: TStringList;
  Info: stat;
begin
  { A symlink to a directory is the dangerous case: a walker that uses stat
    or RemoveTree follows it and deletes the outside tree. }
  OutsideDir := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-securetemp-outside-dir-' +
    IntToStr(GetProcessID);
  AssertTrue(ForceDirectories(OutsideDir));
  OutsideFile := IncludeTrailingPathDelimiter(OutsideDir) + 'keep.txt';
  St := TStringList.Create;
  try
    St.Text := 'outside-survives' + LineEnding;
    St.SaveToFile(OutsideFile);
  finally
    St.Free;
  end;
  if not MakePrivateTempDir('kp-gl-bare-', Dir, Err) then
    Fail(Err);
  try
    Nested := IncludeTrailingPathDelimiter(Dir) + 'repo.git/objects/xx/arquivo';
    AssertTrue(ForceDirectories(ExtractFileDir(Nested)));
    St := TStringList.Create;
    try
      St.Text := 'blob' + LineEnding;
      St.SaveToFile(Nested);
    finally
      St.Free;
    end;
    LinkPath := IncludeTrailingPathDelimiter(Dir) + 'repo.git/link-out-dir';
    if FpSymlink(PAnsiChar(OutsideDir), PAnsiChar(LinkPath)) <> 0 then
      RaiseLastOSError;
    RemovePrivateTempDir(Dir);
    AssertFalse('private dir remains', DirectoryExists(Dir));
    AssertFalse('nested blob remains', FileExists(Nested));
    AssertFalse('symlink remains', FileExists(LinkPath));
    AssertTrue('outside directory was removed', DirectoryExists(OutsideDir));
    if FpLstat(OutsideDir, Info) <> 0 then
      Fail('lstat outside directory: ' + OutsideDir);
    AssertEquals('outside path is no longer a directory', S_IFDIR, Info.st_mode and S_IFMT);
    AssertTrue('outside file was removed', FileExists(OutsideFile));
    St := TStringList.Create;
    try
      St.LoadFromFile(OutsideFile);
      AssertEquals('outside-survives', Trim(St.Text));
    finally
      St.Free;
    end;
    Dir := '';
  finally
    if Dir <> '' then
      RemovePrivateTempDir(Dir);
    DeleteFile(OutsideFile);
    RemoveDir(OutsideDir);
  end;
end;

procedure TTestKpSecureTemp.TestWritePrivateFileExclusive;
var
  Path, Err, Body: string;
begin
  Path := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-securetemp-excl-' +
    IntToStr(GetProcessID) + '.json';
  DeleteFile(Path);
  AssertTrue(Err, WritePrivateFileExclusive(Path, '{"ok":true}', Err));
  try
    AssertEquals(&600, StatMode(Path));
    Body := '';
    with TStringList.Create do
    try
      LoadFromFile(Path);
      Body := Text;
    finally
      Free;
    end;
    AssertEquals('{"ok":true}', Trim(Body));
    AssertFalse(WritePrivateFileExclusive(Path, 'x', Err));
    AssertTrue(Pos('already exists', Err) > 0);
  finally
    DeleteFile(Path);
  end;
end;

procedure TTestKpSecureTemp.TestRemoveDoesNotFollowSymlink;
var
  Dir, Err, Victim, LinkPath, InsideFile: string;
  St: TStringList;
begin
  Victim := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-securetemp-victim-' +
    IntToStr(GetProcessID);
  St := TStringList.Create;
  try
    St.Text := 'victim-content' + LineEnding;
    St.SaveToFile(Victim);
  finally
    St.Free;
  end;
  if not MakePrivateTempDir('kp-securetemp-rm', Dir, Err) then
    Fail(Err);
  try
    InsideFile := IncludeTrailingPathDelimiter(Dir) + 'inside.txt';
    St := TStringList.Create;
    try
      St.Text := 'inside' + LineEnding;
      St.SaveToFile(InsideFile);
    finally
      St.Free;
    end;
    LinkPath := IncludeTrailingPathDelimiter(Dir) + 'link-to-victim';
    if FpSymlink(PAnsiChar(Victim), PAnsiChar(LinkPath)) <> 0 then
      RaiseLastOSError;
    RemovePrivateTempDir(Dir);
    Dir := '';
    AssertTrue(FileExists(Victim));
    St := TStringList.Create;
    try
      St.LoadFromFile(Victim);
      AssertEquals('victim-content', Trim(St.Text));
    finally
      St.Free;
    end;
  finally
    if Dir <> '' then
      RemovePrivateTempDir(Dir);
    DeleteFile(Victim);
  end;
end;

procedure SaveLine(const Path, Line: string);
var
  St: TStringList;
begin
  St := TStringList.Create;
  try
    St.Text := Line + LineEnding;
    St.SaveToFile(Path);
  finally
    St.Free;
  end;
end;

procedure TTestKpSecureTemp.TestRemoveRefusesRootDotCwdAndForeignDir;
var
  Foreign, Sentinel, CwdSentinel: string;
begin
  Foreign := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-securetemp-foreign-' +
    IntToStr(GetProcessID);
  AssertTrue(ForceDirectories(Foreign));
  Sentinel := IncludeTrailingPathDelimiter(Foreign) + 'keep.txt';
  SaveLine(Sentinel, 'foreign-survives');
  CwdSentinel := IncludeTrailingPathDelimiter(GetCurrentDir) + 'kp-securetemp-cwd-sentinel-' +
    IntToStr(GetProcessID);
  SaveLine(CwdSentinel, 'cwd-survives');
  try
    RemovePrivateTempDir('/');
    RemovePrivateTempDir('.');
    RemovePrivateTempDir(GetCurrentDir);
    RemovePrivateTempDir(GetEnvironmentVariable('HOME'));
    RemovePrivateTempDir(Foreign);
    AssertTrue(FileExists(Sentinel));
    AssertTrue(FileExists(CwdSentinel));
    AssertTrue(DirectoryExists(Foreign));
    AssertTrue(DirectoryExists('/'));
  finally
    DeleteFile(CwdSentinel);
    DeleteFile(Sentinel);
    RemoveDir(Foreign);
  end;
end;

procedure TTestKpSecureTemp.TestRemoveRefusesRegularFile;
var
  Path: string;
begin
  Path := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-securetemp-file-' +
    IntToStr(GetProcessID);
  SaveLine(Path, 'file-survives');
  try
    RemovePrivateTempDir(Path);
    AssertTrue(FileExists(Path));
  finally
    DeleteFile(Path);
  end;
end;

procedure TTestKpSecureTemp.TestRemoveRefusesSymlinkToPrivateDir;
var
  Dir, Err, LinkPath: string;
  St: stat;
begin
  if not MakePrivateTempDir('kp-securetemp-test', Dir, Err) then
    Fail(Err);
  LinkPath := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-securetemp-link-' +
    IntToStr(GetProcessID);
  if FpSymlink(PAnsiChar(Dir), PAnsiChar(LinkPath)) <> 0 then
    RaiseLastOSError;
  try
    RemovePrivateTempDir(LinkPath);
    AssertTrue(DirectoryExists(Dir));
    if FpLstat(LinkPath, St) <> 0 then
      Fail('symlink was unlinked: ' + LinkPath);
    AssertEquals(S_IFLNK, St.st_mode and S_IFMT);
  finally
    FpUnlink(LinkPath);
    RemovePrivateTempDir(Dir);
  end;
end;

procedure TTestKpSecureTemp.TestRemoveDeletesDotfileDotdirDanglingAndLoop;
var
  Dir, Err, Hidden: string;
begin
  if not MakePrivateTempDir('kp-securetemp-test', Dir, Err) then
    Fail(Err);
  SaveLine(IncludeTrailingPathDelimiter(Dir) + '.shellcheckrc', 'dot');
  Hidden := IncludeTrailingPathDelimiter(Dir) + '.hidden';
  AssertTrue(ForceDirectories(Hidden));
  SaveLine(IncludeTrailingPathDelimiter(Hidden) + 'x', 'inside');
  if FpSymlink(PAnsiChar('missing-name'),
    PAnsiChar(IncludeTrailingPathDelimiter(Dir) + 'dangling')) <> 0 then
    RaiseLastOSError;
  if FpSymlink(PAnsiChar('.'),
    PAnsiChar(IncludeTrailingPathDelimiter(Dir) + 'loop')) <> 0 then
    RaiseLastOSError;
  RemovePrivateTempDir(Dir);
  AssertFalse(DirectoryExists(Dir));
end;

procedure TTestKpSecureTemp.TestRemoveLockedSubdirReportsWithoutRaising;
var
  Dir, Err, Locked, Inside, LogPath: string;
  Saved, LogFd: cint;
  Lines: TStringList;
begin
  if not MakePrivateTempDir('kp-securetemp-test', Dir, Err) then
    Fail(Err);
  Locked := IncludeTrailingPathDelimiter(Dir) + 'locked';
  if FpMkdir(PChar(Locked), &700) <> 0 then
    RaiseLastOSError;
  Inside := IncludeTrailingPathDelimiter(Locked) + 'keep.txt';
  SaveLine(Inside, 'locked');
  if fpChmod(PChar(Locked), &500) <> 0 then
    RaiseLastOSError;
  LogPath := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-securetemp-stderr-' +
    IntToStr(GetProcessID);
  DeleteFile(LogPath);
  LogFd := FpOpen(LogPath, O_CREAT or O_WRONLY or O_TRUNC, &600);
  if LogFd < 0 then
    RaiseLastOSError;
  Saved := FpDup(2);
  try
    if FpDup2(LogFd, 2) <> 2 then
      RaiseLastOSError;
    FpClose(LogFd);
    LogFd := -1;
    RemovePrivateTempDir(Dir);
    Flush(StdErr);
  finally
    if Saved >= 0 then
    begin
      FpDup2(Saved, 2);
      FpClose(Saved);
      Saved := -1;
    end;
    if LogFd >= 0 then
      FpClose(LogFd);
    fpChmod(PChar(Locked), &700);
  end;
  try
    AssertTrue(DirectoryExists(Dir));
    AssertTrue(FileExists(Inside));
    Lines := TStringList.Create;
    try
      Lines.LoadFromFile(LogPath);
      AssertTrue(Pos('failed', Lines.Text) > 0);
    finally
      Lines.Free;
    end;
  finally
    DeleteFile(LogPath);
    RemovePrivateTempDir(Dir);
  end;
end;

function FailNameHook(const Prefix: string): string;
begin
  Result := '/dev/null/kp-securetemp-fail';
end;

procedure TTestKpSecureTemp.TestMakeFailureClearsDir;
var
  Dir, Err: string;
  OldHook: TKpSecureTempNameGen;
  St: stat;
begin
  OldHook := KpSecureTempNameGen;
  KpSecureTempNameGen := @FailNameHook;
  try
    AssertFalse(MakePrivateTempDir('kp-securetemp-test', Dir, Err));
    AssertTrue(Err <> '');
    AssertEquals('', Dir);
    RemovePrivateTempDir(Dir);
  finally
    KpSecureTempNameGen := OldHook;
  end;
  if FpLstat('/dev/null', St) <> 0 then
    Fail('/dev/null missing after failed Make');
end;

{ The digit zero came out as #16: Trim cut it at the end of a path, and git clone then looked for a
  directory that does not exist, in 1 of 16 runs. The high digits are always zero, so this never passes
  by luck. }
procedure TTestKpSecureTemp.TestDefaultNameEndsWithSixteenHexDigits;
var
  Dir, Err, Hex: string;
  i: Integer;
begin
  if not MakePrivateTempDir('kp-securetemp-test', Dir, Err) then
    Fail(Err);
  try
    Hex := Copy(Dir, Length(Dir) - 15, 16);
    AssertEquals('.', Dir[Length(Dir) - 16]);
    for i := 1 to Length(Hex) do
      AssertTrue('byte ' + IntToStr(Ord(Hex[i])) + ' at ' + IntToStr(i), Hex[i] in ['0'..'9', 'a'..'f']);
  finally
    RemovePrivateTempDir(Dir);
  end;
end;

initialization
  RegisterTest(TTestKpSecureTemp);

end.
