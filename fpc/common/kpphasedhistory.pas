unit kpphasedhistory;

{$mode objfpc}{$H+}

{ The run history and the chronic-inconclusive warning.
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, kpphasedclaims, kpphasedmatrix, kpphasedoutcome, kpphasedreport;

function DefaultHistoryPath(const XdgStateHome, Home: string): string;
{ the history file of KP_REVIEW_PHASED_HISTORY; '' = off }
function HistoryPathFromEnv: string;
{ 5.27, contract 3: the history path for a platform; outside UNIX the history is off, as with 'off' }
function HistoryPathFor(IsUnix: Boolean; const Setting, XdgStateHome, Home: string): string;
function HistoryLine(const At, Mode, Repo: string; Conclusive: Boolean; const Reason: string): string;
{ appends one line (one write, O_NOFOLLOW, dir 0700, file 0600, rotated past 1 MiB); False + Why on failure }
function AppendHistoryLine(const Path, Line: string; out Why: string): Boolean;
{ the last lines of the history (at most its final 64 KiB) }
function ReadHistoryTail(const Path: string): TStrArr;
{ KP_REVIEW_PHASED_CHRONIC_N: 2..50, anything else 3 }
function ParseChronicN(const S: string): Integer;
{ the last N lines are all valid, not conclusive and for the same reason }
function DetectChronic(const Lines: TStrArr; N: Integer; out Reason: string): Boolean;
function ChronicHint(const Reason: string): string;
procedure RecordPhasedHistory(Mode: TPhasedMatrixMode; const Repo, Status: string; const O: TOutcome;
  var Extras: TPhasedReportExtras; var TextErr: string);
function ChronicStdoutLine(const Extras: TPhasedReportExtras): string;

implementation

uses
{$IFDEF UNIX}
  BaseUnix,
{$ENDIF}
  fpjson, jsonparser, DateUtils, kpcommon, kpreviewtier0, kpsecuretemp, kpsqlitero, kpphasedlog,
  kpphasedrefusal, kpphasedargs, kpphasedstage1, kpphasedrunstate, kpphasedspend;

const
  HistoryRotateBytes = 1024 * 1024;
  HistoryTailBytes = 64 * 1024;
  ChronicNDefault = 3;

function DefaultHistoryPath(const XdgStateHome, Home: string): string;
begin
  if Trim(XdgStateHome) <> '' then
    Result := IncludeTrailingPathDelimiter(XdgStateHome) + 'kp' + DirectorySeparator + 'review-phased-history.jsonl'
  else if Trim(Home) <> '' then
    Result := IncludeTrailingPathDelimiter(Home) + '.local' + DirectorySeparator + 'state' + DirectorySeparator + 'kp' +
      DirectorySeparator + 'review-phased-history.jsonl'
  else
    Result := '';
end;

function HistoryPathFor(IsUnix: Boolean; const Setting, XdgStateHome, Home: string): string;
begin
  { 5.27, contract 3: outside UNIX the history is off in silence, as with KP_REVIEW_PHASED_HISTORY=off }
  if (not IsUnix) or (Setting = 'off') then
    Exit('');
  if Setting <> '' then
    Exit(Setting);
  Result := DefaultHistoryPath(XdgStateHome, Home);
end;

function HistoryPathFromEnv: string;
begin
  Result := HistoryPathFor({$IFDEF UNIX}True{$ELSE}False{$ENDIF}, KpGetenv('KP_REVIEW_PHASED_HISTORY'),
    KpGetenv('XDG_STATE_HOME'), KpGetenv('HOME'));
end;

{ only the characters of a timestamp, a mode, a validated slug and an enum: nothing else reaches the file }
function HistoryField(const S: string): string;
var
  i: Integer;
begin
  Result := '';
  for i := 1 to Length(S) do
    if S[i] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '-', '.', '/', ':'] then
      Result := Result + S[i];
  Result := Copy(Result, 1, 128);
end;

function HistoryLine(const At, Mode, Repo: string; Conclusive: Boolean; const Reason: string): string;
begin
  Result := '{"v":1,"at":"' + HistoryField(At) + '","mode":"' + HistoryField(Mode) + '","repo":"' +
    HistoryField(Repo) + '","conclusive":' + BoolToStr(Conclusive, 'true', 'false') + ',"reason":';
  if Conclusive or (Reason = '') then
    Result := Result + 'null}'
  else
    Result := Result + '"' + HistoryField(Reason) + '"}';
