unit kpsecuretemp;

{$mode objfpc}{$H+}

{ Private mode-0700 temp directories for prompt files (issue #278). }

interface

uses
  Classes, SysUtils;

type
  TKpSecureTempNameGen = function(const Prefix: string): string;

var
  KpSecureTempNameGen: TKpSecureTempNameGen = nil;

function MakePrivateTempDir(const Prefix: string; out Dir, Err: string): Boolean;
procedure RemovePrivateTempDir(const Dir: string);
{ A file this process writes for another process to read (the harness evidence file for kp-otel).
  It is removed on TERM, INT or HUP, like the private dirs; a normal exit leaves it for its reader. }
procedure KpRegisterLiveFile(const Path: string);
{ Create Path exclusively with mode 0600 (Unix). Fails if the file already exists. }
function WritePrivateFileExclusive(const Path, Content: string; out Err: string): Boolean;

implementation

uses
{$IFDEF UNIX}
  BaseUnix;
{$ENDIF}

var
  GRandomized: Boolean = False;
  { dev:ino of directories this process created with FpMkdir. Recorded before
    VerifyPrivateDir so a failed verify can still remove that directory. }
  GCreated: TStringList = nil;
  { Paths of the private dirs this process still holds (not yet removed). A TERM, INT or HUP
    skips the finally blocks, so the signal handler below removes these before the process dies. }
  GLivePaths: TStringList = nil;
  GLiveFiles: TStringList = nil;

procedure EnsureRandomized;
begin
  if not GRandomized then
  begin
    Randomize;
    GRandomized := True;
  end;
end;

function DefaultTempDirName(const Prefix: string): string;
var
  N: UInt64;
  i: Integer;
  Hex: string;
const
  HexDigits = '0123456789abcdef';
begin
  EnsureRandomized;
  N := UInt64(Random(MaxInt)) xor UInt64(GetProcessID) xor
    UInt64(Trunc(Now * 86400000));
  Hex := '';
  for i := 0 to 15 do
  begin
    Hex := HexDigits[(N and 15) + 1] + Hex; { a string counts from 1 }
    N := N shr 4;
  end;
  Result := IncludeTrailingPathDelimiter(GetTempDir) + Prefix + '.' + Hex;
end;

function NextTempDirName(const Prefix: string): string;
begin
  if Assigned(KpSecureTempNameGen) then
    Result := KpSecureTempNameGen(Prefix)
  else
    Result := DefaultTempDirName(Prefix);
end;

{$IFDEF UNIX}
{$PUSH}
{$WARN SYMBOL_PLATFORM OFF}
const
  KpErrExist = 17; { POSIX EEXIST on Linux }
  { faAnyFile omits faSymLink (1024 here, not $40). A dangling link would
    stay behind and rmdir would fail. }
  KpFaSymLink = faSymLink;
{$POP}

function PrivatePathIsAbsolute(const P: string): Boolean;
begin
{$IFDEF UNIX}
  Result := (P <> '') and (P[1] = PathDelim);
{$ELSE}
  Result := (Length(P) >= 2) and (P[2] = ':') and (P[1] in ['A'..'Z', 'a'..'z']);
{$ENDIF}
end;

function DirKey(const St: stat): string;
begin
  Result := IntToStr(Int64(St.st_dev)) + ':' + IntToStr(Int64(St.st_ino));
end;

procedure KpRegisterLiveFile(const Path: string);
begin
  if (GLiveFiles <> nil) and (Trim(Path) <> '') then
    GLiveFiles.Add(ExpandFileName(Path));
end;

procedure RememberCreated(const Dir: string);
var
  St: stat;
begin
  if GLivePaths <> nil then
    GLivePaths.Add(ExpandFileName(ExcludeTrailingPathDelimiter(Dir)));
  if GCreated = nil then
    Exit;
  if FpLstat(Dir, St) <> 0 then
    Exit;
  if (St.st_mode and S_IFMT) <> S_IFDIR then
    Exit;
  GCreated.Add(DirKey(St));
end;

function MayRemovePrivateTempDir(const Dir: string; out Why: string): Boolean;
var
  D, Home, Cwd: string;
  St: stat;
begin
  Result := False;
  D := ExcludeTrailingPathDelimiter(Dir);
  if (Dir = '/') or (Dir = '.') or (D = '') or (D = '.') or (D = '..') or (D = '~') or
    (Pos(PathDelim, D) = 0) then
  begin
    Why := 'not an absolute private temp path';
    Exit;
  end;
  if not PrivatePathIsAbsolute(D) then
  begin
    Why := 'relative path';
    Exit;
  end;
  Home := ExcludeTrailingPathDelimiter(GetEnvironmentVariable('HOME'));
  if (Home <> '') and (D = Home) then
  begin
    Why := 'home';
    Exit;
  end;
  Cwd := ExcludeTrailingPathDelimiter(ExpandFileName(GetCurrentDir));
  if D = Cwd then
  begin
    Why := 'cwd';
    Exit;
  end;
  if FpLstat(D, St) <> 0 then
  begin
    Why := 'lstat failed';
    Exit;
  end;
  if (St.st_mode and S_IFMT) <> S_IFDIR then
  begin
    Why := 'not a real directory';
    Exit;
  end;
  if St.st_uid <> fpGetUID then
  begin
    Why := 'not owned by us';
    Exit;
  end;
  if (GCreated = nil) or (GCreated.IndexOf(DirKey(St)) < 0) then
  begin
    Why := 'not created by MakePrivateTempDir in this process';
    Exit;
  end;
  Result := True;
end;

function VerifyPrivateDir(const Dir: string): Boolean;
var
  St: stat;
begin
  if FpLstat(Dir, St) <> 0 then
    Exit(False);
  if (St.st_mode and S_IFMT) <> S_IFDIR then
    Exit(False);
  if St.st_uid <> fpGetUID then
    Exit(False);
  if (St.st_mode and &777) <> &700 then
    Exit(False);
  Result := True;
end;

function TryMkPrivateDir(const Dir: string; out Err: string): Boolean;
begin
  if FpMkdir(PChar(Dir), &700) = 0 then
  begin
    RememberCreated(Dir);
    if VerifyPrivateDir(Dir) then
      Exit(True);
    RemovePrivateTempDir(Dir);
    Err := 'temp dir failed verification after mkdir';
    Exit(False);
  end;
  if Errno = KpErrExist then
  begin
    Err := '';
    Exit(False);
  end;
  Err := SysErrorMessage(Errno);
  Result := False;
end;
{$ENDIF}

function MakePrivateTempDir(const Prefix: string; out Dir, Err: string): Boolean;
var
  Attempt: Integer;
  P: string;
begin
  Dir := '';
  Err := '';
  P := Trim(Prefix);
  if P = '' then
    P := 'kp-temp';
  for Attempt := 1 to 32 do
  begin
    Dir := NextTempDirName(P);
{$IFDEF UNIX}
    if TryMkPrivateDir(Dir, Err) then
    begin
      Dir := ExpandFileName(Dir);
      Exit(True);
    end;
    if Err <> '' then
    begin
      Dir := '';
      Exit(False);
    end;
{$ELSE}
    { Best effort on non-Unix: CreateDir without the same ownership guarantees. }
    if CreateDir(Dir) then
    begin
      if DirectoryExists(Dir) then
      begin
        Dir := ExpandFileName(Dir);
        Exit(True);
      end;
      Err := 'CreateDir succeeded but directory missing';
      Dir := '';
      Exit(False);
    end;
    if DirectoryExists(Dir) then
      Continue;
    Err := 'CreateDir failed for ' + Dir;
    Dir := '';
    Exit(False);
{$ENDIF}
  end;
  Dir := '';
  Err := 'could not allocate private temp dir after 32 attempts';
  Result := False;
end;

function WritePrivateFileExclusive(const Path, Content: string; out Err: string): Boolean;
{$IFDEF UNIX}
var
  fd: cint;
  N: ssize_t;
{$ENDIF}
begin
  Result := False;
  Err := '';
  if Trim(Path) = '' then
  begin
    Err := 'empty path';
    Exit;
  end;
{$IFDEF UNIX}
  fd := fpOpen(Path, O_WRONLY or O_CREAT or O_EXCL, S_IRUSR or S_IWUSR);
  if fd < 0 then
  begin
    if fpGetErrno = KpErrExist then
      Err := 'file already exists: ' + Path
    else
      Err := 'could not create ' + Path;
    Exit;
  end;
  try
    if Length(Content) > 0 then
    begin
      N := fpWrite(fd, Content[1], Length(Content));
      if N <> Length(Content) then
      begin
        Err := 'short write to ' + Path;
        Exit;
      end;
    end;
    Result := True;
  finally
    fpClose(fd);
  end;
{$ELSE}
  if FileExists(Path) then
  begin
    Err := 'file already exists: ' + Path;
    Exit;
  end;
  try
    with TStringList.Create do
    try
      Text := Content;
      SaveToFile(Path);
    finally
      Free;
    end;
    Result := True;
  except
    on E: Exception do
      Err := E.Message;
  end;
{$ENDIF}
end;

procedure ReportRemoveFailure(const Action, Path: string);
begin
  WriteLn(StdErr, 'kp-securetemp: ' + Action + ' failed: ' + Path);
end;

{ lstat, never stat. A symlink is unlinked and not walked, even when it points
  at a directory. RemoveTree follows links; this must not. }
procedure RemovePrivateTree(const Dir: string);
var
  Search: TSearchRec;
  Path, Base, Pattern: string;
  Which, Mask: Integer;
{$IFDEF UNIX}
  St: stat;
  Kind: LongWord;
{$ENDIF}
begin
  Base := IncludeTrailingPathDelimiter(Dir);
  { '*' skips dot names. A bare clone still has hooks/ and objects/, and a
    private dir may also hold a dotfile. Sweep both. }
  for Which := 1 to 2 do
  begin
    if Which = 1 then
      Pattern := Base + '*'
    else
      Pattern := Base + '.*';
    { faAnyFile omits faSymLink, so a dangling link never appears and rmdir
      then fails. Directory links still show up as directories; lstat below
      unlinks every link instead of walking it. }
{$IFDEF UNIX}
    Mask := faAnyFile or KpFaSymLink;
{$ELSE}
    Mask := faAnyFile;
{$ENDIF}
    if FindFirst(Pattern, Mask, Search) <> 0 then
      Continue;
    try
      repeat
        if (Search.Name = '.') or (Search.Name = '..') then
          Continue;
        Path := Base + Search.Name;
{$IFDEF UNIX}
        if FpLstat(Path, St) <> 0 then
        begin
          ReportRemoveFailure('lstat', Path);
          Continue;
        end;
        Kind := St.st_mode and S_IFMT;
        if Kind = S_IFLNK then
        begin
          if FpUnlink(Path) <> 0 then
            ReportRemoveFailure('unlink', Path);
        end
        else if Kind = S_IFDIR then
          RemovePrivateTree(Path)
        else if FpUnlink(Path) <> 0 then
          ReportRemoveFailure('unlink', Path);
{$ELSE}
        if (Search.Attr and faSymLink) <> 0 then
        begin
          if not DeleteFile(Path) then
            ReportRemoveFailure('unlink', Path);
        end
        else if (Search.Attr and faDirectory) <> 0 then
          RemovePrivateTree(Path)
        else if not DeleteFile(Path) then
          ReportRemoveFailure('unlink', Path);
{$ENDIF}
      until FindNext(Search) <> 0;
    finally
      FindClose(Search);
    end;
  end;
  if not RemoveDir(Dir) then
    ReportRemoveFailure('rmdir', Dir);
end;

procedure RemovePrivateTempDir(const Dir: string);
{$IFDEF UNIX}
var
  Why, Key: string;
  St: stat;
  Idx: Integer;
{$ENDIF}
begin
  if Dir = '' then
    Exit;
{$IFDEF UNIX}
  { Refuse files, symlinks, relative paths, /, ., HOME, cwd, and any directory
    this process did not create with MakePrivateTempDir. Never unlink a file. }
  if not MayRemovePrivateTempDir(Dir, Why) then
  begin
    ReportRemoveFailure('refusing (' + Why + ')', Dir);
    Exit;
  end;
  if FpLstat(ExcludeTrailingPathDelimiter(Dir), St) <> 0 then
    Exit;
  Key := DirKey(St);
  RemovePrivateTree(Dir);
  if not DirectoryExists(ExcludeTrailingPathDelimiter(Dir)) then
  begin
    Idx := GCreated.IndexOf(Key);
    if Idx >= 0 then
      GCreated.Delete(Idx);
    Idx := GLivePaths.IndexOf(ExpandFileName(ExcludeTrailingPathDelimiter(Dir)));
    if Idx >= 0 then
      GLivePaths.Delete(Idx);
  end;
{$ELSE}
  RemovePrivateTree(Dir);
{$ENDIF}
end;

{$IFDEF UNIX}
{ TERM, INT and HUP end the process without running finally blocks: remove the private dirs
  still held (the prompt may carry code), then die by the same signal. KILL cannot be caught. }
procedure KpTempOnSignal(Sig: cint); cdecl;
var
  i: Integer;
  P: string;
begin
  if GLiveFiles <> nil then
    for i := 0 to GLiveFiles.Count - 1 do
      FpUnlink(PChar(GLiveFiles[i]));
  if GLivePaths <> nil then
    for i := GLivePaths.Count - 1 downto 0 do
    begin
      P := GLivePaths[i];
      RemovePrivateTempDir(P);
    end;
  fpSignal(Sig, SignalHandler(SIG_DFL));
  fpKill(TPid(GetProcessID), Sig);
end;

{ Instala o tratador só quando o sinal não vem ignorado de quem chamou (nohup, job em segundo plano, script
  não interativo): ignorado na entrada, o processo segue ignorando, como o padrão POSIX pede. }
procedure KpInstallSignal(Sig: cint);
var
  Old: SignalHandler;
begin
  Old := fpSignal(Sig, SignalHandler(@KpTempOnSignal));
  if Old = SignalHandler(SIG_IGN) then
    fpSignal(Sig, SignalHandler(SIG_IGN));
end;
{$ENDIF}

initialization
  GCreated := TStringList.Create;
  GCreated.Sorted := True;
  GCreated.Duplicates := dupIgnore;
  GLivePaths := TStringList.Create;
  GLiveFiles := TStringList.Create;
{$IFDEF UNIX}
  KpInstallSignal(SIGTERM);
  KpInstallSignal(SIGINT);
  KpInstallSignal(SIGHUP);
{$ENDIF}

finalization
  GCreated.Free;
  GLivePaths.Free;
  GLiveFiles.Free;

end.
