unit kpjsonutf8;

{$mode objfpc}{$H+}

{ UTF-8 in and out of fpjson without losing a character (keen-platypus#464).

  The KP keeps text as UTF-8 bytes in plain `string` (git paths, harness answers,
  files). FPC 3.2.2 runs with DefaultSystemCodePage = 0 whatever the locale, and
  fpjson stores its strings as UTF8String, so every implicit conversion between the
  two goes through a Latin-1-like code page:
  - GetJSON decodes "não" to the byte $E3 and "😀" to "??" (the #462 defect);
  - Add(raw UTF-8) stores mojibake, and Get hands back a lossy copy.
  A global DefaultSystemCodePage or cwstring breaks the other half of the program.

  So the conversion is done at the edges only:
  - KpJsonParseUtf8 parses with the code page set to UTF-8 for the call alone,
    which keeps the bytes (and joins \u surrogate pairs);
  - KpJsonValueUtf8 / KpJsonGetUtf8 read a string node back as the same bytes, by
    relabelling, never converting;
  - KpJsonStr builds a string node from UTF-8 bytes the same way;
  - KpJsonAsciiText writes ASCII only, with \uXXXX escapes from those bytes
    (JsonEscape, the #269 precedent): the file is valid UTF-8 whatever the input,
    and an invalid input byte becomes one character, never an invalid byte.
  A string node made by a plain Add(string) holds mojibake: in the trees these
  functions write, every string goes in through KpJsonStr. }

interface

uses
  fpjson;

function KpJsonParseUtf8(const S: string): TJSONData;
function KpJsonValueUtf8(D: TJSONData): string;
function KpJsonGetUtf8(O: TJSONObject; const Key: string; const Default: string = ''): string;
function KpJsonStr(const S: string): TJSONString;
function KpJsonAsciiText(D: TJSONData): string;

implementation

uses
  SysUtils, jsonparser, kpcommon;

function KpJsonParseUtf8(const S: string): TJSONData;
var
  Old: TSystemCodePage;
begin
  { the code page is process state: set for the parse only, and always put back }
  Old := DefaultSystemCodePage;
  DefaultSystemCodePage := CP_UTF8;
  try
    Result := GetJSON(S);
  finally
    DefaultSystemCodePage := Old;
  end;
end;

function KpJsonValueUtf8(D: TJSONData): string;
var
  R: RawByteString;
begin
  if (D = nil) or (D.JSONType <> jtString) then
    Exit('');
  R := TJSONString(D).AsString;
  SetCodePage(R, CP_ACP, False);
  Result := R;
end;

function KpJsonGetUtf8(O: TJSONObject; const Key: string; const Default: string): string;
var
  D: TJSONData;
begin
  if O = nil then
    Exit(Default);
  D := O.Find(Key);
  if (D = nil) or (D.JSONType <> jtString) then
    Exit(Default);
  Result := KpJsonValueUtf8(D);
end;

function KpJsonStr(const S: string): TJSONString;
var
  U: RawByteString;
begin
  U := S;
  SetCodePage(U, CP_UTF8, False);
  Result := TJSONString.Create(U);
end;

function NameUtf8(O: TJSONObject; i: Integer): string;
var
  R: RawByteString;
begin
  R := O.Names[i];
  SetCodePage(R, CP_ACP, False);
  Result := R;
end;

procedure WriteAscii(D: TJSONData; const Indent: string; var Out_: string);
var
  i: Integer;
  O: TJSONObject;
  A: TJSONArray;
  Inner: string;
begin
  if D = nil then
  begin
    Out_ := Out_ + 'null';
    Exit;
  end;
  Inner := Indent + '  ';
  case D.JSONType of
    jtString:
      Out_ := Out_ + '"' + JsonEscape(KpJsonValueUtf8(D)) + '"';
    jtArray:
      begin
        A := TJSONArray(D);
        if A.Count = 0 then
        begin
          Out_ := Out_ + '[]';
          Exit;
        end;
        Out_ := Out_ + '[' + #10;
        for i := 0 to A.Count - 1 do
        begin
          Out_ := Out_ + Inner;
          WriteAscii(A.Items[i], Inner, Out_);
          if i < A.Count - 1 then
            Out_ := Out_ + ',';
          Out_ := Out_ + #10;
        end;
        Out_ := Out_ + Indent + ']';
      end;
    jtObject:
      begin
        O := TJSONObject(D);
        if O.Count = 0 then
        begin
          Out_ := Out_ + '{}';
          Exit;
        end;
        Out_ := Out_ + '{' + #10;
        for i := 0 to O.Count - 1 do
        begin
          Out_ := Out_ + Inner + '"' + JsonEscape(NameUtf8(O, i)) + '": ';
          WriteAscii(O.Items[i], Inner, Out_);
          if i < O.Count - 1 then
            Out_ := Out_ + ',';
          Out_ := Out_ + #10;
        end;
        Out_ := Out_ + Indent + '}';
      end;
  else
    { numbers, booleans and null are ASCII already }
    Out_ := Out_ + D.AsJSON;
  end;
end;

function KpJsonAsciiText(D: TJSONData): string;
begin
  Result := '';
  WriteAscii(D, '', Result);
  Result := Result + #10;
end;

end.