end;

{ #553: Line plus budget_s and top_call when the budget or the per-call cap cut something; v stays 1, because the
  autodiagnosis reads v, conclusive and reason only }
function WithTopCall(const Line: string): string;
var
  Top: TTopCall;
  J: TJSONObject;
begin
  Result := Line;
  Top := PhasedTopCall;
  if not Top.Found then
    Exit;
  Top.Profile := HistoryField(Top.Profile);
  J := TopCallJson(Top);
  try
    J.CompressedJSON := True;
    Result := Copy(Line, 1, Length(Line) - 1) + ',"budget_s":' + IntToStr(GBudgetMs div 1000) + ',"top_call":' +
      J.AsJSON + '}';
  finally
    J.Free;
  end;
end;

{$IFDEF UNIX}
{ creates the missing directories of Dir, each 0700; an existing one keeps its mode }
function MakeHistoryDirs(const Dir: string; out Why: string): Boolean;
var
  Parent: string;
  Err: LongInt;
begin
  Why := '';
  if (Dir = '') or DirectoryExists(Dir) then
    Exit(True);
  Parent := ExtractFileDir(ExcludeTrailingPathDelimiter(Dir));
  if (Parent <> '') and (Parent <> Dir) and not MakeHistoryDirs(Parent, Why) then
    Exit(False);
  if FpMkdir(PChar(Dir), &700) <> 0 then
  begin
    { 5.27: the errno of the mkdir, read before the stat of DirectoryExists changes it }
    Err := fpgeterrno;
    if not DirectoryExists(Dir) then
    begin
      Why := 'não cria o diretório ' + Dir + ' (errno ' + IntToStr(Err) + ')';
      Exit(False);
    end;
  end;
  Result := True;
end;
{$ENDIF}

function AppendHistoryLine(const Path, Line: string; out Why: string): Boolean;
{$IFDEF UNIX}
var
  St: stat;
  Fd: Longint;
  Buf: string;
{$ENDIF}
begin
  Result := False;
  Why := '';
{$IFDEF UNIX}
  if Path = '' then
  begin
    Why := 'caminho vazio';
    Exit;
  end;
  if not MakeHistoryDirs(ExtractFileDir(Path), Why) then
    Exit;
  if FpLstat(PChar(Path), St) = 0 then
  begin
    if fpS_ISLNK(St.st_mode) then
    begin
      Why := 'link simbólico no lugar do arquivo';
      Exit;
    end;
    if not fpS_ISREG(St.st_mode) then
    begin
      Why := 'não é um arquivo regular';
      Exit;
    end;
    if St.st_size > HistoryRotateBytes then
      if FpRename(PChar(Path), PChar(Path + '.1')) <> 0 then
      begin
        Why := 'não roda o arquivo (errno ' + IntToStr(fpgeterrno) + ')';
        Exit;
      end;
  end;
  Fd := FpOpen(PChar(Path), O_WRONLY or O_APPEND or O_CREAT or O_NOFOLLOW, &600);
  if Fd < 0 then
  begin
    Why := 'não abre o arquivo (errno ' + IntToStr(fpgeterrno) + ')';
    Exit;
  end;
  try
    if (FpFStat(Fd, St) <> 0) or not fpS_ISREG(St.st_mode) then
    begin
      Why := 'não é um arquivo regular';
      Exit;
    end;
    { one write of a short line: two runs at once never interleave inside a line }
    Buf := Line + #10;
    if FpWrite(Fd, Buf[1], Length(Buf)) <> Length(Buf) then
    begin
      Why := 'escrita incompleta (errno ' + IntToStr(fpgeterrno) + ')';
      Exit;
    end;
    Result := True;
  finally
    FpClose(Fd);
  end;
{$ELSE}
  Why := 'sem suporte nesta plataforma';
{$ENDIF}
end;

