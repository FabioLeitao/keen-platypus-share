unit kpphasedissue;

{$mode objfpc}{$H+}

{ The issue and ports modes (kp-validate-phased).
  Split out of kpreviewphased by task 5.29 (ADR-0023); kpreviewphased re-exports it. }

interface

uses
  Classes, SysUtils, kpreviewgrounding;

function IsOpenPortLine(const Line: string): Boolean;
function RunIssueCore(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer; var Flushed: Integer): Boolean;
function RunPortsCore(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer; var Flushed: Integer): Boolean;

implementation

uses
  fpjson, jsonparser, DateUtils, kpcommon, kpharnessacp, kpreviewtier0, kpsecuretemp, kpsqlitero, kpphasedlog,
  kpphasedrefusal, kpphasedclaims, kpphasedargs, kpphasedprofiles, kpphasedmatrix, kpphasedcall,
  kpphasedreport, kpphasedrun, kpphasedpr, kpphasedllmpool;

{ kp-issue-triage: the issue text is UNTRUSTED data (KP #215). Everything that parses it and
  confines a path stays in Go (kp-issue-prep, RE2); the questions go through the harness. }
function RunIssueCore(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer; var Flushed: Integer): Boolean;
var
  Opt: TPhasedOptions;
  RepoDir, RootDir, BinDir, Title, Body, Combined, Msg, Info, Grounding, MatrixPath, SessPrefix,
    Scanner, ScanOne, PassID, Transport, PrepBin, PathsText,
    Status, Report, CrAbs, ErrMsg, Line, SemDir, SemJson, ScanDir, ScanJson: string;
  Code, i, TimeoutS, MaxTurns: Integer;
  C: TAskCtx;
  Profiles: TProfileList;
  Names, ScanPaths, Rejected, AnswerIds, AnswerTexts: TStrArr;
  Stages: TStageList;
  Log, DeniedAll: TStringList;
  Acp: TAcpHelper;
  Data: TJSONData;
  Prep: TJSONObject;
  Arr: TJSONArray;
  TierIn: TReviewTier0Input;
  TierRes: TReviewTier0Result;
  TitleStdErr, BodyStdErr: string;

  procedure FlushErr;
  begin
    if Length(TextErr) > Flushed then
    begin
      Write(StdErr, Copy(TextErr, Flushed + 1, MaxInt));
      Flush(StdErr);
      Flushed := Length(TextErr);
    end;
  end;

  function StrList(A: TJSONArray): TStrArr;
  var
    k: Integer;
  begin
    SetLength(Result, 0);
    if A = nil then
      Exit;
    for k := 0 to A.Count - 1 do
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := A.Strings[k];
    end;
  end;

begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  Acp := nil;
  Log := nil;
  DeniedAll := nil;
  Opt := ParsePhasedArgs(Args);
  if Opt.Help then
  begin
    TextOut := PhasedUsage;
    Exit;
  end;
  if Opt.UsageError then
  begin
    TextErr := Opt.UsageMsg + LineEnding + PhasedUsage;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Opt.PR <> '' then
  begin
    TextErr := 'kp-issue-triage: --pr e --issue são excludentes' + LineEnding;
    SetPhasedRefusal(RefUsageError, '--pr');
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if not IsPositiveInt(Opt.Issue) then
  begin
    TextErr := 'kp-issue-triage: --issue obrigatório (número positivo)' + LineEnding;
    SetPhasedRefusal(RefUsageError, '--issue');
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Opt.Repo = '' then
  begin
    TextErr := 'kp-issue-triage: --repo obrigatório' + LineEnding;
    SetPhasedRefusal(RefUsageError, '--repo');
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if not IsRepoSlug(Opt.Repo) then
  begin
    TextErr := 'kp-issue-triage: --repo deve ser OWNER/REPO (letras, dígitos, ., _ e -)' + LineEnding;
    SetPhasedRefusal(RefUsageError, '--repo');
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Which('gh') = '' then
  begin
    TextErr := 'kp-issue-triage: gh não instalado' + LineEnding;
    SetPhasedRefusal(RefToolMissing, 'gh');
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  if not ResolveTransport(Transport, Msg) then
  begin
    TextErr := 'kp-issue-triage: ' + Msg + LineEnding;
    SetPhasedRefusal(RefConfigError);
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if PhasedParallelPrepareTransport(KpGetenv('KP_REVIEW_PHASED_PARALLEL'), False, Transport, Msg) > 1 then
  begin
    if Msg <> '' then
      TextErr := TextErr + 'kp-issue-triage: ' + Msg + LineEnding;
  end;
  TimeoutS := EnvInt('KP_REVIEW_PHASED_TIMEOUT', 900);
  MaxTurns := EnvInt('KP_REVIEW_PHASED_MAX_TURNS', 12);

  BinDir := KpGetenv('KP_BIN');
  if BinDir <> '' then
    RepoDir := ExpandFileName(BinDir + DirectorySeparator + '..')
  else
  begin
    RepoDir := ResolveRepoRoot(Argv0);
    BinDir := IncludeTrailingPathDelimiter(RepoDir) + 'bin';
  end;
  RootDir := ReviewRoot(RepoDir);
  if not RequireFamilyTable(RepoDir, Argv0, TextErr, ExitCode) then
    Exit(False);
  GRedactBin := LocateGoBinary('kp-redact', 'KP_REDACT_BIN', RepoDir, Argv0);
  if not SetupLadder(Opt, Profiles, Names, Msg) then
  begin
    TextErr := Msg + LineEnding;
    SetPhasedRefusal(RefConfigError);
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  PassID := Opt.PassID;
  if PassID = '' then
    PassID := NowPassID;
  SessPrefix := 'kp-' + SafeIdPart(PassID, 32) + '-p' + IntToStr(GetProcessID);
  TextErr := TextErr + 'kp-issue-triage: pass_id=' + PassID +
    ' (re-run the same command after fixes — round-trip #212)' + LineEnding;

  TextErr := TextErr + '=== kp-issue-triage: metadados da issue #' + Opt.Issue + ' (' + Opt.Repo + ') ===' +
    LineEnding;
  if not RunCaptureStreams('gh', ['issue', 'view', Opt.Issue, '--repo', Opt.Repo, '--json', 'title', '--jq',
    '.title'], 60000, Title, TitleStdErr, Code) or (Code <> 0) then
  begin
    TextErr := TextErr + 'kp-issue-triage: gh issue view falhou (rc=' + IntToStr(Code) + '): ' +
      Copy(Trim(TitleStdErr), 1, 300);
    if Trim(TitleStdErr) = '' then
      TextErr := TextErr + ' ' + Copy(Trim(Title), 1, 300);
    TextErr := TextErr + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  Title := SanitizeOneLine(Title, 200);
  if not RunCaptureStreams('gh', ['issue', 'view', Opt.Issue, '--repo', Opt.Repo, '--json', 'body', '--jq',
    '.body'], 60000, Body, BodyStdErr, Code) or (Code <> 0) then
  begin
    TextErr := TextErr + 'kp-issue-triage: gh issue view falhou (rc=' + IntToStr(Code) + '): ' +
      Copy(Trim(BodyStdErr), 1, 300);
    if Trim(BodyStdErr) = '' then
      TextErr := TextErr + ' ' + Copy(Trim(Body), 1, 300);
    TextErr := TextErr + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  Body := Trim(Body);
  TextErr := TextErr + 'title: ' + Title + LineEnding;

  { deterministic front end: cited paths, confinement, grounding (Go, RE2) }
  PrepBin := LocateGoBinary('kp-issue-prep', 'KP_ISSUE_PREP_BIN', RepoDir, Argv0);
  if PrepBin = '' then
  begin
    TextErr := TextErr + 'kp-issue-triage: kp-issue-prep não encontrado (compile go/kp-issue-prep ou ' +
      'defina KP_ISSUE_PREP_BIN)' + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  if Opt.DiffOnly and (Opt.ScanPath = '') then
    RunCaptureEx(PrepBin, ['--root', RepoDir, '--repo', Opt.Repo, '--diff-only'], 60000, Body, Combined, Code)
  else if Opt.DiffOnly then
    RunCaptureEx(PrepBin, ['--root', RepoDir, '--repo', Opt.Repo, '--diff-only', '--scan-path', Opt.ScanPath],
      60000, Body, Combined, Code)
  else if Opt.ScanPath <> '' then
    RunCaptureEx(PrepBin, ['--root', RepoDir, '--repo', Opt.Repo, '--scan-path', Opt.ScanPath], 60000,
      Body, Combined, Code)
  else
    RunCaptureEx(PrepBin, ['--root', RepoDir, '--repo', Opt.Repo], 60000, Body, Combined, Code);
  Data := nil;
  if (Code <> 0) or (Pos('{', Combined) = 0) then
  begin
    TextErr := TextErr + 'kp-issue-triage: kp-issue-prep falhou (rc=' + IntToStr(Code) + '): ' +
      Copy(Trim(Combined), 1, 300) + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  try
    try
      Data := GetJSON(Copy(Combined, Pos('{', Combined), MaxInt));
    except
      Data := nil;
    end;
    if not (Data is TJSONObject) then
    begin
      TextErr := TextErr + 'kp-issue-triage: resposta do kp-issue-prep inválida' + LineEnding;
      ExitCode := ExitPhasedFail;
      Exit(False);
    end;
    Prep := TJSONObject(Data);
    Grounding := Prep.Get('grounding', GroundingFull);
    ScanPaths := StrList(Prep.Find('scan_paths', jtArray) as TJSONArray);
    Rejected := StrList(Prep.Find('rejected', jtArray) as TJSONArray);
    if not Prep.Get('ok', False) then
    begin
      TextErr := TextErr + 'kp-issue-triage: grounding: ' + Prep.Get('error_code', 'checkout_missing') + ': ' +
        Prep.Get('error_detail', '') + LineEnding;
      ExitCode := ExitPhasedUsage;
      Exit(False);
    end;
  finally
    Data.Free;
  end;
  PathsText := '';
  for i := 0 to High(ScanPaths) do
  begin
    if i > 0 then
      PathsText := PathsText + ' ';
    PathsText := PathsText + ScanPaths[i];
  end;
  if Opt.DiffOnly then
    TextErr := TextErr + 'kp-issue-triage: AVISO — --diff-only (grounding=diff_only); ' +
      'validação de checkout/repo desabilitada.' + LineEnding;
  FlushErr;

  { Stage 1: optional kp-code-review on the cited paths }
  TextErr := TextErr + LineEnding +
    '=== kp-issue-triage: Estágio 1 (kp-code-review opcional em paths citados) ===' + LineEnding;
  Scanner := '';
  if Opt.DiffOnly then
    TextErr := TextErr + '[kp-issue-triage: estágio 1 omitido — --diff-only]' + LineEnding
  else
  begin
    for i := 0 to High(Rejected) do
      Scanner := Scanner + '[kp-issue-triage: path rejeitado (fora do checkout): ' + Rejected[i] + ']' +
        LineEnding;
    SemDir := '';
    SemJson := '';
    ScanDir := '';
    ScanJson := '';
    if not BeginCodeReviewSemgrepJson(SemDir, ErrMsg) then
      SemDir := '';
    if not BeginCodeReviewScannerJson(ScanDir, ErrMsg) then
      ScanDir := '';
    try
      for i := 0 to High(ScanPaths) do
      begin
        Line := IncludeTrailingPathDelimiter(RootDir) + ScanPaths[i];
        if DirectoryExists(Line) then
          Scanner := Scanner + '[kp-issue-triage: ' + ScanPaths[i] +
            ' é um diretório, scanner por arquivo não se aplica, pulando]' + LineEnding
        else if not FileExists(Line) then
          Scanner := Scanner + '[kp-issue-triage: ' + ScanPaths[i] +
            ' não encontrado no checkout, pulando scanner]' + LineEnding
        else
        begin
          if not RunKpBin('kp-code-review', Argv0, 'KP_CODE_REVIEW_BIN', [Line], 300000, CrAbs, ScanOne, Code, ErrMsg) then
          begin
            TextOut := TextOut + ErrMsg + LineEnding;
            TextErr := TextErr + ErrMsg + LineEnding;
            FlushErr;
            ExitCode := ExitPhasedFail;
            Exit(False);
          end;
          MergeSemgrepJson(SemJson, TakeCodeReviewSemgrepJson(SemDir));
          MergeScannerJson(ScanJson, TakeCodeReviewScannerJson(ScanDir));
          Scanner := Scanner + 'kp-bin: kp-code-review `' + CrAbs + '`' + LineEnding + ScanOne + LineEnding;
        end;
      end;
    finally
      DisarmTrustedRuffConfig;
      DisarmTrustedReviewConfig;
      FinishCodeReviewSemgrepJson(SemDir);
      FinishCodeReviewScannerJson(ScanDir);
    end;
  end;
  TextErr := TextErr + Scanner;
  FlushErr;

  { Stage 1.5: tier-0 CLJ }
  TierIn.ScannerText := Scanner;
  TierIn.SemgrepJson := SemJson;
  TierIn.ScannerJson := ScanJson;
  TierIn.PRNumber := Opt.Issue;
  TierIn.PRRepo := Opt.Repo;
  TierIn.PRTitle := Title;
  TierIn.TargetPath := PathsText;
  TierIn.RootDir := RootDir;
  TierIn.DiffText := ReviewSurfaceDiff('', RootDir, ScanPaths);
  TextErr := TextErr + LineEnding + '=== kp-issue-triage: Estágio 1.5 (tier-0 CLJ Remora externo) ===' +
    LineEnding;
  PhasedLogSetStage('tier0');
  RunReviewCljTier0(Argv0, TierIn, TierRes);
  PhasedLogSetStage('stage2');
  TextErr := TextErr + TierRes.Summary + LineEnding;
  FlushErr;
  if TierRes.StrictBlocked then
  begin
    TextErr := TextErr + 'kp-issue-triage: KP_REVIEW_CLJ_REQUIRED=1 e tier-0 indisponível' + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  if not TierRes.EscalateLLM then
  begin
    TextOut := FormatReviewTier0Report(TierRes);
    Exit;
  end;

  MatrixPath := DefaultMatrixPath(RepoDir, Argv0, 'issue');
  if not LoadStageMatrix(MatrixPath, Stages, Msg) or not CheckMatrixSubject(Stages, 'issue', Msg) then
  begin
    TextErr := TextErr + 'kp-issue-triage: ' + Msg + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if not StartTransport(Transport, RepoDir, Argv0, Acp, Info, Msg) then
  begin
    TextErr := TextErr + 'kp-issue-triage: ' + Msg + LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  TextErr := TextErr + Info + LineEnding;

  Log := TStringList.Create;
  DeniedAll := TStringList.Create;
  try
    C.Names := Names;
    C.Profiles := Profiles;
    C.Acp := Acp;
    C.AllowExternal := Opt.AllowExternal;
    C.RootDir := RootDir;
    C.GlobalModel := Opt.Model;
    C.SessPrefix := SessPrefix;
    C.TimeoutS := TimeoutS;
    C.MaxTurns := MaxTurns;
    C.SessSeq := 0;
    C.Log := Log;
    C.LogShown := 0;
    C.DeniedAll := DeniedAll;
    C.OkCalls := 0;
    C.FailCalls := 0;
    C.ConsentDenied := 0;
    C.UsageCalls := 0;
    C.SumPrompt := 0;
    C.SumCached := 0;
    C.SumComp := 0;
    TextErr := TextErr + LineEnding +
      '=== kp-issue-triage: Estágio 2 — perguntas sobre a issue (matriz: ' + MatrixPath + ') ===' + LineEnding;
    FlushErr;
    AskRows(C, Stages, 'per_item', '#' + Opt.Issue, '#' + Opt.Issue,
      ['issue', 'repo', 'title', 'body', 'scanner', 'paths'],
      [Opt.Issue, Opt.Repo, Title, Body, Scanner, PathsText], ScanPaths, '', AnswerIds, AnswerTexts);
    Status := CtxStatus(C);
    Report := '# kp-issue-triage — strong review ladder (#212)' + LineEnding + LineEnding +
      '- **pass_id:** ' + PassID + LineEnding +
      '- **subject:** issue #' + Opt.Issue + ' ' + Opt.Repo + LineEnding +
      '- **grounding:** ' + Grounding + LineEnding +
      '- **round_trip:** re-run the same command after fixes land; do not treat pass 1 as final.' +
      LineEnding + LineEnding +
      'Issue: `' + Title + '` (#' + Opt.Issue + ', ' + Opt.Repo + ')' + LineEnding + LineEnding +
      ResultMarker + LineEnding + LineEnding +
      '- **status:** ' + Status + LineEnding + CtxReceipt(C, Transport, MatrixPath) +
      '- **cited_paths:** ' + IntToStr(Length(ScanPaths)) + ' (rejected ' + IntToStr(Length(Rejected)) + ')' +
      LineEnding + CtxCallsBlock(C) + LineEnding + '### Triage report' + LineEnding + LineEnding;
    if Length(AnswerIds) = 0 then
      Report := Report + 'nenhuma pergunta respondida.' + LineEnding
    else
      for i := 0 to High(AnswerIds) do
        Report := Report + '#### ' + AnswerIds[i] + LineEnding + LineEnding + AnswerTexts[i] + LineEnding +
          LineEnding;
    TextOut := Report;
    if (Status = 'failed') or (Status = 'external_not_authorized') then
    begin
      ExitCode := ExitPhasedFail;
      Result := False;
    end;
  finally
    Acp.Free;
    Log.Free;
    DeniedAll.Free;
    Log := nil;
    DeniedAll := nil;
  end;

  if (Opt.BaselineReport <> '') and Result then
  begin
    if not CompareBaselineReport(Opt.BaselineReport, TextOut, Msg) then
    begin
      TextErr := TextErr + Msg + LineEnding;
      ExitCode := ExitPhasedFail;
      Exit(False);
    end;
    TextErr := TextErr + Msg + LineEnding;
    TextOut := TextOut + LineEnding + '> ' + Msg + LineEnding;
  end;
end;

{ ^[0-9]+/tcp[[:space:]]+open, as a linear scan: nmap output is untrusted (banners), and a hand
  scan has no backtracking to abuse. }
function IsOpenPortLine(const Line: string): Boolean;
var
  i, j: Integer;
begin
  Result := False;
  i := 1;
  while (i <= Length(Line)) and (Line[i] in ['0'..'9']) do
    Inc(i);
  if (i = 1) or (Copy(Line, i, 4) <> '/tcp') then
    Exit;
  Inc(i, 4);
  j := i;
  while (j <= Length(Line)) and (Line[j] in [' ', #9]) do
    Inc(j);
  if j = i then
    Exit;
  { a value that reaches a prompt is ONE line: a newline would let it close the fence around it }
  for i := 1 to Length(Line) do
    if ((Line[i] < ' ') and (Line[i] <> #9)) or (Line[i] = #127) then
      Exit;
  { the state is "open" exactly: not "opened", not "open|filtered" }
  if Copy(Line, j, 4) <> 'open' then
    Exit;
  Result := (j + 4 > Length(Line)) or (Line[j + 4] in [' ', #9]);
end;

{ kp-validate-phased: recon (kp-recon, real), the open ports, then one question set per finding
  through the harness. Nmap output is untrusted data: fenced, read-only session. }
function RunPortsCore(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer; var Flushed: Integer): Boolean;
var
  Opt: TPhasedOptions;
  RepoDir, RootDir, BinDir, ReconAbs, ReconOut, Msg, Info, MatrixPath, SessPrefix, PassID, Transport,
    Report, Sections, Status, Line, PortNo, AnswersOnly, ErrMsg, CrAbs: string;
  Code, i, k, TimeoutS, MaxTurns, MaxFindings: Integer;
  Profiles: TProfileList;
  Names, Ids, Texts: TStrArr;
  Findings, KpBins: TStringList;
  Stages: TStageList;
  Log, DeniedAll: TStringList;
  Acp: TAcpHelper;
  C: TAskCtx;
  SL: TStringList;

  procedure FlushErr;
  begin
    if Length(TextErr) > Flushed then
    begin
      Write(StdErr, Copy(TextErr, Flushed + 1, MaxInt));
      Flush(StdErr);
      Flushed := Length(TextErr);
    end;
  end;

begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  Acp := nil;
  Log := nil;
  DeniedAll := nil;
  Opt := ParsePhasedArgs(Args);
  if Opt.Help then
  begin
    TextOut := PhasedUsage;
    Exit;
  end;
  if Opt.UsageError then
  begin
    TextErr := Opt.UsageMsg + LineEnding + PhasedUsage;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if Opt.Target = '' then
  begin
    TextErr := 'uso: kp-validate-phased <target> [--model <modelo>] [--provider ladder|<perfil>] [--allow-external-tier]' +
      LineEnding;
    ExitCode := ExitPhasedFail;
    Exit(False);
  end;
  { the target goes into a skill line and a prompt: a host name or an address, one token (kp-recon validates it
    again, but with --finding no recon runs) }
  if not IsHealthTargetSafe(Opt.Target) then
  begin
    TextErr := 'kp-validate-phased: alvo inválido (só letras, dígitos, ., _ e -)' + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if not ResolveTransport(Transport, Msg) then
  begin
    TextErr := 'kp-validate-phased: ' + Msg + LineEnding;
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  if PhasedParallelPrepareTransport(KpGetenv('KP_REVIEW_PHASED_PARALLEL'), False, Transport, Msg) > 1 then
  begin
    if Msg <> '' then
      TextErr := TextErr + 'kp-validate-phased: ' + Msg + LineEnding;
  end;
  TimeoutS := EnvInt('KP_VALIDATE_PHASED_TIMEOUT', EnvInt('KP_REVIEW_PHASED_TIMEOUT', 900));
  MaxTurns := EnvInt('KP_REVIEW_PHASED_MAX_TURNS', 12);
  MaxFindings := EnvInt('KP_VALIDATE_PHASED_MAX_FINDINGS', 20);

  BinDir := KpGetenv('KP_BIN');
  if BinDir <> '' then
    RepoDir := ExpandFileName(BinDir + DirectorySeparator + '..')
  else
  begin
    RepoDir := ResolveRepoRoot(Argv0);
    BinDir := IncludeTrailingPathDelimiter(RepoDir) + 'bin';
  end;
  RootDir := RepoDir;
  { 5.12: the ports entry loads the table too; before kp-recon, so no network work is thrown away }
  if not RequireFamilyTable(RepoDir, Argv0, TextErr, ExitCode) then
    Exit(False);
  GRedactBin := LocateGoBinary('kp-redact', 'KP_REDACT_BIN', RepoDir, Argv0);
  if not SetupLadder(Opt, Profiles, Names, Msg) then
  begin
    TextErr := Msg + LineEnding;
    SetPhasedRefusal(RefConfigError);
    ExitCode := ExitPhasedUsage;
    Exit(False);
  end;
  PassID := Opt.PassID;
  if PassID = '' then
    PassID := NowPassID;
  SessPrefix := 'kp-' + SafeIdPart(PassID, 32) + '-p' + IntToStr(GetProcessID);

  KpBins := TStringList.Create;
  if Opt.Finding <> '' then
  begin
    { a caller that already has the recon (the TUI) hands over one finding: no second recon }
    if not IsOpenPortLine(Opt.Finding) then
    begin
      TextErr := 'kp-validate-phased: --finding deve ser uma linha de porta aberta (ex.: "22/tcp open ssh")' +
        LineEnding;
      ExitCode := ExitPhasedUsage;
      Exit(False);
    end;
    ReconOut := Opt.Finding + LineEnding;
  end
  else
  begin
    { Stage 1: the real recon; the target validation lives inside kp-recon }
    TextErr := TextErr + '=== kp-validate-phased: Stage 1 (kp-recon real) ===' + LineEnding;
    FlushErr;
    if not RunKpBin('kp-recon', Argv0, 'KP_RECON_BIN', [Opt.Target], 900000, ReconAbs, ReconOut,
      Code, ErrMsg) then
    begin
      TextErr := TextErr + ErrMsg + LineEnding;
      KpBins.Free;
      ExitCode := ExitPhasedUsage;
      Exit(False);
    end;
    KpBins.Add('kp-recon=' + ReconAbs);
    TextErr := TextErr + ReconOut;
    FlushErr;
  end;

  Findings := TStringList.Create;
  SL := TStringList.Create;
  try
    SL.Text := ReconOut;
    for i := 0 to SL.Count - 1 do
    begin
      Line := TrimRight(SL[i]);
      if IsOpenPortLine(Line) then
        Findings.Add(Line);
    end;
    if Findings.Count = 0 then
    begin
      TextErr := TextErr + 'kp-validate-phased: nenhuma porta aberta encontrada no Stage 1 — nada a avaliar.' +
        LineEnding;
      Exit;
    end;
    MatrixPath := DefaultMatrixPath(RepoDir, Argv0, 'ports');
    if not LoadStageMatrix(MatrixPath, Stages, Msg) or not CheckMatrixSubject(Stages, 'ports', Msg) then
    begin
      TextErr := TextErr + 'kp-validate-phased: ' + Msg + LineEnding;
      ExitCode := ExitPhasedUsage;
      Exit(False);
    end;
    if not StartTransport(Transport, RepoDir, Argv0, Acp, Info, Msg) then
    begin
      TextErr := TextErr + 'kp-validate-phased: ' + Msg + LineEnding;
      ExitCode := ExitPhasedFail;
      Exit(False);
    end;
    TextErr := TextErr + Info + LineEnding;
    Log := TStringList.Create;
    DeniedAll := TStringList.Create;
    try
      C.Names := Names;
      C.Profiles := Profiles;
      C.Acp := Acp;
      C.AllowExternal := Opt.AllowExternal;
      C.RootDir := RootDir;
      C.GlobalModel := Opt.Model;
      C.SessPrefix := SessPrefix;
      C.TimeoutS := TimeoutS;
      C.MaxTurns := MaxTurns;
      C.SessSeq := 0;
      C.Log := Log;
      C.LogShown := 0;
      C.DeniedAll := DeniedAll;
      C.OkCalls := 0;
      C.FailCalls := 0;
      C.ConsentDenied := 0;
      C.UsageCalls := 0;
      C.SumPrompt := 0;
      C.SumCached := 0;
      C.SumComp := 0;
      TextErr := TextErr + LineEnding + '=== kp-validate-phased: Stage 4 faseado (' + IntToStr(Findings.Count) +
        ' achado(s), matriz: ' + MatrixPath + ') ===' + LineEnding;
      FlushErr;
      Sections := '';
      AnswersOnly := '';
      for i := 0 to Findings.Count - 1 do
      begin
        if i >= MaxFindings then
        begin
          Sections := Sections + '### Não avaliados' + LineEnding + LineEnding + IntToStr(Findings.Count - i) +
            ' achado(s) acima de KP_VALIDATE_PHASED_MAX_FINDINGS=' + IntToStr(MaxFindings) + LineEnding + LineEnding;
          Break;
        end;
        Line := Findings[i];
        PortNo := Copy(Line, 1, Pos('/', Line) - 1);
        AskRows(C, Stages, 'per_finding', 'porta ' + PortNo, Opt.Target, ['target', 'finding'],
          [Opt.Target, Line], [], Line, Ids, Texts);
        for k := 0 to High(Ids) do
        begin
          if AnswersOnly <> '' then
            AnswersOnly := AnswersOnly + LineEnding;
          AnswersOnly := AnswersOnly + Texts[k] + LineEnding;
        end;
        Sections := Sections + '### Achado: `' + Line + '`' + LineEnding + LineEnding;
        if Length(Ids) = 0 then
          Sections := Sections + 'sem resposta (ver harness_calls).' + LineEnding + LineEnding
        else
          for k := 0 to High(Ids) do
            Sections := Sections + '#### ' + Ids[k] + LineEnding + LineEnding + Texts[k] + LineEnding + LineEnding;
      end;
      Status := CtxStatus(C);
      if Opt.AnswerOnly then
      begin
        if (Status = 'failed') or (Status = 'external_not_authorized') or (Sections = '') or
          (C.OkCalls = 0) then
        begin
          TextErr := TextErr + 'kp-validate-phased: nenhuma resposta do harness (status ' + Status + ')' +
            LineEnding + Log.Text;
          ExitCode := ExitPhasedFail;
          Exit(False);
        end;
        TextOut := AnswersOnly;
        Exit;
      end;
      Report := '# kp-validate-phased — Stage 4 (faseado, achado-por-achado)' + LineEnding + LineEnding +
        '- **pass_id:** ' + PassID + LineEnding +
        '- **subject:** ports ' + Opt.Target + LineEnding + LineEnding +
        'Alvo: `' + Opt.Target + '` | Achados: ' + IntToStr(Findings.Count) + LineEnding + LineEnding +
        ResultMarker + LineEnding + LineEnding +
        '- **status:** ' + Status + LineEnding + FormatKpBinPathsBlock(KpBins) +
        CtxReceipt(C, Transport, MatrixPath) + CtxCallsBlock(C) + LineEnding + Sections;
      TextOut := Report;
      if (Status = 'failed') or (Status = 'external_not_authorized') then
      begin
        ExitCode := ExitPhasedFail;
        Result := False;
      end;
    finally
      Acp.Free;
      Log.Free;
      DeniedAll.Free;
    end;
  finally
    KpBins.Free;
    Findings.Free;
    SL.Free;
  end;
end;

end.
