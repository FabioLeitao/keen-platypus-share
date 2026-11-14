unit kpreconexport;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  ExitExportFail = 1;

type
  TReconExportOptions = record
    Help: Boolean;
    UsageError: Boolean;
    UsageMsg: string;
    Target: string;
    SrcFile: string;
    Duration: string;
    Toolchain: string;
  end;

function ParseReconExportArgs(const Args: array of string): TReconExportOptions;
function SafeTargetSlug(const Target: string): string;
function WrapFrontmatter(const Body, Target, DateStr, Duration, Toolchain: string): string;
function RunReconExport(const Args: array of string; const Argv0, StdInText: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;

implementation

uses
  kpcommon;

function ParseReconExportArgs(const Args: array of string): TReconExportOptions;
var
  i: Integer;
  A: string;
begin
  Result.Help := False;
  Result.UsageError := False;
  Result.UsageMsg := '';
  Result.Target := '';
  Result.SrcFile := '';
  Result.Duration := '';
  Result.Toolchain := '';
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
        Result.UsageMsg := 'kp-recon-export: --target é obrigatório' + LineEnding;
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
    else
    begin
      Result.UsageError := True;
      Result.UsageMsg := 'kp-recon-export: argumento desconhecido: ' + A + LineEnding;
      Exit;
    end;
  end;
end;

function SafeTargetSlug(const Target: string): string;
var
  i: Integer;
  C: Char;
  PrevDash: Boolean;
begin
  Result := '';
  PrevDash := False;
  for i := 1 to Length(Target) do
  begin
    C := Target[i];
    if C in ['a'..'z', 'A'..'Z', '0'..'9'] then
    begin
      Result := Result + C;
      PrevDash := False;
    end
    else if not PrevDash then
    begin
      Result := Result + '-';
      PrevDash := True;
    end;
  end;
  while (Length(Result) > 0) and (Result[1] = '-') do
    Delete(Result, 1, 1);
  while (Length(Result) > 0) and (Result[Length(Result)] = '-') do
    Delete(Result, Length(Result), 1);
end;

function WrapFrontmatter(const Body, Target, DateStr, Duration, Toolchain: string): string;
var
  Tool, Dur: string;
begin
  if Copy(Body, 1, 3) = '---' then
    Exit(Body);
  Tool := Toolchain;
  if Tool = '' then
    Tool := 'not specified';
  Dur := Duration;
  if Dur = '' then
    Dur := 'not specified';
  Result :=
    '---' + LineEnding +
    'title: "Recon Report — ' + Target + '"' + LineEnding +
    'date: ' + DateStr + LineEnding +
    'target: "' + Target + '"' + LineEnding +
    'tool: "' + Tool + '"' + LineEnding +
    'authorization: "Authorized security research on operator''s own home lab network — purple-team/blue-team recon exercise"' + LineEnding +
    'scope: "Read-only recon only, no exploitation performed"' + LineEnding +
    'duration: "' + Dur + '"' + LineEnding +
    '---' + LineEnding + LineEnding +
    '# Recon Report — ' + Target + LineEnding + LineEnding +
    Body;
end;

function TryNotify(const BinName, Msg: string; var TextErr: string): Boolean;
var
  Exe, Combined: string;
  Code: Integer;
begin
  Result := True;
  Exe := Which(BinName);
  if Exe = '' then
  begin
    TextErr := TextErr + 'kp-recon-export: aviso — ' + BinName + ' não encontrado' + LineEnding;
    Exit;
  end;
  if not RunCapture(Exe, [Msg], 30000, Combined, Code) or (Code <> 0) then
    TextErr := TextErr + 'kp-recon-export: aviso — notificação falhou, export OK' + LineEnding;
end;

function RunReconExport(const Args: array of string; const Argv0, StdInText: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  Opt: TReconExportOptions;
  OutDir, DateStr, OutMd, Body, FinalC, Combined, PdfHint: string;
  SL: TStringList;
  Code: Integer;
  Md2: string;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  Opt := ParseReconExportArgs(Args);
  if Opt.Help then
  begin
    TextOut :=
      'uso: kp-recon-export --target <nome> --file <relatorio.md> [--duration Xs] [--tool "comando"]' +
      LineEnding +
      '     cat relatorio.md | kp-recon-export --target <nome>' + LineEnding;
    Exit;
  end;
  if Opt.UsageError then
  begin
    if Opt.UsageMsg = '' then
      Opt.UsageMsg := 'kp-recon-export: --target é obrigatório' + LineEnding;
    TextErr := Opt.UsageMsg;
    ExitCode := ExitExportFail;
    Exit(False);
  end;
  if Opt.Target = '' then
  begin
    TextErr := 'kp-recon-export: --target é obrigatório' + LineEnding;
    ExitCode := ExitExportFail;
    Exit(False);
  end;
  OutDir := KpGetenv('ZERO_RECON_OUT_DIR');
  if OutDir = '' then
    OutDir := IncludeTrailingPathDelimiter(KpGetenv('HOME')) +
      'Projects/dev/obsidian-vault/lab-op/infra/recon-reports';
  ForceDirectories(OutDir);
  DateStr := FormatDateTime('yyyy-mm-dd', Date);
  OutMd := IncludeTrailingPathDelimiter(OutDir) + DateStr + '_' + SafeTargetSlug(Opt.Target) +
    '_recon.md';
  if Opt.SrcFile <> '' then
  begin
    SL := TStringList.Create;
    try
      SL.LoadFromFile(Opt.SrcFile);
      Body := SL.Text;
    finally
      SL.Free;
    end;
  end
  else
    Body := StdInText;
  if Trim(Body) = '' then
  begin
    TextErr := 'kp-recon-export: conteudo vazio (nem --file nem stdin trouxe nada)' + LineEnding;
    ExitCode := ExitExportFail;
    Exit(False);
  end;
  FinalC := WrapFrontmatter(Body, Opt.Target, DateStr, Opt.Duration, Opt.Toolchain);
  SL := TStringList.Create;
  try
    SL.Text := FinalC;
    SL.SaveToFile(OutMd);
  finally
    SL.Free;
  end;
  TextErr := TextErr + 'kp-recon-export: MD salvo em ' + OutMd + LineEnding;
  Md2 := Which('md2pdf-igeti');
  if Md2 <> '' then
    RunCapture(Md2, [OutMd], 120000, Combined, Code)
  else
    TextErr := TextErr + 'kp-recon-export: aviso — md2pdf-igeti não encontrado' + LineEnding;
  PdfHint := ChangeFileExt(OutMd, '.pdf');
  TextOut :=
    'kp-recon-export: pronto' + LineEnding +
    '  md:  ' + OutMd + LineEnding +
    '  pdf: ' + PdfHint + LineEnding;
  if KpGetenv('KP_NOTIFY_SIGNAL') = '1' then
    TryNotify('kp-notify-signal', 'export concluído: ' + Opt.Target + ' (md: ' + OutMd + ')', TextErr);
  if KpGetenv('KP_NOTIFY_WEBHOOK') = '1' then
    TryNotify('kp-notify-webhook', 'export concluído: ' + Opt.Target + ' (md: ' + OutMd + ')', TextErr);
end;

end.
