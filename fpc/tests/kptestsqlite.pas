unit kptestsqlite;

{$mode objfpc}{$H+}

{ Test-only writer for SQLite databases (keen-platypus#465, D5.5-18/D5.5-20): it plays the
  FreeLLMAPI proxy that writes its `requests` table. It loads libsqlite3 at run time, like the
  KP reader, and never runs in a KP binary. }

interface

type
  TTestDb = record
    Handle: Pointer;
  end;

{ False when the library or one of its functions does not load. }
function TestSqliteLoad(out Err: string): Boolean;
function TestDbOpenRW(const Path: string; out Db: TTestDb): Integer;
function TestDbExec(const Db: TTestDb; const Sql: string): Integer;
function TestDbClose(var Db: TTestDb): Integer;
{ sqlite3_open_v2 with a file: URI and SQLITE_OPEN_READONLY|SQLITE_OPEN_URI. }
function TestDbOpenRO(const Path: string; out Db: TTestDb): Integer;

implementation

uses
  SysUtils, dynlibs;

const
  SQLITE_OPEN_READONLY = $00000001;
  SQLITE_OPEN_READWRITE = $00000002;
  SQLITE_OPEN_CREATE = $00000004;
  SQLITE_OPEN_URI = $00000040;
{$IFDEF WINDOWS}
  LibName = 'sqlite3.dll';
{$ELSE}
{$IFDEF DARWIN}
  LibName = 'libsqlite3.dylib';
{$ELSE}
  LibName = 'libsqlite3.so.0';
{$ENDIF}
{$ENDIF}

type
  TOpenV2 = function(FileName: PChar; ppDb: PPointer; Flags: Integer; Vfs: PChar): Integer; cdecl;
  TExec = function(Db: Pointer; Sql: PChar; Cb: Pointer; Arg: Pointer; ErrMsg: PPChar): Integer; cdecl;
  TClose = function(Db: Pointer): Integer; cdecl;

var
  Lib: TLibHandle = NilHandle;
  FOpen: TOpenV2;
  FExec: TExec;
  FClose: TClose;

function TestSqliteLoad(out Err: string): Boolean;
begin
  Err := '';
  if Lib = NilHandle then
    Lib := LoadLibrary(LibName);
  if Lib = NilHandle then
  begin
    Err := LibName + ' não carregou';
    Exit(False);
  end;
  Pointer(FOpen) := GetProcedureAddress(Lib, 'sqlite3_open_v2');
  Pointer(FExec) := GetProcedureAddress(Lib, 'sqlite3_exec');
  Pointer(FClose) := GetProcedureAddress(Lib, 'sqlite3_close');
  Result := Assigned(FOpen) and Assigned(FExec) and Assigned(FClose);
  if not Result then
    Err := 'função ausente em ' + LibName;
end;

function TestDbOpenRW(const Path: string; out Db: TTestDb): Integer;
begin
  Db.Handle := nil;
  Result := FOpen(PChar(Path), @Db.Handle, SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE, nil);
end;

function TestDbOpenRO(const Path: string; out Db: TTestDb): Integer;
begin
  Db.Handle := nil;
  Result := FOpen(PChar('file:' + Path + '?mode=ro'), @Db.Handle, SQLITE_OPEN_READONLY or SQLITE_OPEN_URI, nil);
end;

function TestDbExec(const Db: TTestDb; const Sql: string): Integer;
begin
  Result := FExec(Db.Handle, PChar(Sql), nil, nil, nil);
end;

function TestDbClose(var Db: TTestDb): Integer;
begin
  Result := 0;
  if Db.Handle <> nil then
    Result := FClose(Db.Handle);
  Db.Handle := nil;
end;

end.
