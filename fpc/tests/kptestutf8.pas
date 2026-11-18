unit kptestutf8;

{$mode objfpc}{$H+}

{ Byte-level UTF-8 checks for the tests of keen-platypus#464, independent of
  fpjson and of the locale: the code under test uses fpjson, so the tests decode
  JSON strings on their own. }

interface

type
  TUtf8StrArr = array of string;

{ True when S is well-formed UTF-8 (no overlong form, no surrogate, nothing past U+10FFFF). }
function IsValidUtf8(const S: RawByteString): Boolean;
{ The UTF-8 bytes of one code point. }
function Utf8Of(CP: Cardinal): string;
{ Every string value whose key is Key in the JSON text, decoded to UTF-8 bytes
  (\uXXXX escapes and surrogate pairs included; raw bytes copied as they are). }
function JsonStringValues(const Json, Key: string): TUtf8StrArr;

implementation

uses
  SysUtils;

function IsValidUtf8(const S: RawByteString): Boolean;
var
  i, n, k: Integer;
  b: Byte;
  CP, MinCP: Cardinal;
begin
  Result := False;
  i := 1;
  while i <= Length(S) do
  begin
    b := Ord(S[i]);
    if b < $80 then
    begin
      Inc(i);
      Continue;
    end;
    if (b and $E0) = $C0 then
    begin
      n := 1;
      CP := b and $1F;
      MinCP := $80;
    end
    else if (b and $F0) = $E0 then
    begin
      n := 2;
      CP := b and $0F;
      MinCP := $800;
    end
    else if (b and $F8) = $F0 then
    begin
      n := 3;
      CP := b and $07;
      MinCP := $10000;
    end
    else
      Exit;
    if i + n > Length(S) then
      Exit;
    for k := 1 to n do
    begin
      if (Ord(S[i + k]) and $C0) <> $80 then
        Exit;
      CP := (CP shl 6) or (Ord(S[i + k]) and $3F);
    end;
    if (CP < MinCP) or (CP > $10FFFF) or ((CP >= $D800) and (CP <= $DFFF)) then
      Exit;
    Inc(i, n + 1);
  end;
  Result := True;
end;

function Utf8Of(CP: Cardinal): string;
begin
  if CP < $80 then
    Result := Chr(CP)
  else if CP < $800 then
    Result := Chr($C0 or (CP shr 6)) + Chr($80 or (CP and $3F))
  else if CP < $10000 then
    Result := Chr($E0 or (CP shr 12)) + Chr($80 or ((CP shr 6) and $3F)) + Chr($80 or (CP and $3F))
  else
    Result := Chr($F0 or (CP shr 18)) + Chr($80 or ((CP shr 12) and $3F)) +
      Chr($80 or ((CP shr 6) and $3F)) + Chr($80 or (CP and $3F));
end;

function DecodeAt(const Json: string; var i: Integer): string;
var
  C: Char;
  U, Lo: Cardinal;
begin
  Result := '';
  while (i <= Length(Json)) and (Json[i] <> '"') do
  begin
    C := Json[i];
    if C <> '\' then
    begin
      Result := Result + C;
      Inc(i);
      Continue;
    end;
    Inc(i);
    if i > Length(Json) then
      Break;
    case Json[i] of
      'n': Result := Result + #10;
      'r': Result := Result + #13;
      't': Result := Result + #9;
      'b': Result := Result + #8;
      'f': Result := Result + #12;
      'u':
        begin
          U := StrToInt('$' + Copy(Json, i + 1, 4));
          Inc(i, 4);
          if (U >= $D800) and (U <= $DBFF) and (Copy(Json, i + 1, 2) = '\u') then
          begin
            Lo := StrToInt('$' + Copy(Json, i + 3, 4));
            Inc(i, 6);
            U := $10000 + ((U - $D800) shl 10) + (Lo - $DC00);
          end;
          Result := Result + Utf8Of(U);
        end;
    else
      Result := Result + Json[i];
    end;
    Inc(i);
  end;
  Inc(i);
end;

function JsonStringValues(const Json, Key: string): TUtf8StrArr;
var
  i, P: Integer;
  Pat: string;
begin
  SetLength(Result, 0);
  Pat := '"' + Key + '"';
  i := 1;
  while True do
  begin
    P := Pos(Pat, Copy(Json, i, MaxInt));
    if P = 0 then
      Exit;
    i := i + P - 1 + Length(Pat);
    while (i <= Length(Json)) and (Json[i] in [' ', #9, #10, #13]) do
      Inc(i);
    if (i > Length(Json)) or (Json[i] <> ':') then
      Continue;
    Inc(i);
    while (i <= Length(Json)) and (Json[i] in [' ', #9, #10, #13]) do
      Inc(i);
    if (i > Length(Json)) or (Json[i] <> '"') then
      Continue;
    Inc(i);
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := DecodeAt(Json, i);
  end;
end;

end.
