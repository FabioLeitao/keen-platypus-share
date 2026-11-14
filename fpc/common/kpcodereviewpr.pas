unit kpcodereviewpr;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  ExitPRFail = 1;
  ExitPRUsage = 2;

function RunCodeReviewPRComment(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;

{ ScannerCoverageLine reports expected scanners that printed "não instalado"
  (#215/#216) or "erro de execução" (semgrep config/exec failure, #216).
  A lint finding (exit 1) is not a coverage gap. Empty when every attempted
  scanner ran. The cargo-clippy policy skip is not a gap. }
function ScannerCoverageLine(const Review: string): string;

implementation

uses
  kpcommon, kpcodereview, kpphasedreportcomment;

function RunPhasedReportPRComment(const Args: array of string; out TextOut, TextErr: string;
  out ExitCode: Integer): Boolean;
var
  i: Integer;
  A, ReportPath, FindingID: string;
  Summary, DryRun: Boolean;
  Doc: TPhasedReportDoc;
  Err: string;
  Idx: Integer;
  Body, Target, Url: string;
  Code: Integer;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  ReportPath := '';
  FindingID := '';
  Summary := False;
  DryRun := False;
  i := 0;
  while i <= High(Args) do
  begin
    A := Args[i];
    if A = '--from-report' then
    begin
      if i + 1 > High(Args) then
      begin
        TextErr := 'kp-code-review-pr-comment: --from-report exige um valor' + LineEnding;
        ExitCode := ExitPRUsage;
        Exit(False);
      end;
      ReportPath := Args[i + 1];
      Inc(i, 2);
    end
    else if A = '--finding' then
    begin
      if i + 1 > High(Args) then
      begin
        TextErr := 'kp-code-review-pr-comment: --finding exige um valor' + LineEnding;
        ExitCode := ExitPRUsage;
        Exit(False);
      end;
      FindingID := Args[i + 1];
      Inc(i, 2);
    end
    else if A = '--summary' then
    begin
      Summary := True;
      Inc(i);
    end
    else if A = '--dry-run' then
    begin
      DryRun := True;
      Inc(i);
    end
    else if (A = '--help') or (A = '-h') then
    begin
      TextOut :=
        'uso: kp-code-review-pr-comment --from-report PATH --finding ID [--dry-run]' + LineEnding +
        '     kp-code-review-pr-comment --from-report PATH --summary [--dry-run]' + LineEnding +
        '     kp-code-review-pr-comment --pr NUM --repo OWNER/REPO --path F --line N --target ...' +
        LineEnding;
      Exit;
    end
    else
    begin
      TextErr := 'kp-code-review-pr-comment: opção desconhecida: ' + A + LineEnding;
      ExitCode := ExitPRUsage;
      Exit(False);
    end;
  end;
  if ReportPath = '' then
  begin
    TextErr := 'kp-code-review-pr-comment: --from-report é obrigatório neste modo' + LineEnding;
    ExitCode := ExitPRUsage;
    Exit(False);
  end;
  if Summary and (FindingID <> '') then
  begin
    TextErr := 'kp-code-review-pr-comment: --summary e --finding são excludentes' + LineEnding;
    ExitCode := ExitPRUsage;
    Exit(False);
  end;
  if (not Summary) and (FindingID = '') then
  begin
    TextErr := 'kp-code-review-pr-comment: informe --finding ID ou --summary' + LineEnding;
    ExitCode := ExitPRUsage;
    Exit(False);
  end;
  if not LoadPhasedReportDoc(ReportPath, Doc, Err) then
  begin
    TextErr := 'kp-code-review-pr-comment: ' + Err + LineEnding;
    ExitCode := ExitPRFail;
    Exit(False);
  end;
  if (Doc.PR = '') or (Doc.Repo = '') then
  begin
    TextErr := 'kp-code-review-pr-comment: relatório sem repo/pr (use revisão --pr)' + LineEnding;
    ExitCode := ExitPRFail;
    Exit(False);
  end;
  if Which('gh') = '' then
  begin
    TextErr := 'kp-code-review-pr-comment: gh não instalado' + LineEnding;
    ExitCode := ExitPRFail;
    Exit(False);
  end;
  if Summary then
  begin
    Body := BuildPhasedSummaryComment(Doc);
    Target := LowerCase(Doc.Repo) + '#' + Doc.PR + ' (comentário de issue)';
    if DryRun then
    begin
      TextOut := 'TARGET: ' + Target + LineEnding + 'BODY:' + LineEnding + Body;
      Exit;
    end;
    RunCapture(Which('gh'), ['api', '--method', 'POST',
      'repos/' + Doc.Repo + '/issues/' + Doc.PR + '/comments', '--field', 'body=' + Body,
      '--jq', '.html_url'], 60000, Url, Code);
    if Code <> 0 then
    begin
      TextErr := Url;
      ExitCode := ExitPRFail;
      Exit(False);
    end;
    TextOut := 'Comentário de resumo publicado: ' + Trim(Url) + LineEnding;
    Exit;
  end;
  Idx := FindPhasedClaim(Doc, FindingID);
  if Idx < 0 then
  begin
    TextErr := 'kp-code-review-pr-comment: finding não encontrado: ' + FindingID + LineEnding;
    ExitCode := ExitPRFail;
    Exit(False);
  end;
  if Doc.ClaimRows[Idx].Verdict <> 'confirmed' then
  begin
    TextErr := 'kp-code-review-pr-comment: só alegações confirmadas podem ser publicadas' + LineEnding;
    ExitCode := ExitPRFail;
    Exit(False);
  end;
  if not Doc.ClaimRows[Idx].InDiff then
  begin
    TextErr := 'kp-code-review-pr-comment: linha fora do diff — GitHub não aceita comentário inline; use --summary' +
      LineEnding;
    ExitCode := ExitPRFail;
    Exit(False);
  end;
  Body := BuildPhasedInlineComment(Doc, Idx);
  Target := LowerCase(Doc.Repo) + '#' + Doc.PR + ' ' + Doc.ClaimRows[Idx].FilePath + ':' +
    Doc.ClaimRows[Idx].Line;
  if DryRun then
  begin
    TextOut := 'TARGET: ' + Target + LineEnding + 'BODY:' + LineEnding + Body;
    Exit;
  end;
  RunCapture(Which('gh'), ['api', '--method', 'POST',
    'repos/' + Doc.Repo + '/pulls/' + Doc.PR + '/comments',
    '--field', 'body=' + Body,
    '--field', 'commit_id=' + Doc.HeadSHA,
    '--field', 'path=' + Doc.ClaimRows[Idx].FilePath,
    '--field', 'side=RIGHT',
    '-F', 'line=' + Doc.ClaimRows[Idx].Line,
    '--jq', '.html_url'], 60000, Url, Code);
  if Code <> 0 then
  begin
    TextErr := Url;
    ExitCode := ExitPRFail;
    Exit(False);
  end;
  TextOut := 'Review comment publicado: ' + Trim(Url) + LineEnding;
end;

function ScannerNameFromSkip(const Line: string): string;
var
  S: string;
  P: Integer;
begin
  S := Trim(Line);
  if Copy(S, 1, 4) = '[!] ' then
    Delete(S, 1, 4);
  P := Pos(' não instalado', S);
  if P > 1 then
    Result := Copy(S, 1, P - 1)
  else
    Result := 'scanner';
end;

function ScannerCoverageLine(const Review: string): string;
var
  SL: TStringList;
  i, M, N: Integer;
  Line, Name, Kind, Token, Absent: string;
  Missing, Header: Boolean;
begin
  Result := '';
  M := 0;
  N := 0;
  Absent := '';
  SL := TStringList.Create;
  try
    SL.Text := Review;
    i := 0;
    while i < SL.Count do
    begin
      Line := SL[i];
      Header := (Length(Line) >= 8) and (Copy(Line, 1, 4) = '--- ') and
        (Copy(Line, Length(Line) - 3, 4) = ' ---');
      if Header and (Pos('cargo clippy', Line) = 0) then
      begin
        Inc(M);
        Missing := False;
        Name := '';
        Kind := '';
        Inc(i);
        while (i < SL.Count) and (Copy(SL[i], 1, 4) <> '--- ') and
          (Copy(SL[i], 1, 3) <> '===') do
        begin
          if Pos('erro de execução', SL[i]) > 0 then
          begin
            Missing := True;
            Name := 'semgrep';
            Kind := 'falhou';
          end
          else if Pos('não instalado', SL[i]) > 0 then
          begin
            Missing := True;
            Name := ScannerNameFromSkip(SL[i]);
            Kind := 'ausente';
          end;
          Inc(i);
        end;
        if Missing then
        begin
          Token := Name + ': ' + Kind;
          if Pos(Token, Absent) = 0 then
          begin
            if Absent <> '' then
              Absent := Absent + ', ';
            Absent := Absent + Token;
          end;
        end
        else
          Inc(N);
      end
      else
        Inc(i);
    end;
  finally
    SL.Free;
  end;
  if (M = 0) or (Absent = '') or (N = M) then
    Exit;
  Result := 'Cobertura: ' + IntToStr(N) + '/' + IntToStr(M) + ' scanners (' + Absent + ')';
end;

function IsDigits(const S: string): Boolean;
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

function ValidRepo(const S: string): Boolean;
var
  P, i: Integer;
  a, b: string;
begin
  P := Pos('/', S);
  if P < 2 then
    Exit(False);
  a := Copy(S, 1, P - 1);
  b := Copy(S, P + 1, MaxInt);
  if (a = '') or (b = '') or (Pos('/', b) > 0) then
    Exit(False);
  for i := 1 to Length(a) do
    if not (a[i] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '.', '-']) then
      Exit(False);
  for i := 1 to Length(b) do
    if not (b[i] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '.', '-']) then
      Exit(False);
  Result := True;
