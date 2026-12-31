unit kpphasedstage3coord;

{$mode objfpc}{$H+}

{ 5.45 D5.45-12: claim chains overlap across slots; apply stays ordered by claim index. }

interface

uses
  SysUtils;

type
  TStage3ClaimOrder = array of Integer;

{ Next claim index to start when fewer than Parallel chains are in flight. }
function Stage3PickDispatchClaim(const Done, InFlight: array of Boolean; Parallel: Integer): Integer;

{ Deterministic helper: given the order claim chains finish, the apply order is always 0..N-1. }
function Stage3SimulateOrderedApply(ClaimCount: Integer; const FinishOrder: array of Integer;
  out ApplyOrder: TStage3ClaimOrder): Boolean;

{ Peak in-flight claim chains when each chain runs to completion before the next starts on a slot. }
function Stage3SimulatePeak(ClaimCount, Parallel: Integer): Integer;

implementation

function Stage3PickDispatchClaim(const Done, InFlight: array of Boolean; Parallel: Integer): Integer;
var
  i, Running: Integer;
begin
  Result := -1;
  if Parallel < 1 then
    Parallel := 1;
  Running := 0;
  for i := 0 to High(InFlight) do
    if InFlight[i] then
      Inc(Running);
  if Running >= Parallel then
    Exit;
  for i := 0 to High(Done) do
  begin
    if Done[i] or InFlight[i] then
      Continue;
    Exit(i);
  end;
end;

function Stage3SimulateOrderedApply(ClaimCount: Integer; const FinishOrder: array of Integer;
  out ApplyOrder: TStage3ClaimOrder): Boolean;
var
  Done, Finished: array of Boolean;
  i, j, Pick: Integer;
begin
  Result := False;
  SetLength(ApplyOrder, 0);
  if ClaimCount < 1 then
    Exit(True);
  SetLength(Done, ClaimCount);
  SetLength(Finished, ClaimCount);
  for i := 0 to High(FinishOrder) do
  begin
    j := FinishOrder[i];
    if (j < 0) or (j >= ClaimCount) then
      Exit;
    if Finished[j] then
      Exit;
    Finished[j] := True;
    repeat
      Pick := -1;
      for j := 0 to ClaimCount - 1 do
      begin
        if Done[j] then
          Continue;
        if not Finished[j] then
          Break;
        Pick := j;
        Break;
      end;
      if Pick < 0 then
        Break;
      Done[Pick] := True;
      SetLength(ApplyOrder, Length(ApplyOrder) + 1);
      ApplyOrder[High(ApplyOrder)] := Pick;
    until False;
  end;
  for i := 0 to ClaimCount - 1 do
    if not Done[i] then
      Exit;
  Result := True;
end;

function Stage3SimulatePeak(ClaimCount, Parallel: Integer): Integer;
var
  InFlight, Done: Integer;
  i, Peak: Integer;
begin
  if Parallel < 1 then
    Parallel := 1;
  Peak := 0;
  InFlight := 0;
  Done := 0;
  i := 0;
  while Done < ClaimCount do
  begin
    while (InFlight < Parallel) and (i < ClaimCount) do
    begin
      Inc(InFlight);
      Inc(i);
      if InFlight > Peak then
        Peak := InFlight;
    end;
    Dec(InFlight);
    Inc(Done);
  end;
  Result := Peak;
end;

end.