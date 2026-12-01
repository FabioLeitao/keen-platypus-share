unit kptestphasedsrc;

{$mode objfpc}{$H+}

{ The source of the phased review, for the tests that read it by path (task 5.29, the exception Q2 of
  docs/desenho/5.29.md extended by the project manager on 2026-11-25): kpreviewphased.pas followed by every
  kpphased*.pas of the same directory, in name order. Only the set of files read changes; the patterns and the
  assertions of those tests stay as they were. }

interface

{ The text of kpreviewphased.pas and of every kpphased*.pas in CommonDir, concatenated. }
function LoadPhasedSources(const CommonDir: string): string;

implementation

uses
  Classes, SysUtils;

function LoadPhasedSources(const CommonDir: string): string;
var
  Dir: string;
  Names, SL: TStringList;
  SR: TSearchRec;
  i: Integer;
begin
  Dir := IncludeTrailingPathDelimiter(CommonDir);
  Names := TStringList.Create;
  SL := TStringList.Create;
  try
    if FindFirst(Dir + 'kpphased*.pas', faAnyFile, SR) = 0 then
    try
      repeat
        Names.Add(SR.Name);
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
    Names.Sort;
    Names.Insert(0, 'kpreviewphased.pas');
    Result := '';
    for i := 0 to Names.Count - 1 do
    begin
      SL.LoadFromFile(Dir + Names[i]);
      Result := Result + SL.Text;
    end;
  finally
    SL.Free;
    Names.Free;
  end;
end;

end.
