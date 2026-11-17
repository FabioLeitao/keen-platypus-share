unit kpharness;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, kprecords;

const
  ExitHarnessFail = 1;
  ExitHarnessUsage = 2;

type
  THarnessOptions = record
    DryRun: Boolean;
    JsonOut: Boolean;
    Help: Boolean;
    UsageError: Boolean;
    Unknown: string;
    InstallDeps: Boolean;
    YesConfirm: Boolean;
  end;

function ParseHarnessArgs(const Args: array of string): THarnessOptions;
function RunHarness(const RepoRoot: string; const Opt: THarnessOptions;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;

implementation

uses
  kpcommon, kpharnessinvoke, kpinstall;

function ParseHarnessArgs(const Args: array of string): THarnessOptions;
var
  i: Integer;
begin
  Result.DryRun := False;
  Result.JsonOut := False;
  Result.Help := False;
  Result.UsageError := False;
  Result.Unknown := '';
  Result.InstallDeps := False;
  Result.YesConfirm := False;
  i := 0;
  while i <= High(Args) do
  begin
    if Args[i] = '--dry-run' then
      Result.DryRun := True
    else if Args[i] = '--json' then
      Result.JsonOut := True
    else if Args[i] = '--install-deps' then
      Result.InstallDeps := True
    else if Args[i] = '--yes' then
      Result.YesConfirm := True
    else if (Args[i] = '-h') or (Args[i] = '--help') then
      Result.Help := True
    else
    begin
      Result.UsageError := True;
      Result.Unknown := Args[i];
      Exit;
    end;
    Inc(i);
  end;
end;

function RunHarness(const RepoRoot: string; const Opt: THarnessOptions;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  Names, Paths: TStringList;
  Checks: TKpCheckList;
  i, Code: Integer;
  Combined, HarnessName, HarnessBin: string;
  Failed: Boolean;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  if Opt.Help then
  begin
    TextOut := 'uso: kp-harness-setup [--dry-run] [--json] [--install-deps [--yes]]' + LineEnding;
    Exit;
  end;
  if Opt.UsageError then
  begin
    TextErr := 'kp-harness-setup: opção desconhecida: ' + Opt.Unknown + LineEnding +
      'uso: kp-harness-setup [--dry-run] [--json] [--install-deps [--yes]]' + LineEnding;
    ExitCode := ExitHarnessUsage;
    Exit(False);
  end;
  { keen-platypus#469: the harness is KP_HARNESS_CMD (default zero), never a fixed
    'zero'. Installing the harness and `zero skills add` exist only in the zero. }
  HarnessName := HarnessCmd;
  if not HarnessExecutable(HarnessBin, Combined, Code) then
  begin
    if Opt.InstallDeps then
    begin
      if not HarnessIsZero then
      begin
        TextErr := 'kp-harness-setup: --install-deps só instala o zero; instale ''' +
          HarnessName + ''' à mão (KP_HARNESS_CMD)' + LineEnding;
        ExitCode := ExitHarnessFail;
        Exit(False);
      end;
      if not TryInstallDep(ikZero, Opt.YesConfirm, Opt.DryRun, Combined, TextErr, Code) then
      begin
        TextOut := Combined;
        ExitCode := Code;
        Exit(False);
      end;
      TextOut := Combined;
      if Opt.DryRun then
        Exit(True);
    end;
    if not HarnessExecutable(HarnessBin, Combined, Code) then
    begin
      TextErr := 'kp-harness-setup: ''' + HarnessName +
        ''' não encontrado no PATH — instale o harness primeiro' + LineEnding;
      if HarnessIsZero then
        TextErr := TextErr +
          'Dica: kp-harness-setup --install-deps (TTY s/N) ou --yes; ver SETUP.md' + LineEnding
      else
        TextErr := TextErr + 'Dica: KP_HARNESS_CMD define o harness; ver SETUP.md' + LineEnding;
      ExitCode := ExitHarnessFail;
      Exit(False);
    end;
  end;
  Names := TStringList.Create;
  Paths := TStringList.Create;
  try
    CollectSkillDirs(RepoRoot, Names, Paths);
    if Names.Count = 0 then
      TextErr := 'kp-harness-setup: nenhum skills/*/SKILL.md encontrado em ' + RepoRoot + LineEnding;
    Failed := False;
    SetLength(Checks, 0);
    for i := 0 to Names.Count - 1 do
    begin
      if not HarnessIsZero then
      begin
        AppendCheck(Checks, 'info', Names[i],
          'as skills do repo são instaladas pelo zero (zero skills add); com o harness ' +
          HarnessName + ', carregue-as pelo mecanismo dele');
        Continue;
      end;
      if Opt.DryRun then
      begin
        AppendCheck(Checks, 'info', Names[i],
          'dry-run — instalaria via: zero skills add ' + Paths[i] + ' --force');
        Continue;
      end;
      if RunCapture(HarnessBin, ['skills', 'add', Paths[i], '--force', '--json'],
        120000, Combined, Code) then
        AppendCheck(Checks, 'ok', Names[i], 'instalada/atualizada')
      else
      begin
        AppendCheck(Checks, 'fail', Names[i],
          'zero skills add falhou: ' + StringReplace(Combined, LineEnding, ' ', [rfReplaceAll]));
        Failed := True;
      end;
    end;
    if Opt.JsonOut then
      TextOut := FormatChecksJson('kp-harness-setup', Checks) + LineEnding
    else
      TextOut := FormatSection(Checks);
    if Failed then
    begin
      ExitCode := ExitHarnessFail;
      Result := False;
    end;
  finally
    Names.Free;
    Paths.Free;
  end;
end;

end.
