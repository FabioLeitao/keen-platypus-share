unit kpsqlitero;

{$mode objfpc}{$H+}

{ Read-only SQLite queries through libsqlite3 loaded at run time (keen-platypus#465, D-j).
  Only the handful of C functions the proxy-log reader uses; no fp-units-db, no build
  dependency. Every database is opened as a file: URI with mode=ro and
  SQLITE_OPEN_READONLY, never immutable=1 (recent rows live in the -wal). }

interface

type
  TKpSqlRow = array of string;
  TKpSqlRows = array of TKpSqlRow;

var
  { the library file (KpSqliteLibPathFor of the running OS, set at start); a variable only so a test
    can point it at a name that does not exist }
  KpSqliteLibName: string = '';

{ keen-platypus#476 item 1: the library path for a target OS ('linux', 'darwin', 'windows'); outside Linux
  never a bare name, which Windows and macOS would also search in the current directory }
function KpSqliteLibPathFor(const TargetOs, ExeDir: string): string;

{ Runs Sql with bound parameters ("i:<int64>" or "t:<text>", in ?1, ?2… order) on a read-only
  connection and returns up to MaxRows rows, every column as text. False on any failure, with
  Code the SQLite result code (or -1 before SQLite was reached) and Err a line without data. }
function KpSqliteQueryRO(const DbPath, Sql: string; const Params: array of string; MaxRows: Integer;
  out Rows: TKpSqlRows; out Code: Integer; out Err: string): Boolean;

implementation

uses
  SysUtils, dynlibs, kpcommon;

{ Linux: the soname; dlopen of a name without '/' searches the loader paths, never the current
  directory. macOS: the system library by absolute path. Windows: sqlite3.dll next to the KP
  binary, by absolute path (LoadLibrary of a bare name also searches the current directory);
  with no binary directory known, '' and the proxy join is "unavailable". }
function KpSqliteLibPathFor(const TargetOs, ExeDir: string): string;
var
  Os: string;
begin
  Os := LowerCase(TargetOs);
  if Os = 'darwin' then
    Result := '/usr/lib/libsqlite3.dylib'
  else if Copy(Os, 1, 3) = 'win' then
  begin
    if ExeDir = '' then
      Result := ''
    else if ExeDir[Length(ExeDir)] in ['\', '/'] then
      Result := ExeDir + 'sqlite3.dll'
    else
      Result := ExeDir + '\sqlite3.dll';
  end
  else
    Result := 'libsqlite3.so.0';
end;

const
  SQLITE_OK = 0;
  SQLITE_ROW = 100;
  SQLITE_DONE = 101;
  SQLITE_OPEN_READONLY = $00000001;
  SQLITE_OPEN_URI = $00000040;
  BusyTimeoutMs = 2000;

type
  TOpenV2 = function(FileName: PChar; ppDb: PPointer; Flags: Integer; Vfs: PChar): Integer; cdecl;
  TCloseFn = function(Db: Pointer): Integer; cdecl;
  TBusyTimeout = function(Db: Pointer; Ms: Integer): Integer; cdecl;
  TPrepareV2 = function(Db: Pointer; Sql: PChar; NByte: Integer; ppStmt: PPointer; Tail: PPChar): Integer; cdecl;
  TBindInt64 = function(Stmt: Pointer; Idx: Integer; V: Int64): Integer; cdecl;
  TBindText = function(Stmt: Pointer; Idx: Integer; V: PChar; N: Integer; Destr: Pointer): Integer; cdecl;
  TStep = function(Stmt: Pointer): Integer; cdecl;
  TColumnCount = function(Stmt: Pointer): Integer; cdecl;
  TColumnText = function(Stmt: Pointer; Col: Integer): PChar; cdecl;
  TFinalize = function(Stmt: Pointer): Integer; cdecl;

var
  Lib: TLibHandle = NilHandle;
  LibLoadedName: string = '';
  FOpen: TOpenV2;
  FClose: TCloseFn;
  FBusy: TBusyTimeout;
  FPrepare: TPrepareV2;
  FBindInt64: TBindInt64;
  FBindText: TBindText;
  FStep: TStep;
  FColCount: TColumnCount;
  FColText: TColumnText;
  FFinalize: TFinalize;

function LoadSqlite(out Err: string): Boolean;
begin
  Err := '';
  if (Lib <> NilHandle) and (LibLoadedName = KpSqliteLibName) then
    Exit(True);
  if Lib <> NilHandle then
  begin
    UnloadLibrary(Lib);
    Lib := NilHandle;
  end;
  { never LoadLibrary(''): dlopen(NULL) is the running program itself }
  if KpSqliteLibName <> '' then
    Lib := LoadLibrary(KpSqliteLibName);
  if Lib = NilHandle then
  begin
    Err := 'biblioteca SQLite ausente';
    Exit(False);
  end;
  LibLoadedName := KpSqliteLibName;
  Pointer(FOpen) := GetProcedureAddress(Lib, 'sqlite3_open_v2');
  Pointer(FClose) := GetProcedureAddress(Lib, 'sqlite3_close');
  Pointer(FBusy) := GetProcedureAddress(Lib, 'sqlite3_busy_timeout');
  Pointer(FPrepare) := GetProcedureAddress(Lib, 'sqlite3_prepare_v2');
  Pointer(FBindInt64) := GetProcedureAddress(Lib, 'sqlite3_bind_int64');
  Pointer(FBindText) := GetProcedureAddress(Lib, 'sqlite3_bind_text');
  Pointer(FStep) := GetProcedureAddress(Lib, 'sqlite3_step');
  Pointer(FColCount) := GetProcedureAddress(Lib, 'sqlite3_column_count');
  Pointer(FColText) := GetProcedureAddress(Lib, 'sqlite3_column_text');
  Pointer(FFinalize) := GetProcedureAddress(Lib, 'sqlite3_finalize');
  Result := Assigned(FOpen) and Assigned(FClose) and Assigned(FBusy) and Assigned(FPrepare) and
    Assigned(FBindInt64) and Assigned(FBindText) and Assigned(FStep) and Assigned(FColCount) and
    Assigned(FColText) and Assigned(FFinalize);
  if not Result then
  begin
    Err := 'função ausente na biblioteca SQLite';
    UnloadLibrary(Lib);
    Lib := NilHandle;
    LibLoadedName := '';
  end;
end;

{ a path in a file: URI: the reserved characters of a URI query or fragment are escaped }
function UriPath(const Path: string): string;
var
  i: Integer;
begin
  Result := '';
  for i := 1 to Length(Path) do
    case Path[i] of
      '?': Result := Result + '%3f';
      '#': Result := Result + '%23';
      '%': Result := Result + '%25';
    else
      Result := Result + Path[i];
    end;
end;

function KpSqliteQueryRO(const DbPath, Sql: string; const Params: array of string; MaxRows: Integer;
  out Rows: TKpSqlRows; out Code: Integer; out Err: string): Boolean;
var
  Db, Stmt: Pointer;
  i, NCol, rc: Integer;
  P: PChar;
  Row: TKpSqlRow;
  V: string;
begin
  Rows := nil;
  Code := -1;
  Err := '';
  Result := False;
  if not PathIsAbsolute(DbPath) then
  begin
    Err := 'caminho do banco não é absoluto';
    Exit;
  end;
  if not FileExists(DbPath) or DirectoryExists(DbPath) then
  begin
    Err := 'banco ausente ou não é arquivo regular';
    Exit;
  end;
  if not LoadSqlite(Err) then
    Exit;
  Db := nil;
  Stmt := nil;
  try
    { never immutable=1 and never a copy: the newest rows live in the -wal }
    Code := FOpen(PChar('file:' + UriPath(DbPath) + '?mode=ro'), @Db, SQLITE_OPEN_READONLY or SQLITE_OPEN_URI, nil);
    if Code <> SQLITE_OK then
    begin
      Err := 'sqlite ' + IntToStr(Code) + ' ao abrir';
      Exit;
    end;
    FBusy(Db, BusyTimeoutMs);
    Code := FPrepare(Db, PChar(Sql), -1, @Stmt, nil);
    if Code <> SQLITE_OK then
    begin
      Err := 'sqlite ' + IntToStr(Code) + ' ao preparar';
      Exit;
    end;
    for i := 0 to High(Params) do
    begin
      V := Copy(Params[i], 3, MaxInt);
      if Copy(Params[i], 1, 2) = 'i:' then
        Code := FBindInt64(Stmt, i + 1, StrToInt64Def(V, 0))
      else
        { SQLITE_TRANSIENT: SQLite copies the text before the call returns }
        Code := FBindText(Stmt, i + 1, PChar(V), Length(V), Pointer(-1));
      if Code <> SQLITE_OK then
      begin
        Err := 'sqlite ' + IntToStr(Code) + ' ao ligar parâmetro';
        Exit;
      end;
    end;
    NCol := FColCount(Stmt);
    while (MaxRows <= 0) or (Length(Rows) < MaxRows) do
    begin
      rc := FStep(Stmt);
      if rc = SQLITE_DONE then
        Break;
      if rc <> SQLITE_ROW then
      begin
        Code := rc;
        Err := 'sqlite ' + IntToStr(rc) + ' ao ler';
        Exit;
      end;
      Row := nil;
      SetLength(Row, NCol);
      for i := 0 to NCol - 1 do
      begin
        P := FColText(Stmt, i);
        if P = nil then
          Row[i] := ''
        else
          Row[i] := StrPas(P);
      end;
      SetLength(Rows, Length(Rows) + 1);
      Rows[High(Rows)] := Row;
    end;
    Code := SQLITE_OK;
    Result := True;
  finally
    if Stmt <> nil then
      FFinalize(Stmt);
    if Db <> nil then
      FClose(Db);
  end;
end;

initialization
  KpSqliteLibName := KpSqliteLibPathFor({$I %FPCTARGETOS%}, ExtractFilePath(ParamStr(0)));

end.
