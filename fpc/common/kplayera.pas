unit kplayera;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types;

const
  ExitLayerAFail = 1;
  ExitLayerAUsage = 2;
  ExitLayerABadJson = 3;
  ExitLayerAShape = 4;
  ExitLayerAInference = 5;

type
  TLayerAOptions = record
    FromLayerC: string;
    Target: string;
    Model: string;
    DryRun: Boolean;
    Help: Boolean;
    UsageError: Boolean;
    Unknown: string;
  end;

function ParseLayerAArgs(const Args: array of string): TLayerAOptions;
function ShapeOK(const S: string): Boolean;
procedure SplitOpaqueArgv(const Raw: string; Dest: TStrings);
function RunLayerAFromJson(const JsonText, Target, Model: string; DryRun: Boolean;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
function RunLayerA(const Opt: TLayerAOptions; out TextOut, TextErr: string;
  out ExitCode: Integer): Boolean;

implementation

uses
  fpjson, jsonparser, kpharnessinvoke, kpcommon, kpinference, kpsecuretemp;

const
  LayerAHarnessExtraArgsEnv = 'KP_LAYER_A_HARNESS_EXTRA_ARGS';
  PromptHead =
    'Stage 4.5 Layer A (ADR-0006). Load and follow the real security-recon skill plus AGENTS.md through the harness skill loader — do not wait for a pasted Hard-rules excerpt.' +
    LineEnding + LineEnding +
    'Configuration for this validation pass: think:false.' + LineEnding + LineEnding +
    'This finding was flagged by Layer C (mechanical checklist, zero LLM, no verdict) with reason codes: ';
  PromptMidHost = LineEnding + 'Authorized host (if known): ';
  PromptMidJson = LineEnding + LineEnding + 'Finding record (JSON, Layer C output for this item):' + LineEnding;
  PromptTail = LineEnding + LineEnding +
    'Loose output format: a short paragraph is enough. Do not emit a rigid schema. After you answer, a mechanical wrapper only checks that a non-empty verdict-shaped reply exists.' +
    LineEnding + LineEnding +
    'Anti-confirmation-bias (required): what evidence in the cited lines would make this a false positive? Answer from those lines only. Do not invent access, exploit, or mitigation claims.' +
    LineEnding;

function ParseLayerAArgs(const Args: array of string): TLayerAOptions;
var
  i: Integer;
begin
  Result.FromLayerC := '';
  Result.Target := '';
  Result.Model := KpGetenv('KP_LAYER_A_MODEL');
  Result.DryRun := False;
  Result.Help := False;
  Result.UsageError := False;
  Result.Unknown := '';
  i := 0;
  while i <= High(Args) do
  begin
    if Args[i] = '--from-layer-c' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.Unknown := '--from-layer-c';
        Exit;
      end;
      Inc(i);
      Result.FromLayerC := Args[i];
    end
    else if Args[i] = '--target' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.Unknown := '--target';
        Exit;
      end;
      Inc(i);
      Result.Target := Args[i];
    end
    else if Args[i] = '--model' then
    begin
      if i + 1 > High(Args) then
      begin
        Result.UsageError := True;
        Result.Unknown := '--model';
        Exit;
      end;
      Inc(i);
      Result.Model := Args[i];
    end
    else if Args[i] = '--dry-run' then
      Result.DryRun := True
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

procedure SplitOpaqueArgv(const Raw: string; Dest: TStrings);
var
  i, Start: Integer;
begin
  Dest.Clear;
  i := 1;
  while i <= Length(Raw) do
  begin
    while (i <= Length(Raw)) and (Raw[i] in [#9, #10, #13, #32]) do
      Inc(i);
    if i > Length(Raw) then
      Break;
    Start := i;
    while (i <= Length(Raw)) and not (Raw[i] in [#9, #10, #13, #32]) do
      Inc(i);
    Dest.Add(Copy(Raw, Start, i - Start));
  end;
end;

procedure AppendLayerAExtraArgs(var Extra: TStringArray);
var
  SL: TStringList;
  n, i: Integer;
begin
  SL := TStringList.Create;
  try
    SplitOpaqueArgv(KpGetenv(LayerAHarnessExtraArgsEnv), SL);
    if SL.Count = 0 then
      Exit;
    n := Length(Extra);
    SetLength(Extra, n + SL.Count);
    for i := 0 to SL.Count - 1 do
      Extra[n + i] := SL[i];
  finally
    SL.Free;
  end;
end;

function ShapeOK(const S: string): Boolean;
var
  i, N: Integer;
begin
  N := 0;
  for i := 1 to Length(S) do
    if not (S[i] in [#9, #10, #13, #32]) then
      Inc(N);
  Result := N >= 20;
end;

function JoinCodes(Arr: TJSONArray): string;
var
  i: Integer;
begin
  Result := '';
  if Arr = nil then
    Exit;
  for i := 0 to Arr.Count - 1 do
  begin
    if i > 0 then
      Result := Result + ',';
    Result := Result + Arr.Items[i].AsString;
  end;
end;

function RunLayerAFromJson(const JsonText, Target, Model: string; DryRun: Boolean;
  out TextOut, TextErr: string; out ExitCode: Integer): Boolean;
var
  Data: TJSONData;
  Root, Item: TJSONObject;
  Findings, Codes: TJSONArray;
  i: Integer;
  Host, Fid, CodeList, ItemJson, Prompt, PromptPath, WorkDir, Answer, DirErr: string;
  Extra: TStringArray;
  Combined: string;
  HCode, ei: Integer;
  ShapeFail: Boolean;
  SL: TStringList;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  Data := nil;
  try
    Data := GetJSON(JsonText);
  except
    on E: Exception do
    begin
      TextErr := 'kp-layer-a: JSON inválido: ' + E.Message + LineEnding;
      ExitCode := ExitLayerABadJson;
      Exit(False);
    end;
  end;
  try
    if not (Data is TJSONObject) then
    begin
      TextErr := 'kp-layer-a: JSON inválido: raiz não é objeto' + LineEnding;
      ExitCode := ExitLayerABadJson;
      Exit(False);
    end;
    Root := TJSONObject(Data);
    Findings := Root.Find('findings') as TJSONArray;
    Host := Trim(Target);
    if Host = '' then
      Host := Root.Get('target', '');

    if Findings = nil then
    begin
      TextOut := 'kp-layer-a: nenhum finding flagado pelo Layer C — harness não invocado.' + LineEnding;
      Exit;
    end;

    if not MakePrivateTempDir('kp-layer-a', WorkDir, DirErr) then
    begin
      TextErr := TextErr + 'kp-layer-a: private temp dir: ' + DirErr + LineEnding;
      ExitCode := ExitLayerAFail;
      Exit(False);
    end;
    ShapeFail := False;
    try
      for i := 0 to Findings.Count - 1 do
      begin
        if not (Findings.Items[i] is TJSONObject) then
          Continue;
        Item := TJSONObject(Findings.Items[i]);
        if Item.Get('status', '') <> 'flag' then
          Continue;
        ItemJson := Item.AsJSON;
        Fid := Item.Get('finding_id', '');
        Codes := Item.Find('reason_codes') as TJSONArray;
        CodeList := JoinCodes(Codes);
        if Fid = '' then
          Fid := '#' + IntToStr(i);
        Prompt := PromptHead + CodeList + PromptMidHost + Host + PromptMidJson + ItemJson + PromptTail;
        PromptPath := IncludeTrailingPathDelimiter(WorkDir) + 'prompt-' + IntToStr(i) + '.txt';
        SL := TStringList.Create;
        try
          SL.Text := Prompt;
          SL.SaveToFile(PromptPath);
        finally
          SL.Free;
        end;
        TextErr := TextErr + Format('=== kp-layer-a: finding %s reasons=%s ===', [Fid, CodeList]) + LineEnding;
        if Model <> '' then
        begin
          SetLength(Extra, 4);
          Extra[0] := '-f';
          Extra[1] := PromptPath;
          Extra[2] := '-m';
          Extra[3] := Model;
        end
        else
        begin
          SetLength(Extra, 2);
          Extra[0] := '-f';
          Extra[1] := PromptPath;
        end;
        AppendLayerAExtraArgs(Extra);
        if DryRun then
        begin
          TextOut := TextOut + Format('kp-layer-a: dry-run harness %s %s',
            [HarnessCmd, HarnessSubcommand]);
          for ei := 0 to High(Extra) do
            TextOut := TextOut + ' ' + Extra[ei];
          TextOut := TextOut + LineEnding;
          Continue;
        end;
        if not InvokeHarness(Extra, Combined, HCode) then
        begin
          TextErr := TextErr + Format('kp-layer-a: harness saiu %d para %s', [HCode, Fid]) + LineEnding +
            Combined + LineEnding;
          ExitCode := ExitLayerAFail;
          Exit(False);
        end;
        Answer := Combined;
        TextOut := TextOut + Answer;
        if (Answer <> '') and (Answer[Length(Answer)] <> #10) then
          TextOut := TextOut + LineEnding;
        if not ShapeOK(Answer) then
        begin
          TextErr := TextErr + 'kp-layer-a: SHAPE_FAIL — resposta vazia ou curta demais (formato solto, mas precisa existir um parecer).' + LineEnding;
          ShapeFail := True;
        end;
      end;
      if (TextOut = '') and (not ShapeFail) then
      begin
        TextOut := 'kp-layer-a: nenhum finding flagado pelo Layer C — harness não invocado.' + LineEnding;
        Exit;
      end;
      if ShapeFail then
      begin
        ExitCode := ExitLayerAShape;
        Exit(False);
      end;
    finally
      RemovePrivateTempDir(WorkDir);
    end;
  finally
    Data.Free;
  end;
end;

function RunLayerA(const Opt: TLayerAOptions; out TextOut, TextErr: string;
  out ExitCode: Integer): Boolean;
var
  SL: TStringList;
  JsonText, InfReason, InfWarn: string;
  Inf: TJSONObject;
begin
  TextOut := '';
  TextErr := '';
  ExitCode := 0;
  Result := True;
  if Opt.Help then
  begin
    TextOut := 'uso: kp-layer-a --from-layer-c <layer-c.json> [--target HOST] [--model NAME] [--dry-run]' +
      LineEnding + 'env: KP_LAYER_A_HARNESS_EXTRA_ARGS (argv extra opaco, separado por espaço)' + LineEnding;
    Exit;
  end;
  if Opt.UsageError then
  begin
    TextErr := 'kp-layer-a: opção desconhecida: ' + Opt.Unknown + LineEnding +
      'uso: kp-layer-a --from-layer-c <layer-c.json> [--target HOST] [--model NAME] [--dry-run]' + LineEnding;
    ExitCode := ExitLayerAUsage;
    Exit(False);
  end;
  if (Opt.FromLayerC = '') or (not FileExists(Opt.FromLayerC)) then
  begin
    TextErr := 'kp-layer-a: --from-layer-c exige um JSON legível do kp-layer-c' + LineEnding +
      'uso: kp-layer-a --from-layer-c <layer-c.json> [--target HOST] [--model NAME] [--dry-run]' + LineEnding;
    ExitCode := ExitLayerAUsage;
    Exit(False);
  end;
  Inf := ProbeInference;
  try
    if InferencePreflightBlock(Inf, InfReason, InfWarn) then
    begin
      TextErr := 'kp-layer-a: inference substrate unreachable: ' + InfReason + LineEnding;
      ExitCode := ExitLayerAInference;
      Exit(False);
    end;
    if InfWarn <> '' then
      TextErr := 'kp-layer-a: ' + InfWarn + LineEnding;
  finally
    Inf.Free;
  end;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(Opt.FromLayerC);
    JsonText := SL.Text;
  finally
    SL.Free;
  end;
  Result := RunLayerAFromJson(JsonText, Opt.Target, Opt.Model, Opt.DryRun, TextOut, TextErr, ExitCode);
  if InfWarn <> '' then
    TextErr := 'kp-layer-a: ' + InfWarn + LineEnding + TextErr;
end;

end.
