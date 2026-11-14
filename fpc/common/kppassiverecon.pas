unit kppassiverecon;

{$mode objfpc}{$H+}

{ kp-passive-recon — tshark Nível 2 (#77 / #167). Direct wrapper, never zero.
  Capture format is tshark -T fields (not -T json): fpjson rejects duplicate
  keys and tshark JSON repeats ip.addr on loopback. }

interface

uses
  Classes, SysUtils;

const
  ExitPassiveFail = 1;
  ExitPassiveUsage = 2;
  DefaultPassiveTimeoutMs = 60000;

type
  TPassiveOptions = record
    Iface: string;
    Count: Integer; { 0 = no -c }
    Help: Boolean;
    UsageError: Boolean;
    Unknown: string;
  end;

function IsCaptureIfaceSafe(const Iface: string): Boolean;
function ParsePassiveArgs(const Args: array of string): TPassiveOptions;
procedure FillTsharkArgv(const Iface: string; Count: Integer; Args: TStrings);
function ZeroPacketsCaptured(const Combined: string): Boolean;
function CountFieldRows(const Combined: string): Integer;
function RunPassiveRecon(const Opt: TPassiveOptions;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;

implementation

uses
  kpcommon;

const
  UsageLine = 'uso: kp-passive-recon <iface> [count]';
  HostHint =
    'Pré-requisito de captura no host (não no harness/zero): grupo wireshark ' +
    'e/ou setcap cap_net_raw,cap_net_admin=eip no dumpcap. Ver TROUBLESHOOTING.md ' +
    '(kp-passive-recon) e SETUP.md §12.';

function IsCaptureIfaceSafe(const Iface: string): Boolean;
var
  i: Integer;
  C: Char;
begin
  if Iface = '' then
    Exit(False);
  if Length(Iface) > 64 then
    Exit(False);
  for i := 1 to Length(Iface) do
  begin
    C := Iface[i];
    if not (C in ['a'..'z', 'A'..'Z', '0'..'9', '.', '_', '-', ':']) then
      Exit(False);
  end;
  Result := True;
end;

function ParsePassiveArgs(const Args: array of string): TPassiveOptions;
var
  i: Integer;
  N: Integer;
begin
  Result.Iface := '';
  Result.Count := 0;
  Result.Help := False;
  Result.UsageError := False;
  Result.Unknown := '';
  i := 0;
  while i <= High(Args) do
  begin
    if (Args[i] = '-h') or (Args[i] = '--help') then
    begin
      Result.Help := True;
      Exit;
    end
    else if (Length(Args[i]) > 0) and (Args[i][1] = '-') then
    begin
      Result.UsageError := True;
      Result.Unknown := Args[i];
      Exit;
    end
    else if Result.Iface = '' then
      Result.Iface := Args[i]
    else if Result.Count = 0 then
    begin
      Val(Args[i], Result.Count, N);
      if (N <> 0) or (Result.Count < 1) then
      begin
        Result.UsageError := True;
        Result.Unknown := Args[i];
        Exit;
      end;
    end
    else
    begin
      Result.UsageError := True;
      Result.Unknown := Args[i];
      Exit;
    end;
    Inc(i);
  end;
  if (not Result.Help) and (Result.Iface = '') then
    Result.UsageError := True;
end;

procedure FillTsharkArgv(const Iface: string; Count: Integer; Args: TStrings);
begin
  Args.Clear;
  Args.Add('-i');
  Args.Add(Iface);
  if Count > 0 then
  begin
    Args.Add('-c');
    Args.Add(IntToStr(Count));
  end;
  Args.Add('-T');
  Args.Add('fields');
  Args.Add('-e');
  Args.Add('frame.number');
  Args.Add('-e');
  Args.Add('frame.protocols');
  Args.Add('-e');
  Args.Add('ip.src');
  Args.Add('-e');
  Args.Add('ip.dst');
end;

function ZeroPacketsCaptured(const Combined: string): Boolean;
begin
  Result := Pos('0 packets captured', LowerCase(Combined)) > 0;
end;

function CountFieldRows(const Combined: string): Integer;
var
  SL: TStringList;
  i: Integer;
  Line: string;
begin
  Result := 0;
  SL := TStringList.Create;
  try
    SL.Text := Combined;
    for i := 0 to SL.Count - 1 do
    begin
      Line := Trim(SL[i]);
      if Line = '' then
        Continue;
      if (Line[1] in ['0'..'9']) and (Pos(#9, Line) > 0) then
        Inc(Result);
    end;
  finally
    SL.Free;
  end;
end;

function TsharkName: string;
begin
  Result := Trim(KpGetenv('KP_TSHARK_BIN'));
  if Result = '' then
    Result := 'tshark';
end;

function PassiveTimeoutMs: Integer;
var
  S: string;
  N, Code: Integer;
begin
  S := Trim(KpGetenv('KP_PASSIVE_RECON_TIMEOUT_MS'));
  if S = '' then
    Exit(DefaultPassiveTimeoutMs);
  Val(S, N, Code);
  if (Code <> 0) or (N < 1) then
    Exit(DefaultPassiveTimeoutMs);
  Result := N;
end;

function RunPassiveRecon(const Opt: TPassiveOptions;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  Args: TStringList;
  Argv: array of string;
  i: Integer;
  Combined: string;
  Code: Integer;
  Exe: string;
  Rows: Integer;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  if Opt.Help then
  begin
    TextOut := UsageLine + LineEnding +
      '  captura passiva via tshark -T fields (nunca -T json; nunca via zero).' +
      LineEnding + HostHint + LineEnding;
    Exit;
  end;
  if Opt.UsageError then
  begin
    if Opt.Unknown <> '' then
      TextErr := 'kp-passive-recon: argumento inválido: ' + Opt.Unknown + LineEnding;
    TextErr := TextErr + UsageLine + LineEnding;
    ExitCode := ExitPassiveUsage;
    Exit(False);
  end;
  if not IsCaptureIfaceSafe(Opt.Iface) then
  begin
    TextErr := 'kp-passive-recon: iface inválida (argv direto; sem metacaractere de shell): ' +
      Opt.Iface + LineEnding + UsageLine + LineEnding;
    ExitCode := ExitPassiveUsage;
    Exit(False);
  end;

  Exe := Which(TsharkName);
  if Exe = '' then
  begin
    TextErr := 'kp-passive-recon: tshark não encontrado no PATH.' + LineEnding +
      HostHint + LineEnding;
    ExitCode := ExitPassiveFail;
    Exit(False);
  end;

  Args := TStringList.Create;
  try
    FillTsharkArgv(Opt.Iface, Opt.Count, Args);
    { Never -T json — duplicate ip.addr keys break JSON parsers (measured #167). }
    if Args.IndexOf('json') >= 0 then
    begin
      TextErr := 'kp-passive-recon: recusa interna -T json' + LineEnding;
      ExitCode := ExitPassiveFail;
      Exit(False);
    end;
    SetLength(Argv, Args.Count);
    for i := 0 to Args.Count - 1 do
      Argv[i] := Args[i];
  finally
    Args.Free;
  end;

  if not RunCapture(Exe, Argv, PassiveTimeoutMs, Combined, Code) then
  begin
    if Combined = 'timeout' then
      TextErr := 'kp-passive-recon: timeout da captura tshark.' + LineEnding +
        HostHint + LineEnding
    else if Combined <> '' then
      TextErr := Combined + LineEnding + HostHint + LineEnding
    else
      TextErr := 'kp-passive-recon: falha ao executar tshark (exit ' +
        IntToStr(Code) + ').' + LineEnding + HostHint + LineEnding;
    ExitCode := ExitPassiveFail;
    Exit(False);
  end;

  if ZeroPacketsCaptured(Combined) then
  begin
    TextErr := Combined + LineEnding +
      'kp-passive-recon: 0 packets captured — falha ruidosa, não silêncio.' + LineEnding +
      HostHint + LineEnding;
    ExitCode := ExitPassiveFail;
    Exit(False);
  end;

  Rows := CountFieldRows(Combined);
  if Rows < 1 then
  begin
    TextErr := Combined + LineEnding +
      'kp-passive-recon: nenhuma linha -T fields — 0 packets captured ou dumpcap sem CAP_NET_RAW.' +
      LineEnding + HostHint + LineEnding;
    ExitCode := ExitPassiveFail;
    Exit(False);
  end;

  TextOut := Combined;
  if (Length(TextOut) > 0) and (TextOut[Length(TextOut)] <> #10) then
    TextOut := TextOut + LineEnding;
  Result := True;
  ExitCode := 0;
end;

end.