end;

function RunCodeReviewPRComment(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  i: Integer;
  A, PR, Repo, AnchorPath, AnchorLine: string;
  Targets: TStringList;
  Combined, HeadSha, Title, Status, Review, Comment, Url, Coverage: string;
  Code, CRCode: Integer;
  OutCR, ErrCR, Alvo: string;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  PR := '';
  Repo := '';
  AnchorPath := '';
  AnchorLine := '';
  for i := 0 to High(Args) do
    if Args[i] = '--from-report' then
      Exit(RunPhasedReportPRComment(Args, TextOut, TextErr, ExitCode));
  Targets := TStringList.Create;
  try
    i := 0;
    while i <= High(Args) do
    begin
      A := Args[i];
      if (A = '--help') or (A = '-h') then
      begin
        TextOut :=
          'uso: kp-code-review-pr-comment --pr NUMERO --repo OWNER/REPO \' + LineEnding +
          '  --path ARQUIVO --line LINHA --target ARQUIVO_OU_DIRETORIO [--target ...]' + LineEnding +
          '     kp-code-review-pr-comment --from-report PATH --finding ID [--dry-run]' + LineEnding +
          '     kp-code-review-pr-comment --from-report PATH --summary [--dry-run]' + LineEnding;
        Exit;
      end
      else if (A = '--pr') or (A = '--repo') or (A = '--path') or (A = '--line') or
        (A = '--target') then
      begin
        if i + 1 > High(Args) then
        begin
          TextErr := 'kp-code-review-pr-comment: ' + A + ' exige um valor' + LineEnding;
          ExitCode := ExitPRUsage;
          Exit(False);
        end;
        if A = '--pr' then
          PR := Args[i + 1]
        else if A = '--repo' then
          Repo := Args[i + 1]
        else if A = '--path' then
          AnchorPath := Args[i + 1]
        else if A = '--line' then
          AnchorLine := Args[i + 1]
        else
          Targets.Add(Args[i + 1]);
        Inc(i, 2);
      end
      else
      begin
        TextErr := 'kp-code-review-pr-comment: opção desconhecida: ' + A + LineEnding;
        ExitCode := ExitPRUsage;
        Exit(False);
      end;
    end;
    if not IsDigits(PR) then
    begin
      TextErr := 'kp-code-review-pr-comment: PR inválido' + LineEnding;
      ExitCode := ExitPRUsage;
      Exit(False);
    end;
    if not ValidRepo(Repo) then
    begin
      TextErr := 'kp-code-review-pr-comment: repo inválido' + LineEnding;
      ExitCode := ExitPRUsage;
      Exit(False);
    end;
    if not IsDigits(AnchorLine) then
    begin
      TextErr := 'kp-code-review-pr-comment: line inválida' + LineEnding;
      ExitCode := ExitPRUsage;
      Exit(False);
    end;
    if AnchorPath = '' then
    begin
      TextErr := 'kp-code-review-pr-comment: --path é obrigatório' + LineEnding;
      ExitCode := ExitPRUsage;
      Exit(False);
    end;
    if Targets.Count = 0 then
    begin
      TextErr := 'kp-code-review-pr-comment: informe ao menos um --target' + LineEnding;
      ExitCode := ExitPRUsage;
      Exit(False);
    end;
    if Which('gh') = '' then
    begin
      TextErr := 'kp-code-review-pr-comment: gh não instalado' + LineEnding;
      ExitCode := ExitPRFail;
      Exit(False);
    end;
    for i := 0 to Targets.Count - 1 do
      if not (FileExists(Targets[i]) or DirectoryExists(Targets[i])) then
      begin
        TextErr := 'kp-code-review-pr-comment: alvo inexistente: ' + Targets[i] + LineEnding;
        ExitCode := ExitPRFail;
        Exit(False);
      end;
    RunCapture(Which('gh'), ['pr', 'view', PR, '--repo', Repo, '--json', 'headRefOid',
      '--jq', '.headRefOid'], 60000, HeadSha, Code);
    HeadSha := Trim(HeadSha);
    RunCapture(Which('gh'), ['pr', 'view', PR, '--repo', Repo, '--json', 'title', '--jq',
      '.title'], 60000, Title, Code);
    Title := Trim(Title);
    RunCapture(Which('gh'), ['api', 'repos/' + Repo + '/pulls/' + PR + '/files', '--paginate',
      '--jq', '.[] | [.filename, .status] | @tsv'], 60000, Combined, Code);
    Status := '';
    with TStringList.Create do
    try
      Text := Combined;
      for i := 0 to Count - 1 do
        if (Pos(#9, Strings[i]) > 0) and
          (Copy(Strings[i], 1, Pos(#9, Strings[i]) - 1) = AnchorPath) then
        begin
          Status := Copy(Strings[i], Pos(#9, Strings[i]) + 1, MaxInt);
          Break;
        end;
    finally
      Free;
    end;
    if Status = '' then
    begin
      TextErr := 'kp-code-review-pr-comment: --path não pertence aos arquivos alterados do PR' +
        LineEnding;
      ExitCode := ExitPRFail;
      Exit(False);
    end;
    if Status = 'removed' then
    begin
      TextErr := 'kp-code-review-pr-comment: não é possível ancorar comentário em arquivo removido' +
        LineEnding;
      ExitCode := ExitPRFail;
      Exit(False);
    end;
    Review := '';
    Alvo := '';
    for i := 0 to Targets.Count - 1 do
    begin
      if i > 0 then
        Alvo := Alvo + ' ';
      Alvo := Alvo + Targets[i];
      Review := Review + '### Scanner target: ' + Targets[i] + LineEnding + LineEnding;
      RunCodeReview([Targets[i]], OutCR, ErrCR, CRCode);
      Review := Review + OutCR + ErrCR + LineEnding;
    end;
    Coverage := ScannerCoverageLine(Review);
    Comment :=
      '### Keen Platypus — PR review (advisory)' + LineEnding + LineEnding;
    if Coverage <> '' then
      Comment := Comment + Coverage + LineEnding + LineEnding;
    Comment := Comment +
      'PR: ' + Title + ' (#' + PR + ')' + LineEnding + LineEnding +
      'Este comentário foi gerado por ferramentas determinísticas locais. Ele não é status check e não decide merge; resolva esta conversa após corrigir ou justificar os achados.' +
      LineEnding +
      'Commit revisado: ' + HeadSha + LineEnding +
      'Alvo(s): ' + Alvo + LineEnding + LineEnding +
      '<details><summary>Saída dos scanners</summary>' + LineEnding + LineEnding +
      '```text' + LineEnding + Review + '```' + LineEnding + LineEnding +
      '</details>' + LineEnding;
    RunCapture(Which('gh'), ['api', '--method', 'POST',
      'repos/' + Repo + '/pulls/' + PR + '/comments',
      '--field', 'body=' + Comment,
      '--field', 'commit_id=' + HeadSha,
      '--field', 'path=' + AnchorPath,
      '--field', 'side=RIGHT',
      '-F', 'line=' + AnchorLine,
      '--jq', '.html_url'], 60000, Url, Code);
    if Code <> 0 then
    begin
      TextErr := Url;
      ExitCode := ExitPRFail;
      Exit(False);
    end;
    TextOut := 'Review comment publicado: ' + Trim(Url) + LineEnding;
  finally
    Targets.Free;
  end;
end;

end.
