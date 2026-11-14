unit kpremoraclient;

{$mode objfpc}{$H+}

{ External Sage Remora (DataBoar/sage-remora) — subprocess client only.
  No Clojure rules live in keen-platypus; KP orchestrates license + clojure -M:run. }

interface

uses
  Classes, SysUtils, fpjson, kprecords;

function ResolveRemoraLicensePath: string;
function RemoraLicenseConfigured: Boolean;
function LicenseCheckBinOverride: string;
function RemoraCheckoutDir: string;
function RemoraLicenseGrantValid(const BinPath, LicPath: string): Boolean;
procedure BridgeRemoraServiceLicenseEnv(const LicPath: string);
function RemoraTimeoutMs: Integer;
function RemoraTimeoutSeconds: Integer;
function BoundRemoraProcessLine(const Combined: string): string;

type
  { Closed vocabulary for why tier-0 cannot run (checked in this order). }
  TRemoraUnavailableCause = (
    racNone,
    racRemoraDirUnsetNoSage,
    racClojureMissing,
    racLicenseMissing,
    racLicenseInvalid,
    racTimeout,
    racProcessExit,
    racNoDecision
  );

function RemoraUnavailableSummary(const Cause: TRemoraUnavailableCause; ExitCode: Integer;
  const ProcessLine: string): string;
function PrepareRemoraInvoke(const BinPath: string; out LicPath, RemoraDir, SageExe: string): TRemoraUnavailableCause;
function InvokeRemora(const BinPath, RequestBody, Persona: string;
  out Combined: string; out ExitCode: Integer): Boolean;
function InvokeRemoraDetailed(const BinPath, RequestBody, Persona: string;
  out Combined: string; out ExitCode: Integer; out Cause: TRemoraUnavailableCause): Boolean;
function ParseRemoraFirstDecision(const SageResp: TJSONObject;
  out Verdict, Reason: string; out RecommendDeepTest: Boolean): Boolean;
procedure ProbeTier0RemoraPrerequisites(const BinPath: string; var Checks: TKpCheckList);

implementation

uses
  kpcommon, kplicensetrust;

function JsonStr(Obj: TJSONObject; const Name: string): string;
var
  D: TJSONData;
begin
  Result := '';
  if Obj = nil then
    Exit;
  D := Obj.Find(Name);
  if Assigned(D) and not (D is TJSONNull) then
    Result := D.AsString;
end;

function ResolveRemoraLicensePath: string;
begin
  Result := Trim(KpGetenv('KP_SAGE_LICENSE_JWT_FILE'));
  if Result <> '' then
    Exit;
  Result := CanonicalLicensePath;
  if (Result <> '') and not FileExists(Result) then
    Result := '';
end;

function RemoraLicenseConfigured: Boolean;
begin
  Result := ResolveRemoraLicensePath <> '';
end;

function LicenseCheckBinOverride: string;
begin
{$IFDEF KP_LICENSE_TEST_OVERRIDE}
  Result := Trim(KpGetenv('KP_LICENSE_CHECK_BIN'));
{$ELSE}
  Result := '';
{$ENDIF}
end;

function RemoraCheckoutDir: string;
begin
  Result := Trim(KpGetenv('KP_SAGE_REMORA_DIR'));
end;

function RemoraLicenseGrantValid(const BinPath, LicPath: string): Boolean;
var
  Root, LicCheckBin, Combined: string;
{$IFDEF KP_LICENSE_TEST_OVERRIDE}
  Ed25519Pub, MldsaPub: string;
{$ENDIF}
  Args: array of string;
  Code: Integer;
