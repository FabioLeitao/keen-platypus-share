unit kptesttmp;

{$mode objfpc}{$H+}

{ keen-platypus#461: a test removes the kp-* entries it creates under
  GetTempDir, in a finally block, so a failed assertion does not leave them.
  34 check-all runs had left 4.6 GB and 2,343 kp-* items in /tmp. }

interface

{ Removes Path (a file, a link or a whole tree) when it is a kp-* entry
  directly under GetTempDir; anything else is refused and reported on stderr.
  Links are unlinked, never followed. A missing Path is not an error. }
procedure RemoveTestTree(const Path: string);

implementation

uses
  SysUtils
{$IFDEF UNIX}
  , BaseUnix
{$ENDIF};

procedure Report(const Action, Path: string);
begin
  WriteLn(StdErr, 'kptesttmp: ' + Action + ': ' + Path);
end;

procedure RemoveEntry(const Path: string);
var
  Search: TSearchRec;
  Base, Pattern: string;
  Which: Integer;
{$IFDEF UNIX}
  St: stat;
  Kind: LongWord;
{$ENDIF}
begin
{$IFDEF UNIX}
  if FpLstat(Path, St) <> 0 then
    Exit;
  Kind := St.st_mode and S_IFMT;
  if Kind <> S_IFDIR then
  begin
    if FpUnlink(Path) <> 0 then
      Report('unlink failed', Path);
    Exit;
  end;
  { A dir the test made read-only still has to go. }
  FpChmod(Path, &700);
{$ELSE}
  if not DirectoryExists(Path) then
  begin
    if FileExists(Path) and not DeleteFile(Path) then
      Report('delete failed', Path);
    Exit;
  end;
{$ENDIF}
  Base := IncludeTrailingPathDelimiter(Path);
  { '*' skips dot names; faAnyFile alone skips links, and a dangling one would
    keep rmdir from emptying the dir. }
  for Which := 1 to 2 do
  begin
    if Which = 1 then
      Pattern := '*'
    else
      Pattern := '.*';
    if FindFirst(Base + Pattern, faAnyFile or faSymLink, Search) <> 0 then
      Continue;
    try
      repeat
        if (Search.Name <> '.') and (Search.Name <> '..') then
          RemoveEntry(Base + Search.Name);
      until FindNext(Search) <> 0;
    finally
      FindClose(Search);
    end;
  end;
  if not RemoveDir(Path) then
    Report('rmdir failed', Path);
end;

procedure RemoveTestTree(const Path: string);
var
  P: string;
begin
  if Path = '' then
    Exit;
  P := ExcludeTrailingPathDelimiter(Path);
  if (ExtractFilePath(P) <> IncludeTrailingPathDelimiter(GetTempDir)) or
    (Copy(ExtractFileName(P), 1, 3) <> 'kp-') then
  begin
    Report('refusing (not a kp-* entry directly under GetTempDir)', Path);
    Exit;
  end;
  RemoveEntry(P);
end;

end.
