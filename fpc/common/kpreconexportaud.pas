unit kpreconexportaud;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  ExitAudUsage = 2;
  ExitAudFail = 1;

type
  TAudienceExportOptions = record
    Help, UsageError: Boolean;
    UsageMsg, Target, SrcFile, OutDir, Duration, Toolchain, Format: string;
  end;

function ParseAudienceArgs(const Args: array of string): TAudienceExportOptions;
function FrontmatterValue(const Source, Key: string): string;
function StripFrontmatterBody(const Source: string): string;
function RunAudienceExport(const Args: array of string; const Argv0, StdInText: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;

implementation

uses
  kpcommon, kpreconexport;

function ParseAudienceArgs(const Args: array of string): TAudienceExportOptions;
var
  i: Integer;
  A: string;
begin
  Result.Help := False;
  Result.UsageError := False;
  Result.UsageMsg := '';
  Result.Target := '';
  Result.SrcFile := '';
  Result.OutDir := '';
  Result.Duration := '';
  Result.Toolchain := '';
  Result.Format := 'all';
  i := 0;
  while i <= High(Args) do
  begin
    A := Args[i];
    if (A = '-h') or (A = '--help') then
    begin
      Result.Help := True;
      Exit;
    end
    else if A = '--target' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Exit;
      end;
      Result.Target := Args[i + 1];
      Inc(i, 2);
    end
    else if A = '--file' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Exit;
      end;
      Result.SrcFile := Args[i + 1];
      Inc(i, 2);
    end
    else if A = '--out-dir' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Exit;
      end;
      Result.OutDir := Args[i + 1];
      Inc(i, 2);
    end
    else if A = '--duration' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Exit;
      end;
      Result.Duration := Args[i + 1];
      Inc(i, 2);
    end
    else if A = '--tool' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Exit;
      end;
      Result.Toolchain := Args[i + 1];
      Inc(i, 2);
    end
    else if A = '--format' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Exit;
      end;
      Result.Format := Args[i + 1];
      Inc(i, 2);
    end
    else
    begin
      Result.UsageError := True;
      Result.UsageMsg := 'kp-recon-export-audience: argumento desconhecido: ' + A + LineEnding;
      Exit;
    end;
  end;
end;

function FrontmatterValue(const Source, Key: string): string;
var
  SL: TStringList;
  i, P: Integer;
  Line, K, V: string;
  InFM: Boolean;
begin
  Result := '';
  SL := TStringList.Create;
  try
    SL.Text := Source;
    if (SL.Count = 0) or (SL[0] <> '---') then
      Exit;
    InFM := True;
    for i := 1 to SL.Count - 1 do
    begin
      Line := SL[i];
      if Line = '---' then
        Exit;
      if not InFM then
        Continue;
      P := Pos(':', Line);
      if P = 0 then
        Continue;
      K := Copy(Line, 1, P - 1);
      V := Trim(Copy(Line, P + 1, MaxInt));
      if (Length(V) >= 2) and (V[1] = '"') and (V[Length(V)] = '"') then
        V := Copy(V, 2, Length(V) - 2);
      if K = Key then
        Exit(V);
    end;
  finally
    SL.Free;
  end;
end;

function StripFrontmatterBody(const Source: string): string;
var
  SL: TStringList;
  i, Start: Integer;
begin
  SL := TStringList.Create;
  try
    SL.Text := Source;
    Start := 0;
    if (SL.Count > 0) and (SL[0] = '---') then
    begin
      for i := 1 to SL.Count - 1 do
        if SL[i] = '---' then
        begin
          Start := i + 1;
          Break;
        end;
    end;
    Result := '';
    for i := Start to SL.Count - 1 do
    begin
      if Result <> '' then
        Result := Result + LineEnding;
      Result := Result + SL[i];
    end;
  finally
    SL.Free;
  end;
end;

function DefaultUnspec(const V, Fallback: string): string;
begin
  if Trim(V) = '' then
    Result := Fallback
  else
    Result := V;
end;

function RunAudienceExport(const Args: array of string; const Argv0, StdInText: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  Opt: TAudienceExportOptions;
  Source, Body, DateStr, Title, Sev, Cve, Mit, Risk, FileRef, LineRef: string;
  Digest, OutDir, Safe, Dest, Combined: string;
  Tmp, SrcPath: string;
  SL: TStringList;
  Code: Integer;
  WantDocx, WantPdf: Boolean;
  Audiences: array[0..2] of string;
  Paths: array[0..2] of string;
  i: Integer;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  Opt := ParseAudienceArgs(Args);
  if Opt.Help then
  begin
    TextOut := 'uso: kp-recon-export-audience --target NOME [opções]' + LineEnding;
    Exit;
  end;
  if Opt.UsageError then
  begin
    TextErr := Opt.UsageMsg;
    ExitCode := ExitAudUsage;
    Exit(False);
  end;
  if Opt.Target = '' then
  begin
    TextErr := 'kp-recon-export-audience: --target é obrigatório' + LineEnding;
    ExitCode := ExitAudUsage;
    Exit(False);
  end;
  if not ((Opt.Format = 'md') or (Opt.Format = 'docx') or (Opt.Format = 'pdf') or
    (Opt.Format = 'all')) then
  begin
    TextErr := 'kp-recon-export-audience: --format deve ser md, docx, pdf ou all' + LineEnding;
    ExitCode := ExitAudUsage;
    Exit(False);
  end;
  OutDir := Opt.OutDir;
  if OutDir = '' then
    OutDir := KpGetenv('KP_RECON_AUDIENCE_OUT_DIR');
  if OutDir = '' then
    OutDir := KpGetenv('ZERO_RECON_OUT_DIR');
  if OutDir = '' then
    OutDir := IncludeTrailingPathDelimiter(KpGetenv('HOME')) +
      'Projects/dev/obsidian-vault/lab-op/infra/recon-reports';
  if Opt.SrcFile <> '' then
  begin
    if not FileExists(Opt.SrcFile) then
    begin
      TextErr := 'kp-recon-export-audience: arquivo ilegível: ' + Opt.SrcFile + LineEnding;
      ExitCode := ExitAudFail;
      Exit(False);
    end;
    SL := TStringList.Create;
    try
      SL.LoadFromFile(Opt.SrcFile);
      Source := SL.Text;
    finally
      SL.Free;
    end;
    SrcPath := Opt.SrcFile;
  end
  else
  begin
    Source := StdInText;
    Tmp := GetTempFileName(GetTempDir, 'kp-aud-src');
    SL := TStringList.Create;
    try
      SL.Text := Source;
      SL.SaveToFile(Tmp);
    finally
      SL.Free;
    end;
    SrcPath := Tmp;
  end;
  Body := StripFrontmatterBody(Source);
  if Trim(Body) = '' then
  begin
    TextErr := 'kp-recon-export-audience: conteúdo vazio' + LineEnding;
    ExitCode := ExitAudFail;
    Exit(False);
  end;
  WantDocx := (Opt.Format = 'docx') or (Opt.Format = 'all');
  WantPdf := (Opt.Format = 'pdf') or (Opt.Format = 'all');
  if WantDocx and (Which('pandoc') = '') then
  begin
    TextErr := 'kp-recon-export-audience: pandoc não instalado' + LineEnding;
    ExitCode := ExitAudFail;
    Exit(False);
  end;
  if WantPdf and (Which('md2pdf-igeti') = '') then
  begin
    TextErr := 'kp-recon-export-audience: md2pdf-igeti não instalado para compilação PDF' + LineEnding;
    ExitCode := ExitAudFail;
    Exit(False);
  end;
  DateStr := DefaultUnspec(FrontmatterValue(Source, 'date'), FormatDateTime('yyyy-mm-dd', Date));
  Title := DefaultUnspec(FrontmatterValue(Source, 'title'), 'Finding — ' + Opt.Target);
  Sev := DefaultUnspec(FrontmatterValue(Source, 'severity'), 'não especificada no achado de entrada');
  Cve := DefaultUnspec(FrontmatterValue(Source, 'cve'), 'não especificado no achado de entrada');
  Mit := DefaultUnspec(FrontmatterValue(Source, 'mitigation'), 'não especificada no achado de entrada');
  Risk := DefaultUnspec(FrontmatterValue(Source, 'business_risk'), 'não especificado no achado de entrada');
  FileRef := DefaultUnspec(FrontmatterValue(Source, 'file'), 'não especificado no achado de entrada');
  LineRef := DefaultUnspec(FrontmatterValue(Source, 'line'), 'não especificada no achado de entrada');
  if Opt.Duration = '' then
    Opt.Duration := DefaultUnspec(FrontmatterValue(Source, 'duration'), 'não especificada');
  if Opt.Toolchain = '' then
    Opt.Toolchain := DefaultUnspec(FrontmatterValue(Source, 'tool'), 'não especificado');
  Digest := FileSHA256Hex(SrcPath);
  Safe := SafeTargetSlug(Opt.Target);
  ForceDirectories(OutDir);
  Audiences[0] := 'dev';
  Audiences[1] := 'pmo';
  Audiences[2] := 'ciso';
  for i := 0 to 2 do
  begin
    Dest := IncludeTrailingPathDelimiter(OutDir) + DateStr + '_' + Safe + '_' + Audiences[i] + '.md';
    Paths[i] := Dest;
    SL := TStringList.Create;
    try
      case Audiences[i] of
        'dev':
          SL.Text :=
            '---' + LineEnding + 'title: "' + Title + ' — dev"' + LineEnding +
            'date: ' + DateStr + LineEnding + 'audience: dev' + LineEnding +
            'target: "' + Opt.Target + '"' + LineEnding +
            'source_sha256: "' + Digest + '"' + LineEnding + '---' + LineEnding + LineEnding +
            '# ' + Title + LineEnding + LineEnding +
            '**Audiência:** dev<br>' + LineEnding +
            '**Achado de origem (SHA-256):** `' + Digest + '`' + LineEnding + LineEnding +
            '## Evidência técnica' + LineEnding + LineEnding + Body + LineEnding + LineEnding +
            '## Referência arquivo:linha-equivalente' + LineEnding + LineEnding +
            '- Arquivo: ' + FileRef + LineEnding +
            '- Linha: ' + LineRef + LineEnding +
            '- Ferramenta/cadeia: ' + Opt.Toolchain + LineEnding + LineEnding +
            '## Validação' + LineEnding + LineEnding +
            'Use a evidência acima para reproduzir ou corrigir o achado. O compilador não inferiu localização,' +
            LineEnding +
            'severidade ou correção que não estivesse no documento de entrada.' + LineEnding;
        'pmo':
          SL.Text :=
            '---' + LineEnding + 'title: "' + Title + ' — PMO"' + LineEnding +
            'date: ' + DateStr + LineEnding + 'audience: PMO' + LineEnding +
            'target: "' + Opt.Target + '"' + LineEnding +
            'source_sha256: "' + Digest + '"' + LineEnding + '---' + LineEnding + LineEnding +
            '# Resumo executivo — ' + Opt.Target + LineEnding + LineEnding +
            '**Audiência:** PMO<br>' + LineEnding +
            '**Achado de origem (SHA-256):** `' + Digest + '`' + LineEnding + LineEnding +
            '## O que precisa de decisão' + LineEnding + LineEnding +
            'O texto abaixo é a mesma evidência processada do achado original. A camada PMO não cria uma' +
            LineEnding +
            'conclusão nova nem converte ausência de evidência em risco confirmado.' + LineEnding + LineEnding +
            Body + LineEnding + LineEnding +
            '## Risco de negócio' + LineEnding + LineEnding + Risk + LineEnding + LineEnding +
            '## Planejamento' + LineEnding + LineEnding +
            '- Severidade informada: ' + Sev + LineEnding +
            '- Mitigação informada: ' + Mit + LineEnding +
            '- Duração/coleta: ' + Opt.Duration + LineEnding +
            '- Responsável e prazo: não especificados no achado de entrada' + LineEnding;
      else
        SL.Text :=
          '---' + LineEnding + 'title: "' + Title + ' — CISO"' + LineEnding +
          'date: ' + DateStr + LineEnding + 'audience: CISO' + LineEnding +
          'target: "' + Opt.Target + '"' + LineEnding +
          'source_sha256: "' + Digest + '"' + LineEnding + '---' + LineEnding + LineEnding +
          '# Registro de risco GRC — ' + Opt.Target + LineEnding + LineEnding +
          '**Audiência:** CISO<br>' + LineEnding +
          '**Achado de origem (SHA-256):** `' + Digest + '`' + LineEnding + LineEnding +
          '| Campo | Valor informado |' + LineEnding + '|---|---|' + LineEnding +
          '| Severidade | ' + Sev + ' |' + LineEnding +
          '| CVE | ' + Cve + ' |' + LineEnding +
          '| Mitigação | ' + Mit + ' |' + LineEnding +
          '| Risco de negócio | ' + Risk + ' |' + LineEnding +
          '| Evidência | ' + FileRef + ':' + LineRef + ' |' + LineEnding + LineEnding +
          '## Evidência canônica' + LineEnding + LineEnding + Body + LineEnding + LineEnding +
          '## Controle e acompanhamento' + LineEnding + LineEnding +
          'O registro deve ser aceito, mitigado ou formalmente excepcionado por uma pessoa responsável.' +
          LineEnding +
          'Nenhuma severidade, CVE ou eficácia de mitigação foi inventada pelo publicador.' + LineEnding;
      end;
      SL.SaveToFile(Dest);
    finally
      SL.Free;
    end;
  end;
  if WantDocx then
    for i := 0 to 2 do
      RunCapture(Which('pandoc'), [Paths[i], '-o', ChangeFileExt(Paths[i], '.docx')],
        120000, Combined, Code);
  if WantPdf then
    RunCapture(Which('md2pdf-igeti'), ['--retrato', '--outdir', OutDir, Paths[0], Paths[1],
      Paths[2]], 180000, Combined, Code);
  TextOut := 'kp-recon-export-audience: origem SHA-256 ' + Digest + LineEnding +
    'kp-recon-export-audience: 3 variantes geradas em ' + OutDir + LineEnding;
  for i := 0 to 2 do
    TextOut := TextOut + '  ' + Paths[i] + LineEnding;
  if (Opt.SrcFile = '') and FileExists(SrcPath) then
    DeleteFile(SrcPath);
end;

end.
