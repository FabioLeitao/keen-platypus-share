unit kpphasedargs;

{$mode objfpc}{$H+}

{ The argv and the environment become options.
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, fpjson;

const
  ExitPhasedFail = 1;
  ExitPhasedUsage = 2;
  GroundingFull = 'full';
  GroundingDiffOnly = 'diff_only';
  ResultMarker = '## Phased result';

type
  TPhasedOptions = record
    Help: Boolean;
    UsageError: Boolean;
    UsageMsg: string;
    PR: string;
    Base: string;     { kp-review-phased pre-PR local diff (--base REF) }
    Repo: string;
    Model: string;
    Provider: string;
    ProviderExplicit: Boolean;
    PassID: string;
    BaselineReport: string;
    AllowExternal: Boolean;
    DiffOnly: Boolean;
    Issue: string;      { kp-issue-triage subject }
    ScanPath: string;
    Target: string;     { kp-validate-phased: the host to recon (positional) }
    Finding: string;    { kp-validate-phased: assess exactly this open-port line, no recon (TUI judge) }
    AnswerOnly: Boolean; { kp-validate-phased: print only the answers, for a caller that shows them }
    ReceiptPath: string; { kp-review-phased --base: optional JSON run receipt (#233) }
    JsonOutPath: string; { machine-readable phased report for TUI (#288) }
    LogDir: string;      { 5.28: the caller's directory of the run log (--log-dir) }
    UsageArg: string;    { 5.28: the canonical name of the option a UsageError refused }
  end;


function PhasedUsage: string;
function ParsePhasedArgs(const Args: array of string): TPhasedOptions;
function IsPositiveInt(const S: string): Boolean;
function IsRepoSlug(const S: string): Boolean;
function EnvInt(const Name: string; Default: Integer): Integer;
function EnvVarDefined(const Name: string): Boolean;
function NonNegInt(Obj: TJSONObject; const Key: string; out V: Integer): Boolean;

implementation

uses
  jsonparser, DateUtils, kpcommon, kpreviewtier0, kpsecuretemp, kpsqlitero, kpphasedlog, kpphasedrefusal;

function PhasedUsage: string;
begin
  Result :=
    'uso: kp-review-phased --pr NUMERO --repo OWNER/REPO [--provider ladder|<perfil do harness>] [--allow-external-tier]' +
    LineEnding +
    '     kp-review-phased --base REF [--repo OWNER/REPO] [--allow-external-tier]  (diff REF...HEAD no worktree, sem PR; issue #233)' +
    LineEnding +
    '     kp-issue-triage --issue NUMERO --repo OWNER/REPO [--scan-path PATH]  (mesmo binário; a issue é dado não confiável)' +
    LineEnding +
    '     kp-validate-phased ALVO [--finding LINHA] [--answer-only] [--provider ...] [--allow-external-tier]  (mesmo binário; a saída do recon é dado não confiável)' +
    LineEnding +
    '                       [--model MODELO] [--pass-id ID] [--baseline-report PATH]' + LineEnding +
    '                       [--diff-only] [--receipt PATH] [--json-out PATH] [--log-dir DIR]' + LineEnding +
    'KP_REVIEW_ROOT: checkout alvo (obrigatório para PR de outro repositório); origin deve bater com --repo, arquivos da PR presentes e HEAD = head da PR (falha fechada: repo_mismatch / checkout_missing / ref_mismatch). Sem a variável, o root é o diretório de instalação do KP.' +
    LineEnding +
    'Toda chamada de LLM passa pelo harness (KP_HARNESS_CMD); o perfil sai de ZERO_PROVIDER por chamada.' +
    LineEnding +
    'Escada: KP_REVIEW_LADDER_PROFILES=perfil1,perfil2 (vazio = perfil ativo do harness).' + LineEnding;
end;

function ParsePhasedArgs(const Args: array of string): TPhasedOptions;
var
  i: Integer;
  A, V: string;
begin
  Result.Help := False;
  Result.UsageError := False;
  Result.UsageMsg := '';
  Result.PR := '';
  Result.Base := '';
  Result.Repo := '';
  Result.Model := '';
  Result.Provider := 'ladder';
  Result.ProviderExplicit := False;
  Result.PassID := '';
  Result.BaselineReport := '';
  Result.AllowExternal := False;
  Result.DiffOnly := False;
  Result.Issue := '';
  Result.ScanPath := '';
  Result.Target := '';
  Result.Finding := '';
  Result.AnswerOnly := False;
  Result.ReceiptPath := '';
  Result.JsonOutPath := '';
  Result.LogDir := '';
  Result.UsageArg := '';
  i := 0;
  while i <= High(Args) do
  begin
    A := Args[i];
    if (A = '--help') or (A = '-h') then
      Result.Help := True
    else if A = '--allow-external-tier' then
      Result.AllowExternal := True
    else if A = '--diff-only' then
      Result.DiffOnly := True
    else if A = '--answer-only' then
      Result.AnswerOnly := True
    else if PhasedOptionTakesValue(A) then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.UsageMsg := 'kp-review-phased: ' + A + ' exige um valor';
        Result.UsageArg := PhasedRefusalArg(A);
        Exit;
      end;
      V := Args[i + 1];
      if A = '--pr' then
        Result.PR := V
      else if A = '--base' then
        Result.Base := V
      else if A = '--issue' then
        Result.Issue := V
      else if A = '--scan-path' then
        Result.ScanPath := V
      else if A = '--finding' then
        Result.Finding := V
      else if A = '--repo' then
        Result.Repo := V
      else if A = '--model' then
        Result.Model := V
      else if A = '--provider' then
      begin
        Result.Provider := V;
        Result.ProviderExplicit := True;
      end
      else if A = '--pass-id' then
        Result.PassID := V
      else if A = '--receipt' then
        Result.ReceiptPath := V
      else if A = '--json-out' then
        Result.JsonOutPath := V
      else if A = '--log-dir' then
        Result.LogDir := V
      else
        Result.BaselineReport := V;
      Inc(i);
    end
    else if (A <> '') and (A[1] <> '-') and (Result.Target = '') then
      Result.Target := A
    else
    begin
      Result.UsageError := True;
      Result.UsageMsg := 'kp-review-phased: opção desconhecida: ' + A;
      if (A <> '') and (A[1] <> '-') then
        Result.UsageArg := RefArgPositional
      else
        Result.UsageArg := RefArgUnknown;
      Exit;
    end;
    Inc(i);
  end;
  if (not Result.UsageError) and (not Result.Help) then
  begin
    if (Result.Base <> '') and (Result.PR <> '') then
    begin
      Result.UsageError := True;
      Result.UsageMsg := 'kp-review-phased: --base e --pr são excludentes';
      Result.UsageArg := '--pr';
    end
    else if (Result.Base <> '') and (Result.Issue <> '') then
    begin
      Result.UsageError := True;
      Result.UsageMsg := 'kp-review-phased: --base e --issue são excludentes';
      Result.UsageArg := '--issue';
    end;
  end;
end;

function IsPositiveInt(const S: string): Boolean;
var
  i: Integer;
begin
  Result := (S <> '') and (S[1] in ['1'..'9']);
  if not Result then
    Exit;
  for i := 2 to Length(S) do
    if not (S[i] in ['0'..'9']) then
      Exit(False);
end;

{ OWNER/REPO exactly as GitHub allows it: one slash, both parts non-empty, only letters, digits, '.', '_' and '-'.
  The value is concatenated into the API path repos/<repo>/pulls/<n>/files, so nothing that could rewrite that path
  (a second slash, '..', '?', '#', a space) may pass. Existence is not checked here: the first gh call does that. }
function IsRepoSlug(const S: string): Boolean;
var
  i, Slash: Integer;
  RepoPart: string;
begin
  Result := False;
  Slash := Pos('/', S);
  if (Slash < 2) or (Slash = Length(S)) then
    Exit;
  RepoPart := Copy(S, Slash + 1, Length(S));
  if (Pos('/', RepoPart) > 0) or (RepoPart = '.') or (RepoPart = '..') then
    Exit;
  if S[1] in ['-', '.'] then
    Exit;
  for i := 1 to Length(S) do
    if (S[i] <> '/') and not (S[i] in ['A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-']) then
      Exit;
  Result := True;
end;

{ ---- harness plumbing ---- }

function EnvInt(const Name: string; Default: Integer): Integer;
begin
  Result := StrToIntDef(Trim(KpGetenv(Name)), Default);
  if Result <= 0 then
    Result := Default;
end;

{ ---- keen-platypus#465: skeletons ---- }

{ ---- keen-platypus#465: model and tokens of each call ---- }

function EnvVarDefined(const Name: string): Boolean;
var
  i: Integer;
begin
  if KpGetenv(Name) <> '' then
    Exit(True);
  for i := 1 to GetEnvironmentVariableCount do
    if Pos(Name + '=', GetEnvironmentString(i)) = 1 then
      Exit(True);
  Result := False;
end;

function NonNegInt(Obj: TJSONObject; const Key: string; out V: Integer): Boolean;
var
  D: TJSONData;
begin
  V := 0;
  D := Obj.Find(Key);
  if D = nil then
    Exit(True);
  if (D.JSONType <> jtNumber) or not (D is TJSONIntegerNumber) and not (D is TJSONInt64Number) then
    Exit(False);
  if (D.AsInt64 < 0) or (D.AsInt64 > High(Integer)) then
    Exit(False);
  V := D.AsInteger;
  Result := True;
end;

end.
