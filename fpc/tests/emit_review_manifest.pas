program emit_review_manifest;

{ Writes the L1 manifest that BuildReviewManifest produces for a scanner text file.
  argv: input.txt output.json [semgrep.json] [scanner.json] [diff] }

uses
  cthreads, Classes, SysUtils, kpreviewtier0;

var
  InRec: TReviewTier0Input;
  SL: TStringList;
begin
  if (ParamCount < 2) or (ParamCount > 5) then
  begin
    WriteLn(StdErr, 'uso: emit_review_manifest input.txt output.json [semgrep.json] [scanner.json] [diff]');
    Halt(2);
  end;
  FillChar(InRec, SizeOf(InRec), 0);
  SL := TStringList.Create;
  try
    SL.LoadFromFile(ParamStr(1));
    InRec.ScannerText := SL.Text;
    if (ParamCount >= 3) and (ParamStr(3) <> '-') then
    begin
      SL.LoadFromFile(ParamStr(3));
      InRec.SemgrepJson := SL.Text;
    end;
    if ParamCount >= 4 then
    begin
      if ParamStr(4) <> '-' then
      begin
        SL.LoadFromFile(ParamStr(4));
        InRec.ScannerJson := SL.Text;
      end;
    end;
    if ParamCount = 5 then
    begin
      SL.LoadFromFile(ParamStr(5));
      InRec.DiffText := SL.Text;
    end;
  finally
    SL.Free;
  end;
  SL := TStringList.Create;
  try
    SL.Text := BuildReviewManifest(InRec);
    SL.SaveToFile(ParamStr(2));
  finally
    SL.Free;
  end;
end.
