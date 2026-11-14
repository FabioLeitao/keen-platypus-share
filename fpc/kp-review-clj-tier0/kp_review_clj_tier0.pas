program kp_review_clj_tier0;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  SysUtils, Classes, fpjson, kpreviewtier0, kpbuildstamp;

var
  Raw: string;
  HS: THandleStream;
  Buf: array[1..65536] of Char;
  N: Integer;
  Input: TReviewTier0Input;
  ResultRec: TReviewTier0Result;
  OutObj: TJSONObject;

begin
  KpHaltIfBuildStampRequested;
  Raw := '';
  HS := THandleStream.Create(StdInputHandle);
  try
    repeat
      N := HS.Read(Buf, SizeOf(Buf));
      if N > 0 then
        Raw := Raw + Copy(Buf, 1, N);
    until N = 0;
  finally
    HS.Free;
  end;

  if Trim(Raw) = '' then
  begin
    WriteLn(StdErr, 'kp-review-clj-tier0: stdin JSON vazio');
    Halt(2);
  end;

  if not ReviewInputFromJson(Raw, Input) then
  begin
    WriteLn(StdErr, 'kp-review-clj-tier0: JSON inválido');
    Halt(2);
  end;

  RunReviewCljTier0(ParamStr(0), Input, ResultRec);

  if ResultRec.StrictBlocked then
  begin
    WriteLn(StdErr, 'kp-review-clj-tier0: KP_REVIEW_CLJ_REQUIRED=1 e tier-0 indisponível');
    Halt(1);
  end;

  OutObj := TJSONObject.Create;
  try
    OutObj.Add('escalate_llm', ResultRec.EscalateLLM);
    OutObj.Add('tier0_source', ResultRec.Tier0Source);
    OutObj.Add('summary', ResultRec.Summary);
    OutObj.Add('report_markdown', FormatReviewTier0Report(ResultRec));
    if ResultRec.RawRemoraJSON <> '' then
      OutObj.Add('remora_raw', ResultRec.RawRemoraJSON)
    else
      OutObj.Add('remora_raw', TJSONNull.Create);
    WriteLn(OutObj.FormatJSON);
  finally
    OutObj.Free;
  end;

  if ResultRec.EscalateLLM then
    Halt(0)
  else
    Halt(0);
end.