function ReadHistoryTail(const Path: string): TStrArr;
{$IFDEF UNIX}
var
  Fd: Longint;
  St: stat;
  Off: Int64;
  Buf: string;
  n: TSsize;
  SL: TStringList;
  i, First: Integer;
{$ENDIF}
begin
  Result := nil;
{$IFDEF UNIX}
  Fd := FpOpen(PChar(Path), O_RDONLY or O_NOFOLLOW);
  if Fd < 0 then
    Exit;
  try
    if (FpFStat(Fd, St) <> 0) or not fpS_ISREG(St.st_mode) then
      Exit;
    Off := St.st_size - HistoryTailBytes;
    if Off < 0 then
      Off := 0;
    if FpLseek(Fd, Off, Seek_Set) < 0 then
      Exit;
    SetLength(Buf, St.st_size - Off);
    if Length(Buf) = 0 then
      Exit;
    n := FpRead(Fd, Buf[1], Length(Buf));
    if n <= 0 then
      Exit;
    SetLength(Buf, n);
  finally
    FpClose(Fd);
  end;
  SL := TStringList.Create;
  try
    SL.Text := Buf;
    { a read from the middle of the file starts inside a line: that partial line is dropped }
    First := 0;
    if Off > 0 then
      First := 1;
    for i := First to SL.Count - 1 do
      if Trim(SL[i]) <> '' then
      begin
        SetLength(Result, Length(Result) + 1);
        Result[High(Result)] := SL[i];
      end;
  finally
    SL.Free;
  end;
{$ENDIF}
end;

function ParseChronicN(const S: string): Integer;
begin
  if not TryStrToInt(Trim(S), Result) or (Result < 2) or (Result > 50) then
    Result := ChronicNDefault;
end;

{ 5.27, contract 7: a run closed by the tier-0 (llm_not_run) is a decision, not a failure: its line stays in
  the history and neither counts for the autodiagnosis nor breaks a sequence }
function WithoutLlmNotRun(const Lines: TStrArr): TStrArr;
var
  i: Integer;
  D, F: TJSONData;
  Skip: Boolean;
begin
  Result := nil;
  for i := 0 to High(Lines) do
  begin
    Skip := False;
    try
      D := GetJSON(Lines[i]);
      try
        if D is TJSONObject then
        begin
          F := TJSONObject(D).Find('reason');
          Skip := (F <> nil) and (F.JSONType = jtString) and (F.AsString = 'llm_not_run');
        end;
      finally
        D.Free;
      end;
    except
      Skip := False;
    end;
    if not Skip then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Lines[i];
    end;
  end;
end;

function DetectChronic(const Lines: TStrArr; N: Integer; out Reason: string): Boolean;
var
  i: Integer;
  D, F: TJSONData;
  Why: string;
  Same: Boolean;
  Kept: TStrArr;
begin
  Reason := '';
  Result := False;
  Kept := WithoutLlmNotRun(Lines);
  if (N < 1) or (Length(Kept) < N) then
    Exit;
  for i := Length(Kept) - N to High(Kept) do
  begin
    try
      D := GetJSON(Kept[i]);
    except
      Exit;
    end;
    try
      Same := False;
      Why := '';
      if D is TJSONObject then
      begin
        F := TJSONObject(D).Find('v');
        Same := (F <> nil) and (F.JSONType = jtNumber) and (F.AsInt64 = 1);
        F := TJSONObject(D).Find('conclusive');
        Same := Same and (F <> nil) and (F.JSONType = jtBoolean) and not F.AsBoolean;
        F := TJSONObject(D).Find('reason');
        Same := Same and (F <> nil) and (F.JSONType = jtString);
        if Same then
          Why := F.AsString;
        Same := Same and (Why <> '');
      end;
    finally
      D.Free;
    end;
    if not Same then
      Exit;
    if Reason = '' then
      Reason := Why
    else if Why <> Reason then
    begin
      Reason := '';
      Exit;
    end;
  end;
  Result := True;
end;

