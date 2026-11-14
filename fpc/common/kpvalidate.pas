unit kpvalidate;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  ExitValidateFail = 1;
  ExitValidateUsage = 2;

type
  TValidateOptions = record
    Help: Boolean;
    UsageError: Boolean;
    UsageMsg: string;
    Target: string;
    Model: string;
  end;

function ParseValidateArgs(const Args: array of string): TValidateOptions;
function ValidateUsage: string;
function BuildValidatePrompt(const Target, ReconOut: string): string;
function RunValidate(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;

implementation

uses
  kpcommon, kpharnessinvoke, kpsecuretemp;

function ValidateUsage: string;
begin
  Result := 'uso: kp-validate <target> [--model <provider>]' + LineEnding;
end;

function ParseValidateArgs(const Args: array of string): TValidateOptions;
var
  i: Integer;
  A: string;
begin
  Result.Help := False;
  Result.UsageError := False;
  Result.UsageMsg := '';
  Result.Target := '';
  Result.Model := 'gpt-5.5';
  i := 0;
  while i <= High(Args) do
  begin
    A := Args[i];
    if (A = '--help') or (A = '-h') then
    begin
      Result.Help := True;
      Exit;
    end
    else if A = '--model' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.UsageMsg := 'kp-validate: --model exige um nome de provider' + LineEnding;
        Exit;
      end;
      Result.Model := Args[i + 1];
      Inc(i, 2);
    end
    else if Result.Target = '' then
    begin
      Result.Target := A;
      Inc(i);
    end
    else
    begin
      { bash MODEL is $2 when $2 is not --model }
      Result.Model := A;
      Inc(i);
    end;
  end;
end;

function BuildValidatePrompt(const Target, ReconOut: string): string;
begin
  Result :=
    'Apply the security-recon skill (already loaded in this project), Stage 4, to the Stage 1' +
    LineEnding +
    'output that was just run for real against the authorized target `' + Target +
    '`. Real output,' + LineEnding +
    'unedited:' + LineEnding + LineEnding +
    '```' + LineEnding + ReconOut + LineEnding + '```' + LineEnding;
end;

function RunValidate(const Args: array of string; const Argv0: string;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  Opt: TValidateOptions;
  BinDir, RepoDir, ReconAbs, ReconOut, Prompt, Combined, ErrMsg: string;
  BinLines: TStringList;
  TempDir, PromptFile: string;
  Code: Integer;
  SL: TStringList;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  Opt := ParseValidateArgs(Args);
  if Opt.Help then
  begin
    TextOut := ValidateUsage;
    Exit(True);
  end;
  if Opt.UsageError then
  begin
    TextErr := Opt.UsageMsg;
    ExitCode := ExitValidateUsage;
    Exit(False);
  end;
  if Opt.Target = '' then
  begin
    TextErr := ValidateUsage;
    ExitCode := ExitValidateFail;
    Exit(False);
  end;
  RepoDir := ResolveRepoRoot(Argv0);
  BinDir := KpGetenv('KP_BIN');
  if BinDir = '' then
    BinDir := IncludeTrailingPathDelimiter(RepoDir) + 'bin';
  TextErr := '=== kp-validate: Stage 1 (kp-recon real) ===' + LineEnding;
  if not RunKpBin('kp-recon', Argv0, 'KP_RECON_BIN', [Opt.Target], 300000, ReconAbs,
    ReconOut, Code, ErrMsg) then
  begin
    TextErr := TextErr + ErrMsg + LineEnding;
    ExitCode := ExitValidateUsage;
    Exit(False);
  end;
  BinLines := TStringList.Create;
  try
    BinLines.Add('kp-recon=' + ReconAbs);
    TextErr := TextErr + FormatKpBinPathsBlock(BinLines) + ReconOut + LineEnding + LineEnding +
      '=== kp-validate: Stage 4 (raciocínio via zero, modelo=' + Opt.Model + ') ===' +
      LineEnding;
  finally
    BinLines.Free;
  end;
  Prompt := BuildValidatePrompt(Opt.Target, ReconOut);
  TempDir := '';
  if not MakePrivateTempDir('kp-validate', TempDir, ErrMsg) then
  begin
    TextErr := TextErr + 'kp-validate: private temp dir: ' + ErrMsg + LineEnding;
    ExitCode := ExitValidateFail;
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
    SetCurrentDir(RepoDir);
    InvokeHarnessTimed(['-f', PromptFile, '-m', Opt.Model, '--plan'],
      360000, Combined, Code);
    TextOut := Combined;
    ExitCode := Code;
    Result := Code = 0;
  finally
    RemovePrivateTempDir(TempDir);
  end;
end;

end.
