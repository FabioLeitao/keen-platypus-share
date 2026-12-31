unit kpphasedsyntaxclaim;

{$mode objfpc}{$H+}

{ Tarefa 5.45 (keen-platypus#533), contrato 17 de docs/desenho/5.45.md (revisão de 03/dez): a alegação de
  sintaxe é uma gramática FECHADA sobre o texto inteiro, nunca uma lista de palavras. Só o texto todo na forma
  estrita de "o arquivo não parseia" pode virar REFUTED (SyntaxClaimStrict); a menção solta (SyntaxClaimMentions)
  no máximo anota. Uma forma nova só entra por revisão do desenho, com a frase real como caso do D5.45-26.

  O casador é por conjuntos de posições: cada símbolo da gramática recebe as posições onde pode começar e devolve
  todas as posições onde pode terminar. Assim toda alternativa é tentada (inclusive as que são prefixo de
  outras), sem regex grande (o TRegExpr do FPC 3.2.2 não compila a gramática inteira). O texto casa se o fim
  dele está no conjunto final. }

interface

{ N(t): LowerCase ASCII, sem ` e sem ", espaços em sequência viram um, Trim, e os '.' do fim saem }
function SyntaxClaimNormalize(const T: string): string;
{ N(T) casa a gramática G inteira }
function SyntaxClaimStrict(const T: string): Boolean;
{ N(T) contém um termo da lista T do contrato 17 em qualquer ponto }
function SyntaxClaimMentions(const T: string): Boolean;

implementation

uses
  SysUtils;

type
  TPosArr = array of Integer;

const
  SevList: array[0..12] of string = ('critical', 'high', 'medium', 'low', 'info', 'error', 'bug', 'crítico',
    'critico', 'alto', 'médio', 'medio', 'baixo');
  PyClassList: array[0..2] of string = ('syntaxerror', 'indentationerror', 'taberror');
  HeadList: array[0..16] of string = ('invalid syntax', 'syntax error', 'erro de sintaxe', 'sintaxe inválida',
    'sintaxe invalida', 'unterminated string', 'unterminated string literal', 'unterminated triple-quoted string',
    'unterminated triple-quoted string literal', 'unclosed quote', 'unclosed string', 'unclosed string literal',
    'eol while scanning string literal', 'string não terminada', 'string nao terminada',
    'literal de string não terminado', 'aspas não fechadas');
  MentionExtra: array[0..14] of string = ('parse error', 'unparseable', 'unimportable', 'uncompilable',
    'not importable', 'cannot be parsed', 'does not compile', 'fails to compile', 'fails to import',
    'fails to parse', 'failed to parse', 'não compila', 'não é importável', 'não importável', 'string não fechada');

{ ---- the position sets ---- }

procedure AddPos(var R: TPosArr; P: Integer);
var
  i: Integer;
begin
  for i := 0 to High(R) do
    if R[i] = P then
      Exit;
  SetLength(R, Length(R) + 1);
  R[High(R)] := P;
end;

function Union(const A, B: TPosArr): TPosArr;
var
  i: Integer;
begin
  Result := nil;
  for i := 0 to High(A) do
    AddPos(Result, A[i]);
  for i := 0 to High(B) do
    AddPos(Result, B[i]);
end;

function At(P: Integer): TPosArr;
begin
  Result := nil;
  AddPos(Result, P);
end;

function Lit(const S: string; const Ps: TPosArr; const Alts: array of string): TPosArr;
var
  i, j: Integer;
begin
  Result := nil;
  for i := 0 to High(Ps) do
    for j := 0 to High(Alts) do
      if (Alts[j] <> '') and (Copy(S, Ps[i], Length(Alts[j])) = Alts[j]) then
        AddPos(Result, Ps[i] + Length(Alts[j]));
end;

function L1(const S: string; const Ps: TPosArr; const A: string): TPosArr;
begin
  Result := Lit(S, Ps, [A]);
end;

function IsDigit(C: Char): Boolean;
begin
  Result := C in ['0'..'9'];
end;

{ num = dígitos ["-" dígitos] }
function Num(const S: string; const Ps: TPosArr): TPosArr;
var
  i, p, q: Integer;
begin
  Result := nil;
  for i := 0 to High(Ps) do
  begin
    p := Ps[i];
    q := p;
    while (q <= Length(S)) and IsDigit(S[q]) do
      Inc(q);
    if q = p then
      Continue;
    AddPos(Result, q);
    if (q < Length(S)) and (S[q] = '-') and IsDigit(S[q + 1]) then
    begin
      Inc(q);
      while (q <= Length(S)) and IsDigit(S[q]) do
        Inc(q);
      AddPos(Result, q);
    end;
  end;
end;

{ path = um token sem espaço, de [a-z0-9_./-], que termina em "." + extensão, com ":" num opcional }
function Path(const S: string; const Ps: TPosArr): TPosArr;
var
  i, p, e, k, d: Integer;
  Ends: TPosArr;
begin
  Result := nil;
  for i := 0 to High(Ps) do
  begin
    p := Ps[i];
    e := p;
    while (e <= Length(S)) and (S[e] in ['a'..'z', '0'..'9', '_', '.', '/', '-']) do
      Inc(e);
    { every end k in p+1..e whose token ends in "." + [a-z0-9]+ }
    for k := p + 1 to e do
    begin
      d := k - 1;
      while (d > p) and (S[d] in ['a'..'z', '0'..'9']) do
        Dec(d);
      if (d > p) and (d < k - 1) and (S[d] = '.') then
      begin
        AddPos(Result, k);
        Ends := Num(S, L1(S, At(k), ':'));
        Result := Union(Result, Ends);
      end;
    end;
  end;
end;

{ palavra = um token sem espaço }
function Word(const S: string; const Ps: TPosArr): TPosArr;
var
  i, q: Integer;
begin
  Result := nil;
  for i := 0 to High(Ps) do
  begin
    q := Ps[i];
    while (q <= Length(S)) and (S[q] <> ' ') do
      Inc(q);
    if q > Ps[i] then
      AddPos(Result, q);
  end;
end;

{ Q = "'" + 1 a 40 caracteres sem "'" + "'" }
function Q(const S: string; const Ps: TPosArr): TPosArr;
var
  i, p, q2: Integer;
begin
  Result := nil;
  for i := 0 to High(Ps) do
  begin
    p := Ps[i];
    if (p > Length(S)) or (S[p] <> '''') then
      Continue;
    q2 := p + 1;
    while (q2 <= Length(S)) and (S[q2] <> '''') and (q2 - p <= 41) do
      Inc(q2);
    if (q2 <= Length(S)) and (S[q2] = '''') and (q2 - p - 1 >= 1) and (q2 - p - 1 <= 40) then
      AddPos(Result, q2 + 1);
  end;
end;

{ até 60 caracteres sem ".", ";" e "?", terminando em "?" }
function Hint60(const S: string; const Ps: TPosArr): TPosArr;
var
  i, p, q2: Integer;
begin
  Result := nil;
  for i := 0 to High(Ps) do
  begin
    p := Ps[i];
    q2 := p;
    while (q2 <= Length(S)) and not (S[q2] in ['.', ';', '?']) do
      Inc(q2);
    if (q2 > p) and (q2 - p <= 60) and (q2 <= Length(S)) and (S[q2] = '?') then
      AddPos(Result, q2 + 1);
  end;
end;

{ 4 a 6 dígitos hexa }
function Hex46(const S: string; const Ps: TPosArr): TPosArr;
var
  i, n: Integer;
begin
  Result := nil;
  for i := 0 to High(Ps) do
  begin
    n := 0;
    while (Ps[i] + n <= Length(S)) and (S[Ps[i] + n] in ['0'..'9', 'a'..'f']) and (n < 6) do
    begin
      Inc(n);
      if n >= 4 then
        AddPos(Result, Ps[i] + n);
    end;
  end;
end;

{ ---- the grammar G ---- }

function Sev(const S: string; const Ps: TPosArr): TPosArr;
begin
  Result := L1(S, Lit(S, Lit(S, Ps, SevList), [':', ' -', ' —']), ' ');
end;

function Lead(const S: string; const Ps: TPosArr): TPosArr;
var
  R: TPosArr;
begin
  R := Union(Path(S, Ps), Num(S, L1(S, Lit(S, Ps, ['line', 'linha']), ' ')));
  Result := L1(S, Lit(S, R, [':', ' -', ' —']), ' ');
end;

function LineNum(const S: string; const Ps: TPosArr): TPosArr;
begin
  Result := Num(S, L1(S, Lit(S, Ps, ['line', 'linha']), ' '));
end;

function Loc(const S: string; const Ps: TPosArr): TPosArr;
var
  A, B: TPosArr;
begin
  A := LineNum(S, L1(S, Lit(S, L1(S, Ps, ' '), ['at', 'on', 'in', 'na', 'no', 'em']), ' '));
  A := Union(A, Path(S, L1(S, Lit(S, L1(S, A, ' '), ['of', 'in', 'do', 'da', 'de', 'em', 'no']), ' ')));
  B := Path(S, L1(S, Lit(S, L1(S, Ps, ' '), ['in', 'of', 'em', 'no', 'do', 'da']), ' '));
  B := Union(B, LineNum(S, L1(S, Lit(S, L1(S, B, ' '), ['at', 'on', 'na', 'em']), ' ')));
  Result := Union(Ps, Union(A, B));
end;

function OptArt(const S: string; const Ps: TPosArr): TPosArr;
begin
  Result := Union(Ps, Lit(S, Ps, ['a ', 'an ', 'the ', 'uma ', 'um ']));
end;

function PyMsg(const S: string; const Ps: TPosArr): TPosArr;
var
  R, X: TPosArr;
begin
  { sintaxe }
  X := L1(S, Ps, 'invalid syntax');
  R := Union(X, Hint60(S, L1(S, Lit(S, L1(S, X, '. '), ['perhaps', 'maybe', 'did you mean']), ' ')));
  X := Q(S, L1(S, Ps, 'invalid character '));
  R := Union(R, Union(X, L1(S, Hex46(S, L1(S, X, ' (u+')), ')')));
  R := Union(R, L1(S, Lit(S, L1(S, Ps, 'invalid '), ['decimal', 'hexadecimal', 'octal', 'binary', 'imaginary']),
    ' literal'));
  { strings }
  X := L1(S, Ps, 'unterminated ');
  X := L1(S, Union(X, L1(S, X, 'triple-quoted ')), 'string literal');
  R := Union(R, Union(X, L1(S, Num(S, L1(S, X, ' (detected at line ')), ')')));
  R := Union(R, Lit(S, Ps, ['eol while scanning string literal', 'eof while scanning triple-quoted string literal']));
  { indentação e fim inesperado }
  R := Union(R, L1(S, Ps, 'unexpected indent'));
  R := Union(R, L1(S, Ps, 'unexpected eof while parsing'));
  R := Union(R, L1(S, Ps, 'unexpected character after line continuation character'));
  R := Union(R, L1(S, Ps, 'unindent does not match any outer indentation level'));
  X := L1(S, Ps, 'expected an indented block');
  R := Union(R, Union(X, Num(S, L1(S, Q(S, L1(S, X, ' after ')), ' statement on line '))));
  R := Union(R, Q(S, L1(S, Ps, 'expected ')));
  R := Union(R, L1(S, Ps, 'inconsistent use of tabs and spaces in indentation'));
  { parênteses }
  R := Union(R, Q(S, L1(S, Ps, 'unmatched ')));
  R := Union(R, L1(S, Q(S, Ps), ' was never closed'));
  X := Q(S, L1(S, Q(S, L1(S, Ps, 'closing parenthesis ')), ' does not match opening parenthesis '));
  R := Union(R, Union(X, Num(S, L1(S, X, ' on line '))));
  { outras }
  X := L1(S, Q(S, L1(S, Ps, '(unicode error) ')), ' codec can''t decode byte');
  X := Num(S, L1(S, Union(X, L1(S, X, 's')), ' in position '));
  R := Union(R, Union(X, L1(S, Word(S, L1(S, Lit(S, L1(S, X, ': '), ['truncated', 'malformed']), ' \')),
    ' escape')));
  X := Q(S, L1(S, Ps, 'missing parentheses in call to '));
  R := Union(R, Union(X, Hint60(S, L1(S, X, '. did you mean '))));
  Result := R;
end;

function Never(const S: string; const Ps: TPosArr): TPosArr;
var
  X, W, E: TPosArr;
  n: Integer;
begin
  X := Union(Ps, Lit(S, Ps, ['the ', 'o ', 'a ']));
  W := X;
  for n := 1 to 3 do
  begin
    W := L1(S, Word(S, W), ' ');
    X := Union(X, W);
  end;
  X := L1(S, Lit(S, X, ['value', 'string', 'literal', 'quote', 'valor', 'aspas']), ' ');
  E := Lit(S, Lit(S, Lit(S, X, ['is ', 'was ']), ['never ', 'not ']), ['closed', 'terminated']);
  W := Lit(S, L1(S, Lit(S, X, ['nunca é', 'não é', 'não foi', 'nunca foi']), ' fechad'), ['o', 'a']);
  Result := Union(E, Union(W, L1(S, W, 's')));
end;

function Core(const S: string; const Ps: TPosArr): TPosArr;
var
  A, B, T: TPosArr;
begin
  A := Loc(S, Lit(S, Ps, PyClassList));
  T := L1(S, A, ': ');
  A := Union(A, Loc(S, Union(PyMsg(S, T), Lit(S, OptArt(S, T), HeadList))));
  B := Loc(S, Lit(S, OptArt(S, Ps), HeadList));
  T := L1(S, B, ': ');
  B := Union(B, Union(Loc(S, Lit(S, OptArt(S, T), HeadList)), Never(S, T)));
  Result := Union(A, B);
end;

function FileObj(const S: string; const Ps: TPosArr): TPosArr;
var
  X: TPosArr;
begin
  X := Union(Ps, L1(S, Ps, 'the '));
  X := Union(X, Lit(S, X, ['test ', 'source ']));
  Result := Lit(S, X, ['file', 'module', 'script']);
end;

function FileObjPt(const S: string; const Ps: TPosArr): TPosArr;
begin
  Result := Lit(S, L1(S, Lit(S, Ps, ['o', 'a']), ' '), ['arquivo', 'módulo', 'script']);
end;

function ParseConseq(const S: string; const Ps: TPosArr): TPosArr;
begin
  Result := Lit(S, L1(S, FileObj(S, Ps), ' '), ['is unparseable', 'is uncompilable', 'cannot be parsed',
    'does not compile', 'fails to compile', 'fails to parse']);
  Result := Union(Result, L1(S, FileObjPt(S, Ps), ' não compila'));
end;

function Conseq(const S: string; const Ps: TPosArr): TPosArr;
var
  R: TPosArr;
begin
  R := Lit(S, L1(S, FileObj(S, L1(S, Lit(S, Ps, ['makes', 'leaves', 'renders']), ' ')), ' '),
    ['unparseable', 'unimportable', 'uncompilable', 'not importable']);
  R := Union(R, FileObj(S, L1(S, Ps, 'breaks ')));
  R := Union(R, Lit(S, L1(S, FileObj(S, Ps), ' '), ['is unparseable', 'is unimportable', 'is not importable',
    'is uncompilable', 'cannot be parsed', 'does not compile', 'fails to compile', 'fails to import',
    'fails to parse']));
  R := Union(R, Lit(S, L1(S, FileObjPt(S, L1(S, Lit(S, Ps, ['torna', 'deixa']), ' ')), ' '),
    ['não importável', 'inválido']));
  R := Union(R, Lit(S, L1(S, FileObjPt(S, Ps), ' '), ['não compila', 'não é importável']));
  Result := R;
end;

function Claim(const S: string; const Ps: TPosArr): TPosArr;
var
  X, C: TPosArr;
begin
  X := Union(Ps, Sev(S, Ps));
  X := Union(X, Lead(S, X));
  C := Core(S, X);
  Result := Union(C, Conseq(S, Lit(S, C, ['; ', ', ', ' and ', ' so ', ' e ', ' então ', ' - ', ' — ', ' '])));
  Result := Union(Result, Core(S, L1(S, Conseq(S, X), ': ')));
  Result := Union(Result, ParseConseq(S, X));
end;

{ ---- the two predicates ---- }

function SyntaxClaimNormalize(const T: string): string;
var
  i: Integer;
  C: Char;
begin
  Result := '';
  for i := 1 to Length(T) do
  begin
    C := T[i];
    if C in ['`', '"'] then
      Continue;
    if C in [#9, #10, #13] then
      C := ' ';
    if (C = ' ') and (Result <> '') and (Result[Length(Result)] = ' ') then
      Continue;
    Result := Result + C;
  end;
  Result := Trim(LowerCase(Result));
  while (Result <> '') and (Result[Length(Result)] = '.') do
    SetLength(Result, Length(Result) - 1);
end;

function SyntaxClaimStrict(const T: string): Boolean;
var
  S: string;
  R: TPosArr;
  i: Integer;
begin
  Result := False;
  S := SyntaxClaimNormalize(T);
  if S = '' then
    Exit;
  R := Claim(S, At(1));
  for i := 0 to High(R) do
    if R[i] = Length(S) + 1 then
      Exit(True);
end;

function SyntaxClaimMentions(const T: string): Boolean;
var
  S: string;
  i: Integer;
begin
  Result := True;
  S := SyntaxClaimNormalize(T);
  for i := 0 to High(PyClassList) do
    if Pos(PyClassList[i], S) > 0 then
      Exit;
  for i := 0 to High(HeadList) do
    if Pos(HeadList[i], S) > 0 then
      Exit;
  for i := 0 to High(MentionExtra) do
    if Pos(MentionExtra[i], S) > 0 then
      Exit;
  Result := False;
end;

end.