function ChronicHint(const Reason: string): string;
begin
  if Reason = 'tier_blocked' then
    Result := 'um perfil da escada está bloqueado (veja "disjuntor aberto"); troque o 1º perfil ou espere a cota voltar'
  else if Reason = 'budget_exhausted' then
    Result := 'a rodada não cabe no orçamento; aumente o teto do chamador, baixe KP_REVIEW_PHASED_MAX_FILES ' +
      'ou ponha um perfil mais rápido no 1º tier'
  else if Reason = 'harness_error' then
    Result := 'as chamadas ao harness falham; rode kp-health e leia o stderr da rodada'
  else if Reason = 'format_error' then
    Result := 'o modelo responde fora do contrato; troque o perfil ou o modelo do estágio na matriz'
  else if Reason = 'external_not_authorized' then
    Result := 'a escada depende de um perfil externo sem consentimento; use --allow-external-tier ou ponha um ' +
      'perfil local na escada'
  else if Reason = 'run_error' then
    Result := 'a rodada para com erro dentro do estágio 2; leia o stderr (skill ausente ou matriz quebrada)'
  else if Reason = 'nothing_reviewed' then
    Result := 'nenhuma pergunta chega ao modelo; confira os filtros "when" da matriz e os arquivos do diff'
  else if Reason = 'llm_not_run' then
    Result := 'o tier-0 fecha a rodada sem LLM; é o esperado com veredito monitor do tier-0'
  else if Reason = 'unverified_claims' then
    Result := 'as alegações ficam sem veredito; confira o estágio de validação da matriz e o perfil dele'
  else if Reason = 'claims_capped' then
    Result := 'alegações cortadas pelo limite; aumente KP_REVIEW_PHASED_MAX_CLAIMS'
  else if Reason = 'files_skipped' then
    Result := 'arquivos fora do estágio 2 por limite; aumente KP_REVIEW_PHASED_MAX_FILES ou ' +
      'KP_REVIEW_PHASED_MAX_FILE_BYTES'
  else if Reason = 'files_isolated' then
    Result := 'arquivos isolados do contexto; confira o grounding e os caminhos do diff'
  else
    Result := 'veja o stderr da rodada';
end;

{ 5.25, contract 5: one line of this run in the history, then the autodiagnosis over the last lines.
  Any failure is one line on stderr and no autodiagnosis: never a change of status, outcome or exit. }
procedure RecordPhasedHistory(Mode: TPhasedMatrixMode; const Repo, Status: string; const O: TOutcome;
  var Extras: TPhasedReportExtras; var TextErr: string);
var
  Path, Why, ModeTxt, RepoTxt, Reason: string;
  N: Integer;
begin
  { 5.28: the run computed its outcome (never a refusal); the log has it even without --json-out }
  NotePhasedOutcomeComputed;
  PhasedLogNoteOutcome(Status, O.Conclusive, O.Reason, O.Reasons);
  Stage1NoteOutcome(Status, O);
  Extras.ChronicRuns := 0;
  Extras.ChronicReason := '';
  Extras.ChronicHint := '';
  Path := HistoryPathFromEnv;
  if Path = '' then
    Exit;
  if Mode = pmmBase then
    ModeTxt := 'base'
  else
    ModeTxt := 'pr';
  RepoTxt := '';
  if IsRepoSlug(Repo) then
    RepoTxt := Repo;
  if not AppendHistoryLine(Path, WithTopCall(HistoryLine(FormatDateTime('yyyy-mm-dd"T"hh:nn:ss"Z"',
    LocalTimeToUniversal(Now)), ModeTxt, RepoTxt, O.Conclusive, O.Reason)), Why) then
  begin
    TextErr := TextErr + 'kp-review-phased: histórico do autodiagnóstico indisponível: ' + Why + LineEnding;
    Exit;
  end;
  N := ParseChronicN(KpGetenv('KP_REVIEW_PHASED_CHRONIC_N'));
  { 5.27: a run closed by the tier-0 never fires the warning }
  if (O.Reason <> 'llm_not_run') and DetectChronic(ReadHistoryTail(Path), N, Reason) then
  begin
    Extras.ChronicRuns := N;
    Extras.ChronicReason := Reason;
    Extras.ChronicHint := ChronicHint(Reason);
  end;
end;

function ChronicStdoutLine(const Extras: TPhasedReportExtras): string;
begin
  Result := '';
  if (Extras.ChronicRuns >= 2) and (Extras.ChronicReason <> '') then
    Result := '- autodiagnóstico: inconclusivo crônico: ' + Extras.ChronicReason + ' nas últimas ' +
      IntToStr(Extras.ChronicRuns) + ' rodadas; causa provável: ' + Extras.ChronicHint + LineEnding;
end;

end.