begin
  Result := False;
  Root := ResolveRepoRoot(BinPath);
  LicCheckBin := LicenseCheckBinOverride;
  if LicCheckBin = '' then
    LicCheckBin := IncludeTrailingPathDelimiter(Root) + 'bin' + PathDelim + 'kp-license-check';
  if not FileExists(LicCheckBin) then
    LicCheckBin := Which('kp-license-check');
  if LicCheckBin = '' then
    Exit;
  if not EmbeddedLicenseTrustReady then
    Exit;
  Args := ['-token', LicPath, '-require-grant', 'keen-platypus'];
{$IFDEF KP_LICENSE_TEST_OVERRIDE}
  if Trim(KpGetenv('KP_LICENSE_TEST_PUBKEY_OVERRIDE')) = '1' then
  begin
    Ed25519Pub := Trim(KpGetenv('KP_LICENSE_ED25519_PUB'));
    MldsaPub := Trim(KpGetenv('KP_LICENSE_MLDSA_PUB'));
    if (Ed25519Pub = '') or (MldsaPub = '') then
      Exit;
    Args := ['-token', LicPath, '-ed25519-pub', Ed25519Pub, '-mldsa-pub', MldsaPub,
             '-require-grant', 'keen-platypus'];
  end;
{$ENDIF}
  Result := RunCaptureEx(LicCheckBin, Args, 5000, '', Combined, Code) and (Code = 0);
end;

procedure BridgeRemoraServiceLicenseEnv(const LicPath: string);
begin
  { sage-remora#74: verify-license! exits 4 LICENSE: untrusted_key_override
    when SAGE_LICENSE_ED25519_PUB or SAGE_LICENSE_MLDSA_PUB is set. Bridge
    only the JWT path, and only when the caller left it empty. Do not set,
    overwrite, or unset the public-key variables. A caller preset is Remora's
    to refuse; KP then falls back like any other Remora refusal. }
  if Trim(KpGetenv('SAGE_LICENSE_JWT_FILE')) = '' then
    KpSetEnv('SAGE_LICENSE_JWT_FILE', LicPath);
end;

function RemoraTimeoutSeconds: Integer;
var
  S: string;
  N, Code: Integer;
begin
  { Default 10s, set 2026-10-06. Five cold clojure -M:run --persona
    code-review runs after sage-remora 83a21a8 released the agent pool:
    1.097, 1.087, 1.458, 1.759, 2.576s. Twice the max (5.152) rounded up
    to the next multiple of 10. Empty or invalid KP_SAGE_TIMEOUT uses
    this. A timeout escalates; it does not approve. }
  S := Trim(KpGetenv('KP_SAGE_TIMEOUT'));
  if S = '' then
    Exit(10);
  Val(S, N, Code);
  if (Code <> 0) or (N < 1) then
    Exit(10);
  Result := N;
end;

function RemoraTimeoutMs: Integer;
begin
  Result := RemoraTimeoutSeconds * 1000;
end;

function BoundRemoraProcessLine(const Combined: string): string;
var
  i, L: Integer;
  C: Char;
  Line: string;
begin
  Line := Trim(Combined);
  if Line = '' then
    Exit('(sem saída)');
  if Pos(LineEnding, Line) > 0 then
    Line := Copy(Line, 1, Pos(LineEnding, Line) - 1);
  Line := Trim(Line);
  Result := '';
  L := 0;
  for i := 1 to Length(Line) do
  begin
    C := Line[i];
    if (Ord(C) < 32) or (Ord(C) > 126) then
      Continue;
    Result := Result + C;
    Inc(L);
    if L >= 160 then
      Break;
  end;
  if Result = '' then
    Result := '(saída não imprimível)';
  if (Pos('eyJ', Result) > 0) or (Pos('ghp_', Result) > 0) or (Pos('sk-', Result) > 0) then
    Result := '(saída omitida: possível segredo)';
end;

function RemoraUnavailableSummary(const Cause: TRemoraUnavailableCause; ExitCode: Integer;
  const ProcessLine: string): string;
