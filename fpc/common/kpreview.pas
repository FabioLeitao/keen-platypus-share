unit kpreview;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  ExitReviewFail = 1;
  ExitReviewUsage = 2;

type
  TReviewOptions = record
    Help: Boolean;
    UsageError: Boolean;
    UsageMsg: string;
    Profile: string;
    Model: string;
    TimeoutS: Integer;
    PRNumber: string;
    PRRepo: string;
    Target: string;
  end;

function ParseReviewArgs(const Args: array of string): TReviewOptions;
function ReviewUsage: string;
function BuildPathPrompt(const Target, ScannerOut: string): string;
function BuildPRPrompt(const TargetList, PRNumber, PRRepo, PRTitle,
  ScannerOut, Diff: string): string;
function RunReview(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
function ReviewAnswerSane(const Answer, Targets: string; out Reason: string): Boolean;

implementation

uses
  kpcommon, kpharnessinvoke, kpreviewgrounding, kpreviewtier0, kpsecuretemp;

function ReviewUsage: string;
begin
  Result :=
    'uso: kp-review <path> --profile NOME [--model MODELO]' + LineEnding +
    '     kp-review --pr NUMERO --repo OWNER/REPO --profile NOME [--model MODELO]' + LineEnding +
    LineEnding +
    '  --profile / KP_REVIEW_PROFILE: perfil do harness (ZERO_PROVIDER por execução; obrigatório).' +
    LineEnding +
    '  --model: id de modelo opcional (-m no harness); omita para o default do perfil.' + LineEnding +
    '  --timeout / KP_REVIEW_TIMEOUT: teto em segundos da chamada ao harness (padrão 360).' + LineEnding +
    '  KP_HARNESS_CMD: nome ou caminho do harness (padrão zero no PATH).' +
    LineEnding +
    '  KP_HARNESS_SHA256: pin opt-in; se definido, tem de bater com o sha256 do binário resolvido.' +
    LineEnding +
    '  KP_REVIEW_ROOT: checkout do repo alvo (grounding igual ao kp-review-phased).' + LineEnding +
    '  Resposta do harness fora de sanidade (vazia, só THOUGHT/crases, razão de tokens' + LineEnding +
    '  únicos abaixo de 1/4 com 8 ou mais tokens, ou sem o nome de um arquivo revisado):' + LineEnding +
    '  exit 1, stdout "sem veredito", motivo empty|markers|low_unique_ratio|no_target_ref.' + LineEnding +
    '  "sem achados" passa sem citar o arquivo.' + LineEnding;
end;

function IsMarkerToken(const Tok: string): Boolean;
var
  S: string;
  i: Integer;
  OnlyTick: Boolean;
begin
  S := LowerCase(Tok);
  if (S = 'thought') or (S = 'thought:') then
    Exit(True);
  if S = '' then
    Exit(True);
  OnlyTick := True;
  for i := 1 to Length(S) do
    if S[i] <> '`' then
      OnlyTick := False;
  Result := OnlyTick;
end;

function ReviewAnswerSane(const Answer, Targets: string; out Reason: string): Boolean;
var
  Raw, Tok, Base, Rest, Allowed: string;
  Tokens: TStringList;
  Unique: TStringList;
  i, MarkerN, PlainN, P: Integer;
  SawBase: Boolean;
begin
  Reason := '';
  Raw := Trim(Answer);
  if Raw = '' then
  begin
    Reason := 'empty';
    Exit(False);
  end;
  Allowed := Raw;
  while (Allowed <> '') and (Allowed[Length(Allowed)] in ['.', '!', ' ']) do
    Allowed := Trim(Copy(Allowed, 1, Length(Allowed) - 1));
  if LowerCase(Allowed) = 'sem achados' then
    Exit(True);

  Tokens := TStringList.Create;
  Unique := TStringList.Create;
  try
    Unique.Sorted := True;
    Unique.Duplicates := dupIgnore;
    Rest := Raw;
    while Rest <> '' do
    begin
      while (Rest <> '') and (Rest[1] in [' ', #9, #10, #13]) do
        Delete(Rest, 1, 1);
      if Rest = '' then
        Break;
      P := 1;
      while (P <= Length(Rest)) and not (Rest[P] in [' ', #9, #10, #13]) do
        Inc(P);
      Tok := Copy(Rest, 1, P - 1);
      Delete(Rest, 1, P - 1);
      Tokens.Add(Tok);
      Unique.Add(LowerCase(Tok));
    end;
    MarkerN := 0;
    PlainN := 0;
    for i := 0 to Tokens.Count - 1 do
      if IsMarkerToken(Tokens[i]) then
        Inc(MarkerN)
      else
        Inc(PlainN);
    if (PlainN = 0) or ((MarkerN >= 4) and (PlainN * 4 <= MarkerN)) then
    begin
      Reason := 'markers';
      Exit(False);
    end;
    if (Tokens.Count >= 8) and (Unique.Count * 4 < Tokens.Count) then
    begin
      Reason := 'low_unique_ratio';
      Exit(False);
    end;
  finally
    Tokens.Free;
    Unique.Free;
  end;

  SawBase := False;
  Rest := Trim(Targets);
  while Rest <> '' do
  begin
    P := Pos(' ', Rest);
    if P = 0 then
    begin
      Base := Rest;
      Rest := '';
    end
    else
    begin
      Base := Copy(Rest, 1, P - 1);
      Rest := Trim(Copy(Rest, P + 1, MaxInt));
    end;
    Base := ExtractFileName(Base);
    if (Base <> '') and (Base <> '.') and (Base <> '..') and (Pos(Base, Answer) > 0) then
      SawBase := True;
  end;
  if not SawBase then
  begin
    Reason := 'no_target_ref';
    Exit(False);
  end;
  Result := True;
end;

function ReviewTimeoutSeconds(const Opt: TReviewOptions): Integer;
var
  E: string;
begin
  if Opt.TimeoutS > 0 then
    Exit(Opt.TimeoutS);
  E := Trim(KpGetenv('KP_REVIEW_TIMEOUT'));
  if E <> '' then
  begin
    Result := StrToIntDef(E, 360);
    if Result <= 0 then
      Result := 360;
    Exit;
  end;
  Result := 360;
end;

function ParseReviewArgs(const Args: array of string): TReviewOptions;
var
  i: Integer;
  A: string;
begin
  Result.Help := False;
  Result.UsageError := False;
  Result.UsageMsg := '';
  Result.Profile := '';
  Result.Model := '';
  Result.TimeoutS := 0;
  Result.PRNumber := '';
  Result.PRRepo := '';
  Result.Target := '';
  i := 0;
  while i <= High(Args) do
  begin
    A := Args[i];
    if (A = '--help') or (A = '-h') then
    begin
      Result.Help := True;
      Exit;
    end
    else if A = '--profile' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.UsageMsg := 'kp-review: --profile exige um nome de perfil do harness' + LineEnding;
        Exit;
      end;
      Result.Profile := Args[i + 1];
      Inc(i, 2);
    end
    else if A = '--model' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.UsageMsg := 'kp-review: --model exige um id de modelo' + LineEnding;
        Exit;
      end;
      Result.Model := Args[i + 1];
      Inc(i, 2);
    end
    else if A = '--timeout' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.UsageMsg := 'kp-review: --timeout exige segundos (inteiro positivo)' + LineEnding;
        Exit;
      end;
      Result.TimeoutS := StrToIntDef(Args[i + 1], 0);
      if Result.TimeoutS <= 0 then
      begin
        Result.UsageError := True;
        Result.UsageMsg := 'kp-review: --timeout deve ser um inteiro positivo' + LineEnding;
        Exit;
      end;
      Inc(i, 2);
    end
    else if A = '--pr' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.UsageMsg := 'kp-review: --pr exige um número' + LineEnding;
        Exit;
      end;
      Result.PRNumber := Args[i + 1];
      Inc(i, 2);
    end
    else if A = '--repo' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.UsageMsg := 'kp-review: --repo exige OWNER/REPO' + LineEnding;
        Exit;
      end;
      Result.PRRepo := Args[i + 1];
      Inc(i, 2);
    end
    else
    begin
      Result.Target := A;
      Inc(i);
    end;
  end;
end;

function BuildPathPrompt(const Target, ScannerOut: string): string;
begin
  Result :=
    '/code-review ' + Target + LineEnding + LineEnding +
    'Review this for real bugs — syntax, logic, security — beyond what the deterministic scanner' +
    LineEnding +
    'already caught. Real scanner output, already run, do not re-run or invent tool output:' +
    LineEnding + LineEnding +
    '```' + LineEnding + ScannerOut + '```' + LineEnding;
end;

function BuildPRPrompt(const TargetList, PRNumber, PRRepo, PRTitle,
  ScannerOut, Diff: string): string;
begin
  Result :=
    '/code-review ' + TargetList + LineEnding + LineEnding +
    'This is PR #' + PRNumber + ' (' + PRRepo + '): "' + PRTitle +
    '". Review the changed file(s) above for real bugs —' + LineEnding +
    'syntax, logic, security — beyond what the deterministic scanner already caught. Real scanner' +
    LineEnding +
    'output, already run, do not re-run or invent tool output:' + LineEnding + LineEnding +
    '```' + LineEnding + ScannerOut + '```' + LineEnding + LineEnding +
    'Real PR diff, already fetched, do not re-fetch or invent it:' + LineEnding + LineEnding +
    '```diff' + LineEnding + Diff + '```' + LineEnding;
end;

function GhPullDiffValid(const Diff: string; DiffCode: Integer): Boolean;
begin
  Result := (DiffCode = 0) and (Trim(Diff) <> '') and (Pos('diff --git', Diff) > 0);
end;

function ResolveBinDir(const Argv0: string): string;
var
  Env, Root: string;
begin
  Env := KpGetenv('KP_BIN');
  if Env <> '' then
    Exit(ExcludeTrailingPathDelimiter(Env));
  Root := ResolveRepoRoot(Argv0);
  Result := IncludeTrailingPathDelimiter(Root) + 'bin';
end;

function RunReview(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  Opt: TReviewOptions;
  BinDir, RepoDir, RootDir, Scanner, Combined, Prompt, PromptFile, TempDir, GhBin, CrAbs, ErrMsg,
    Detail, PrevProvider, ModelFlag, HarnessExe: string;
  TimeoutS: Integer;
  Code: Integer;
  Rel: TStringList;
  i: Integer;
  FPath, Line, Diff, Title, TargetList, Timeout, SemDir, SemJson, ScanDir, ScanJson: string;
  FilesCode, DiffCode, TitleCode: Integer;
  ChgFiles: TChangedFiles;
  SL: TStringList;
  TierIn: TReviewTier0Input;
  TierRes: TReviewTier0Result;
  FilesStdErr, DiffStdErr, TitleStdErr: string;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  Title := '';
  Opt := ParseReviewArgs(Args);
  if Opt.Help then
  begin
    TextOut := ReviewUsage;
    Exit;
  end;
  if Opt.UsageError then
  begin
    TextErr := Opt.UsageMsg + ReviewUsage;
    ExitCode := ExitReviewUsage;
    Exit(False);
  end;

  BinDir := ResolveBinDir(Argv0);
  RepoDir := ResolveRepoRoot(Argv0);
  if KpGetenv('KP_BIN') <> '' then
    RepoDir := ExpandFileName(BinDir + DirectorySeparator + '..');
  RootDir := ReviewRoot(RepoDir);

  Timeout := KpGetenv('ZERO_RESPONSE_HEADER_TIMEOUT');
  if Timeout = '' then
    Timeout := '300s';

  if Opt.PRNumber <> '' then
  begin
    if Opt.PRRepo = '' then
    begin
      TextErr := 'kp-review: --pr exige --repo junto' + LineEnding;
      ExitCode := ExitReviewUsage;
      Exit(False);
    end;
  end
  else if Opt.Target = '' then
  begin
    TextErr := 'kp-review: informe um path ou --pr/--repo' + LineEnding;
    ExitCode := ExitReviewUsage;
    Exit(False);
  end;
  if Opt.Profile = '' then
    Opt.Profile := Trim(KpGetenv('KP_REVIEW_PROFILE'));
  if Opt.Profile = '' then
  begin
    TextErr := 'kp-review: informe --profile NOME ou defina KP_REVIEW_PROFILE (perfil do harness)' +
      LineEnding + ReviewUsage;
    ExitCode := ExitReviewUsage;
    Exit(False);
  end;

  if Opt.PRNumber <> '' then
  begin
    GhBin := Which('gh');
    if GhBin = '' then
    begin
      TextErr := 'kp-review: gh não instalado' + LineEnding;
      ExitCode := ExitReviewFail;
      Exit(False);
    end;
    FilesCode := 0;
    if not RunCaptureStreams(GhBin, ['api', 'repos/' + Opt.PRRepo + '/pulls/' + Opt.PRNumber +
      '/files', '--paginate', '--jq', '.[] | "\(.status)\t\(.filename)"'], 120000, Combined,
      FilesStdErr, FilesCode) or
      (FilesCode <> 0) then
    begin
      TextErr := TextErr + 'kp-review: gh api repos/' + Opt.PRRepo + '/pulls/' + Opt.PRNumber +
        '/files falhou (rc=' + IntToStr(FilesCode) + '): ' + Copy(Trim(FilesStdErr), 1, 300);
      if Trim(FilesStdErr) = '' then
        TextErr := TextErr + ' ' + Copy(Trim(Combined), 1, 300);
      TextErr := TextErr + LineEnding;
      ExitCode := ExitReviewFail;
      Exit(False);
    end;
    if not GroundingCheck(RootDir, Opt.PRRepo, Opt.PRNumber, ChgFiles, Detail) then
    begin
      TextErr := TextErr + 'kp-review: grounding: ' + Detail + LineEnding;
      ExitCode := ExitReviewUsage;
      Exit(False);
    end;
    TextErr := TextErr + '=== kp-review: Stage 1 (kp-code-review real, arquivos alterados do PR #' +
      Opt.PRNumber + ') ===' + LineEnding;
    Rel := TStringList.Create;
    try
      Scanner := '';
      SemDir := '';
      ScanDir := '';
      SemJson := '';
      ScanJson := '';
      if not BeginCodeReviewSemgrepJson(SemDir, ErrMsg) then
        SemDir := '';
      if not BeginCodeReviewScannerJson(ScanDir, ErrMsg) then
        ScanDir := '';
      try
      for i := 0 to High(ChgFiles) do
      begin
        Line := ChgFiles[i].Filename;
        if Line = '' then
          Continue;
        Rel.Add(Line);
        if ChangedFileRemoved(ChgFiles[i]) then
        begin
          Scanner := Scanner + '[kp-review: ' + Line +
            ' removido no PR, pulando scanner determinístico]' + LineEnding;
          Continue;
        end;
        FPath := IncludeTrailingPathDelimiter(RootDir) + Line;
        if FileExists(FPath) then
        begin
          if not RunKpBin('kp-code-review', Argv0, 'KP_CODE_REVIEW_BIN', [FPath], 300000, CrAbs, Combined, Code,
            ErrMsg) then
          begin
            TextErr := TextErr + ErrMsg + LineEnding;
            ExitCode := ExitReviewFail;
            Exit(False);
          end;
          Scanner := Scanner + 'kp-bin: kp-code-review `' + CrAbs + '`' + LineEnding + Combined +
            LineEnding;
          MergeSemgrepJson(SemJson, TakeCodeReviewSemgrepJson(SemDir));
          MergeScannerJson(ScanJson, TakeCodeReviewScannerJson(ScanDir));
        end
        else
          Scanner := Scanner + '[kp-review: ' + Line +
            ' não existe no checkout local, pulando scanner determinístico]' + LineEnding;
      end;
      finally
        FinishCodeReviewSemgrepJson(SemDir);
        FinishCodeReviewScannerJson(ScanDir);
      end;
      TextErr := TextErr + Scanner + LineEnding + LineEnding +
        '=== kp-review: obtendo diff real (gh, não o modelo) ===' + LineEnding;
      DiffCode := 0;
      if not RunCaptureStreams(GhBin, ['pr', 'diff', Opt.PRNumber, '--repo', Opt.PRRepo],
        120000, Diff, DiffStdErr, DiffCode) or not GhPullDiffValid(Diff, DiffCode) then
      begin
        TextErr := TextErr + 'kp-review: gh pr diff falhou (rc=' + IntToStr(DiffCode) + '): ' +
          Copy(Trim(DiffStdErr), 1, 300);
        if Trim(DiffStdErr) = '' then
          TextErr := TextErr + ' ' + Copy(Trim(Diff), 1, 300);
        TextErr := TextErr + LineEnding;
        ExitCode := ExitReviewFail;
        Exit(False);
      end;
      TitleCode := 0;
      if RunCaptureStreams(GhBin, ['pr', 'view', Opt.PRNumber, '--repo', Opt.PRRepo, '--json',
        'title', '--jq', '.title'], 60000, Title, TitleStdErr, TitleCode) and (TitleCode = 0) then
        Title := Trim(Title)
      else
        Title := '';
      TargetList := '';
      for i := 0 to Rel.Count - 1 do
      begin
        if i > 0 then
          TargetList := TargetList + ' ';
        TargetList := TargetList + Rel[i];
      end;
      Prompt := BuildPRPrompt(TargetList, Opt.PRNumber, Opt.PRRepo, Title, Scanner, Diff);
    finally
      Rel.Free;
    end;
  end
  else
  begin
    if not (FileExists(IncludeTrailingPathDelimiter(RootDir) + Opt.Target) or
      FileExists(Opt.Target) or DirectoryExists(Opt.Target) or
      DirectoryExists(IncludeTrailingPathDelimiter(RootDir) + Opt.Target)) then
    begin
      TextErr := 'kp-review: alvo não existe: ' + Opt.Target + LineEnding;
      ExitCode := ExitReviewFail;
      Exit(False);
    end;
    TextErr := TextErr + '=== kp-review: Stage 1 (kp-code-review real) ===' + LineEnding;
    FPath := Opt.Target;
    if FileExists(IncludeTrailingPathDelimiter(RootDir) + Opt.Target) then
      FPath := IncludeTrailingPathDelimiter(RootDir) + Opt.Target;
    SemDir := '';
    ScanDir := '';
    if not BeginCodeReviewSemgrepJson(SemDir, ErrMsg) then
      SemDir := '';
    if not BeginCodeReviewScannerJson(ScanDir, ErrMsg) then
      ScanDir := '';
    try
      if not RunKpBin('kp-code-review', Argv0, 'KP_CODE_REVIEW_BIN', [FPath], 300000, CrAbs, Scanner, Code, ErrMsg) then
      begin
        TextErr := TextErr + ErrMsg + LineEnding;
        ExitCode := ExitReviewFail;
        Exit(False);
      end;
      SemJson := TakeCodeReviewSemgrepJson(SemDir);
      ScanJson := TakeCodeReviewScannerJson(ScanDir);
    finally
      FinishCodeReviewSemgrepJson(SemDir);
      FinishCodeReviewScannerJson(ScanDir);
    end;
    TextErr := TextErr + 'kp-bin: kp-code-review `' + CrAbs + '`' + LineEnding + Scanner + LineEnding;
    Prompt := BuildPathPrompt(Opt.Target, Scanner);
  end;

  TierIn.ScannerText := Scanner;
  TierIn.SemgrepJson := SemJson;
  TierIn.ScannerJson := ScanJson;
  TierIn.PRNumber := Opt.PRNumber;
  TierIn.PRRepo := Opt.PRRepo;
  TierIn.PRTitle := Title;
  if Opt.PRNumber <> '' then
    TierIn.TargetPath := TargetList
  else
    TierIn.TargetPath := Opt.Target;
  TierIn.RootDir := RootDir;
  if Opt.PRNumber <> '' then
    TierIn.DiffText := Diff
  else
    TierIn.DiffText := ReviewSurfaceDiff('', RootDir, [Opt.Target]);
  TextErr := TextErr + LineEnding + '=== kp-review: Stage 1.5 (tier-0 CLJ Remora externo) ===' +
    LineEnding;
  RunReviewCljTier0(Argv0, TierIn, TierRes);
  TextErr := TextErr + TierRes.Summary + LineEnding;
  if TierRes.StrictBlocked then
  begin
    TextErr := TextErr + 'kp-review: tier-0 obrigatório indisponível (KP_REVIEW_CLJ_REQUIRED=1)' +
      LineEnding;
    ExitCode := ExitReviewFail;
    Exit(False);
  end;
  if not TierRes.EscalateLLM then
  begin
    TextOut := FormatReviewTier0Report(TierRes);
    Exit;
  end;

  TimeoutS := ReviewTimeoutSeconds(Opt);
  if not HarnessExecutable(HarnessExe, ErrMsg, Code) then
  begin
    TextErr := TextErr + 'kp-review: ' + ErrMsg + LineEnding;
    ExitCode := ExitReviewFail;
    Exit(False);
  end;
  if Opt.Model <> '' then
    TextErr := TextErr + LineEnding + '=== kp-review: julgamento via harness (perfil=' + Opt.Profile +
      ', modelo=' + Opt.Model + ', timeout=' + IntToStr(TimeoutS) + 's) ===' + LineEnding
  else
    TextErr := TextErr + LineEnding + '=== kp-review: julgamento via harness (perfil=' + Opt.Profile +
      ', timeout=' + IntToStr(TimeoutS) + 's) ===' + LineEnding;
  TextErr := TextErr + 'kp-review: harness=' + HarnessExe + ' (KP_HARNESS_CMD=' + HarnessCmd + ')' +
    LineEnding;
  TempDir := '';
  if not MakePrivateTempDir('kp-review', TempDir, ErrMsg) then
  begin
    TextErr := TextErr + 'kp-review: private temp dir: ' + ErrMsg + LineEnding;
    ExitCode := ExitReviewFail;
    Exit(False);
  end;
  try
    PromptFile := IncludeTrailingPathDelimiter(TempDir) + 'prompt.txt';
    SL := TStringList.Create;
    try
      SL.Text := Prompt;
      SL.SaveToFile(PromptFile);
    finally
      SL.Free;
    end;
    KpSetEnv('ZERO_RESPONSE_HEADER_TIMEOUT', Timeout);
    SetCurrentDir(RootDir);
    ModelFlag := '';
    if Opt.Model <> '' then
      ModelFlag := '-m';
    PrevProvider := KpGetenv('ZERO_PROVIDER');
    try
      KpSetEnv('ZERO_PROVIDER', Opt.Profile);
      if ModelFlag <> '' then
        InvokeHarnessTimed(['-f', PromptFile, '-C', RootDir, ModelFlag, Opt.Model, '--plan'],
          TimeoutS * 1000, Combined, Code)
      else
        InvokeHarnessTimed(['-f', PromptFile, '-C', RootDir, '--plan'], TimeoutS * 1000, Combined,
          Code);
    finally
      KpSetEnv('ZERO_PROVIDER', PrevProvider);
    end;
    if Code <> 0 then
    begin
      TextOut := Combined;
      ExitCode := Code;
      Result := False;
    end
    else if not ReviewAnswerSane(Combined, TierIn.TargetPath, Detail) then
    begin
      TextOut := 'sem veredito' + LineEnding;
      TextErr := TextErr + 'kp-review: sem veredito: ' + Detail + LineEnding;
      ExitCode := ExitReviewFail;
      Result := False;
    end
    else
    begin
      TextOut := Combined;
      ExitCode := 0;
      Result := True;
    end;
  finally
    RemovePrivateTempDir(TempDir);
  end;
end;

end.
