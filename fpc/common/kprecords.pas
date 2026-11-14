unit kprecords;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, kpcommon;

type
  TKpCheck = record
    Status: string;
    Name: string;
    Detail: string;
  end;

  TKpCheckList = array of TKpCheck;

procedure AppendCheck(var L: TKpCheckList; const Status, Name, Detail: string);
function CountStatus(const L: TKpCheckList; const Status: string): Integer;
function ConcatChecks(const A, B: TKpCheckList): TKpCheckList;
function FormatSection(const L: TKpCheckList): string;
function FormatChecksJson(const Tool: string; const L: TKpCheckList): string;
function HasFail(const L: TKpCheckList): Boolean;

implementation

procedure AppendCheck(var L: TKpCheckList; const Status, Name, Detail: string);
var
  D: string;
  N: Integer;
begin
  D := StringReplace(Detail, '|', '/', [rfReplaceAll]);
  N := Length(L);
  SetLength(L, N + 1);
  L[N].Status := Status;
  L[N].Name := Name;
  L[N].Detail := D;
end;

function CountStatus(const L: TKpCheckList; const Status: string): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(L) do
    if L[i].Status = Status then
      Inc(Result);
end;

function ConcatChecks(const A, B: TKpCheckList): TKpCheckList;
var
  i, N: Integer;
begin
  Result := nil;
  N := Length(A) + Length(B);
  SetLength(Result, N);
  for i := 0 to High(A) do
    Result[i] := A[i];
  for i := 0 to High(B) do
    Result[Length(A) + i] := B[i];
end;

function FormatSection(const L: TKpCheckList): string;
var
  i: Integer;
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    for i := 0 to High(L) do
      SL.Add(Format('[%s] %s — %s', [L[i].Status, L[i].Name, L[i].Detail]));
    Result := SL.Text;
  finally
    SL.Free;
  end;
end;

function FormatChecksJson(const Tool: string; const L: TKpCheckList): string;
var
  i: Integer;
  Ok: Boolean;
  Parts: string;
begin
  Ok := not HasFail(L);
  Parts := '';
  for i := 0 to High(L) do
  begin
    if i > 0 then
      Parts := Parts + ',' + LineEnding;
    Parts := Parts + '    {"status": "' + JsonEscape(L[i].Status) + '", "name": "' +
      JsonEscape(L[i].Name) + '", "detail": "' + JsonEscape(L[i].Detail) + '"}';
  end;
  Result := '{' + LineEnding +
    '  "tool": "' + JsonEscape(Tool) + '",' + LineEnding +
    '  "ok": ' + BoolToStr(Ok, 'true', 'false') + ',' + LineEnding +
    '  "checks": [' + LineEnding +
    Parts + LineEnding +
    '  ]' + LineEnding +
    '}';
end;

function HasFail(const L: TKpCheckList): Boolean;
begin
  Result := CountStatus(L, 'fail') > 0;
end;

end.