begin
  case Cause of
    racRemoraDirUnsetNoSage:
      Result := 'tier-0 indisponível: KP_SAGE_REMORA_DIR não definido e binário sage ausente no PATH';
    racClojureMissing:
      Result := 'tier-0 indisponível: clojure não encontrado no PATH (KP_SAGE_REMORA_DIR está definido)';
    racLicenseMissing:
      Result := 'tier-0 indisponível: arquivo de licença ausente (defina KP_SAGE_LICENSE_JWT_FILE)';
    racLicenseInvalid:
      Result := 'tier-0 indisponível: licença inválida ou sem grant keen-platypus (kp-license-check)';
    racTimeout:
      Result := 'tier-0 indisponível: KP_SAGE_TIMEOUT=' + IntToStr(RemoraTimeoutSeconds) +
        's excedido aguardando o Remora';
    racProcessExit:
      Result := 'tier-0 indisponível: Remora saiu com rc=' + IntToStr(ExitCode) + ' — ' + ProcessLine;
    racNoDecision:
      Result := 'tier-0 indisponível: Remora respondeu sem decisions[] utilizável';
  else
    Result := 'tier-0 indisponível';
  end;
end;

function PrepareRemoraInvoke(const BinPath: string; out LicPath, RemoraDir, SageExe: string): TRemoraUnavailableCause;
var
  SageBin: string;
begin
  LicPath := '';
  RemoraDir := '';
  SageExe := '';
  LicPath := ResolveRemoraLicensePath;
  if LicPath = '' then
    Exit(racLicenseMissing);
  if not FileExists(LicPath) then
    Exit(racLicenseMissing);
  if not RemoraLicenseGrantValid(BinPath, LicPath) then
    Exit(racLicenseInvalid);
  RemoraDir := RemoraCheckoutDir;
  if RemoraDir <> '' then
  begin
    SageExe := Which('clojure');
    if SageExe = '' then
      Exit(racClojureMissing);
    Exit(racNone);
  end;
  SageBin := Trim(KpGetenv('KP_SAGE_BIN'));
  if SageBin = '' then
    SageBin := 'sage';
  SageExe := Which(SageBin);
  if SageExe = '' then
    Exit(racRemoraDirUnsetNoSage);
  Exit(racNone);
end;

function InvokeRemoraDetailed(const BinPath, RequestBody, Persona: string;
  out Combined: string; out ExitCode: Integer; out Cause: TRemoraUnavailableCause): Boolean;
var
  LicPath, RemoraDir, SageExe: string;
  Args: array of string;
begin
  Combined := '';
  ExitCode := -1;
  Cause := racNone;
  Result := False;
  Cause := PrepareRemoraInvoke(BinPath, LicPath, RemoraDir, SageExe);
  if Cause <> racNone then
    Exit;
  BridgeRemoraServiceLicenseEnv(LicPath);
  if RemoraDir <> '' then
  begin
    Args := ['-M:run', '--persona', Persona];
    Result := RunCaptureExDir(SageExe, Args, RemoraTimeoutMs, RequestBody, RemoraDir, Combined, ExitCode);
    if Result and (ExitCode = 124) then
    begin
      Cause := racTimeout;
      Result := False;
      Exit;
    end;
    if not Result then
    begin
      if ExitCode = 124 then
        Cause := racTimeout
      else
        Cause := racProcessExit;
      Exit;
    end;
    if ExitCode <> 0 then
    begin
      Cause := racProcessExit;
      Result := False;
      Exit;
    end;
    Exit(True);
  end;
  Result := RunCaptureEx(SageExe, [], RemoraTimeoutMs, RequestBody, Combined, ExitCode);
  if Result and (ExitCode = 124) then
  begin
    Cause := racTimeout;
    Result := False;
    Exit;
  end;
  if not Result then
  begin
    if ExitCode = 124 then
      Cause := racTimeout
    else
      Cause := racProcessExit;
    Exit;
  end;
  if ExitCode <> 0 then
  begin
    Cause := racProcessExit;
    Result := False;
    Exit;
  end;
end;

function InvokeRemora(const BinPath, RequestBody, Persona: string;
  out Combined: string; out ExitCode: Integer): Boolean;
var
  Cause: TRemoraUnavailableCause;
begin
  Result := InvokeRemoraDetailed(BinPath, RequestBody, Persona, Combined, ExitCode, Cause);
end;

function ParseRemoraFirstDecision(const SageResp: TJSONObject;
  out Verdict, Reason: string; out RecommendDeepTest: Boolean): Boolean;
var
  DecisionsData: TJSONData;
  FirstDecision: TJSONObject;
  Rec: TJSONData;
