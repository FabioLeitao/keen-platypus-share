unit kpharnessinvoke;

{$mode objfpc}{$H+}

{ Unique harness argv assembler (keen-platypus#50, #115, #137).
  Defaults: KP_HARNESS_CMD / KP_HARNESS_EXEC_SUBCOMMAND. Callers never
  concatenate the default binary name with the default subcommand. }

interface

uses
  Classes, SysUtils, kpsecuretemp;

const
  DefaultHarnessCmd = 'zero';
  DefaultHarnessSub = 'exec';

function HarnessCmd: string;
function HarnessSubcommand: string;
{ True when KP_HARNESS_CMD (default zero) names the zero, by base name. Checks that
  exist only in the zero (skills.lock, exec --plan --list-tools, its installer)
  run only then (keen-platypus#469). }
function HarnessIsZero: Boolean;
{ Binary name of a harness command (may be a path), lowercase, ".exe" dropped in any case. }
function HarnessBaseName(const Cmd: string): string;
procedure FillHarnessArgv(const Extra: array of string; Args: TStrings);
function InvokeHarness(const Extra: array of string; out Combined: string;
  out Code: Integer): Boolean;
{ Same as InvokeHarness with a wall-clock limit (0 = none). Code 124 = timeout. }
function InvokeHarnessTimed(const Extra: array of string; TimeoutMs: Integer;
  out Combined: string; out Code: Integer): Boolean;
{ ChildEnv sets variables on the harness child only (5.45 pool channels); nil = inherit process env. }
function InvokeHarnessTimedEnv(const Extra: array of string; TimeoutMs: Integer; ChildEnv: TStringList;
  out Combined: string; out Code: Integer): Boolean;
{ Runs the configured harness binary with Args verbatim, WITHOUT the exec
  subcommand (for harness meta commands such as listing provider profiles).
  The binary name still comes only from HarnessCmd. }
function InvokeHarnessRaw(const Args: array of string; TimeoutMs: Integer;
  out Combined: string; out Code: Integer): Boolean;
{ Absolute path of the configured harness binary (KP_HARNESS_CMD, default zero). }
function HarnessExecutable(out AbsPath, ErrMsg: string; out Code: Integer): Boolean;
{ Records the binary PATH resolved: absolute path, first --version line, sha256.
  Writes stderr and, when set, KP_HARNESS_EVIDENCE_FILE for the kp-otel span.
  KP_HARNESS_SHA256 is an opt-in pin: mismatch fails. Unset means no pin. }
function RecordHarnessEvidence(const AbsPath: string; out Err: string): Boolean;

implementation

uses
  kpcommon;

function HarnessCmd: string;
begin
  Result := Trim(KpGetenv('KP_HARNESS_CMD'));
  if Result = '' then
    Result := DefaultHarnessCmd;
end;

function HarnessSubcommand: string;
begin
  Result := Trim(KpGetenv('KP_HARNESS_EXEC_SUBCOMMAND'));
  if Result = '' then
    Result := DefaultHarnessSub;
end;

function HarnessBaseName(const Cmd: string): string;
begin
  Result := LowerCase(ExtractFileName(Trim(Cmd)));
  if ExtractFileExt(Result) = '.exe' then
    Result := ChangeFileExt(Result, '');
end;

{ the one "is it the zero?" of the KP (keen-platypus#469, #471): the doctor uses HarnessBaseName too }
function HarnessIsZero: Boolean;
begin
  Result := HarnessBaseName(HarnessCmd) = DefaultHarnessCmd;
end;

procedure FillHarnessArgv(const Extra: array of string; Args: TStrings);
var
  i: Integer;
begin
  Args.Clear;
  Args.Add(HarnessSubcommand);
  for i := 0 to High(Extra) do
    Args.Add(Extra[i]);
end;

function ResolveHarnessExe(out Exe, Err: string; out Code: Integer): Boolean;
begin
  Exe := '';
  Err := '';
  Code := 1;
  Result := False;
  if HarnessCmd = '' then
  begin
    Err := 'kp-harness-invoke: KP_HARNESS_CMD vazio';
    Code := 2;
    Exit;
  end;
  Exe := Which(HarnessCmd);
  if Exe = '' then
  begin
    Err := 'kp-harness-invoke: harness não encontrado no PATH: ' + HarnessCmd;
    Exit;
  end;
  Result := True;
end;

function RecordHarnessEvidence(const AbsPath: string; out Err: string): Boolean;
var
  Ver, Hash, Want, EvidencePath, Combined: string;
  Code: Integer;
  SL: TStringList;
begin
  Err := '';
  Result := True;
  if AbsPath = '' then
    Exit;
  Ver := '';
  if RunCapture(AbsPath, ['--version'], 10000, Combined, Code) and (Code = 0) then
    Ver := Trim(FirstLine(Combined));
  Hash := LowerCase(FileSHA256Hex(AbsPath));
  Want := LowerCase(Trim(KpGetenv('KP_HARNESS_SHA256')));
  WriteLn(StdErr, 'kp-harness: path=' + AbsPath + ' version=' + Ver + ' sha256=' + Hash);
  EvidencePath := Trim(KpGetenv('KP_HARNESS_EVIDENCE_FILE'));
  if EvidencePath <> '' then
  begin
    SL := TStringList.Create;
    try
      SL.Add('path=' + AbsPath);
      SL.Add('version=' + Ver);
      SL.Add('sha256=' + Hash);
      KpRegisterLiveFile(EvidencePath);
      SL.SaveToFile(EvidencePath);
    finally
      SL.Free;
    end;
  end;
  if (Want <> '') and (Want <> Hash) then
  begin
    Err := 'kp-harness-invoke: sha256 do harness não confere com KP_HARNESS_SHA256';
    WriteLn(StdErr, Err);
    Result := False;
  end;
end;

function InvokeHarnessTimed(const Extra: array of string; TimeoutMs: Integer;
  out Combined: string; out Code: Integer): Boolean;
begin
  Result := InvokeHarnessTimedEnv(Extra, TimeoutMs, nil, Combined, Code);
end;

function InvokeHarnessTimedEnv(const Extra: array of string; TimeoutMs: Integer; ChildEnv: TStringList;
  out Combined: string; out Code: Integer): Boolean;
var
  Exe: string;
  SL: TStringList;
  Dyn: array of string;
  i: Integer;
begin
  Combined := '';
  Result := False;
  if not ResolveHarnessExe(Exe, Combined, Code) then
    Exit;
  if not RecordHarnessEvidence(Exe, Combined) then
  begin
    Code := 1;
    Exit;
  end;
  SL := TStringList.Create;
  try
    FillHarnessArgv(Extra, SL);
    SetLength(Dyn, SL.Count);
    for i := 0 to SL.Count - 1 do
      Dyn[i] := SL[i];
  finally
    SL.Free;
  end;
  Result := RunCaptureExDirEnv(Exe, Dyn, TimeoutMs, '', '', ChildEnv, Combined, Code);
end;

function InvokeHarness(const Extra: array of string; out Combined: string;
  out Code: Integer): Boolean;
begin
  Result := InvokeHarnessTimed(Extra, 0, Combined, Code);
end;

function InvokeHarnessRaw(const Args: array of string; TimeoutMs: Integer;
  out Combined: string; out Code: Integer): Boolean;
var
  Exe: string;
begin
  Combined := '';
  Result := False;
  if not ResolveHarnessExe(Exe, Combined, Code) then
    Exit;
  if not RecordHarnessEvidence(Exe, Combined) then
  begin
    Code := 1;
    Exit;
  end;
  Result := RunCapture(Exe, Args, TimeoutMs, Combined, Code);
end;

function HarnessExecutable(out AbsPath, ErrMsg: string; out Code: Integer): Boolean;
begin
  AbsPath := '';
  ErrMsg := '';
  Result := ResolveHarnessExe(AbsPath, ErrMsg, Code);
end;

end.