begin
  Result := False;
  Verdict := '';
  Reason := '';
  RecommendDeepTest := False;
  if SageResp = nil then
    Exit;
  DecisionsData := SageResp.Find('decisions');
  if not (Assigned(DecisionsData) and (DecisionsData is TJSONArray)
          and (TJSONArray(DecisionsData).Count > 0)) then
    Exit;
  if not (TJSONArray(DecisionsData).Items[0] is TJSONObject) then
    Exit;
  FirstDecision := TJSONObject(TJSONArray(DecisionsData).Items[0]);
  Verdict := JsonStr(FirstDecision, 'verdict');
  Reason := JsonStr(FirstDecision, 'reason');
  Rec := FirstDecision.Find('recommend_deep_test');
  if Assigned(Rec) and (Rec is TJSONBoolean) then
    RecommendDeepTest := Rec.AsBoolean;
  Result := True;
end;

procedure ProbeTier0RemoraPrerequisites(const BinPath: string; var Checks: TKpCheckList);
var
  LicPath, RemoraDir, SageExe, StudioBin, Combined: string;
  Cause: TRemoraUnavailableCause;
  Code: Integer;
begin
  SetLength(Checks, 0);
  RemoraDir := RemoraCheckoutDir;
  if RemoraDir <> '' then
    AppendCheck(Checks, 'ok', 'KP_SAGE_REMORA_DIR', RemoraDir)
  else
    AppendCheck(Checks, 'info', 'KP_SAGE_REMORA_DIR',
      'não definido (defina KP_SAGE_REMORA_DIR apontando ao checkout sage-remora)');
  if Which('clojure') <> '' then
    AppendCheck(Checks, 'ok', 'clojure', 'no PATH')
  else
    AppendCheck(Checks, 'info', 'clojure', 'ausente no PATH (necessário com KP_SAGE_REMORA_DIR)');
  LicPath := ResolveRemoraLicensePath;
  if (LicPath <> '') and FileExists(LicPath) then
    AppendCheck(Checks, 'ok', 'licença JWT', LicPath)
  else
    AppendCheck(Checks, 'info', 'licença JWT',
      'ausente (defina KP_SAGE_LICENSE_JWT_FILE ou license.jwt canônico)');
  if (LicPath <> '') and FileExists(LicPath) and RemoraLicenseGrantValid(BinPath, LicPath) then
    AppendCheck(Checks, 'ok', 'kp-license-check', 'grant keen-platypus válido')
  else if LicPath <> '' then
    AppendCheck(Checks, 'info', 'kp-license-check', 'grant inválido ou kp-license-check indisponível')
  else
    AppendCheck(Checks, 'info', 'kp-license-check', 'não verificado (sem arquivo de licença)');
  StudioBin := Trim(KpGetenv('SAGE_LICENSE_STUDIO_BIN'));
  if StudioBin = '' then
    StudioBin := Which('studio');
  if (StudioBin <> '') and FileExists(StudioBin) then
  begin
    if RunCapture(StudioBin, ['verify', '-h'], 5000, Combined, Code) and (Code = 0) and
      (Pos('-token-file', Combined) > 0) then
      AppendCheck(Checks, 'ok', 'SAGE_LICENSE_STUDIO_BIN', StudioBin + ' (verify -h ok)')
    else
      AppendCheck(Checks, 'info', 'SAGE_LICENSE_STUDIO_BIN',
        StudioBin + ' não responde verify -h com -token-file');
  end
  else
    AppendCheck(Checks, 'info', 'SAGE_LICENSE_STUDIO_BIN',
      'ausente (defina SAGE_LICENSE_STUDIO_BIN para o binário license-studio)');
  Cause := PrepareRemoraInvoke(BinPath, LicPath, RemoraDir, SageExe);
  if Cause = racNone then
    AppendCheck(Checks, 'ok', 'tier-0 pronto', 'Remora pode ser invocado')
  else
    AppendCheck(Checks, 'info', 'tier-0 pronto', RemoraUnavailableSummary(Cause, 0, ''));
end;

end.
