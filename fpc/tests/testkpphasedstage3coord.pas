unit testkpphasedstage3coord;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpcunit, testregistry;

type
  TTestPhasedStage3Coord = class(TTestCase)
  published
    procedure TestD54512PickDispatchRespectsParallel;
    procedure TestD54512OrderedApply;
    procedure TestD54512PeakTwoHigh;
  end;

implementation

uses
  kpphasedstage3coord;

procedure TTestPhasedStage3Coord.TestD54512PickDispatchRespectsParallel;
var
  Done, InFlight: array of Boolean;
begin
  SetLength(Done, 4);
  SetLength(InFlight, 4);
  InFlight[0] := True;
  InFlight[1] := True;
  AssertEquals(-1, Stage3PickDispatchClaim(Done, InFlight, 2));
  InFlight[1] := False;
  AssertEquals(1, Stage3PickDispatchClaim(Done, InFlight, 2));
end;

procedure TTestPhasedStage3Coord.TestD54512OrderedApply;
var
  Finish: array of Integer;
  Order: TStage3ClaimOrder;
begin
  SetLength(Finish, 3);
  Finish[0] := 2;
  Finish[1] := 0;
  Finish[2] := 1;
  AssertTrue(Stage3SimulateOrderedApply(3, Finish, Order));
  AssertEquals(3, Length(Order));
  AssertEquals(0, Order[0]);
  AssertEquals(1, Order[1]);
  AssertEquals(2, Order[2]);
end;

procedure TTestPhasedStage3Coord.TestD54512PeakTwoHigh;
begin
  { Overlapping claim chains: peak tracks concurrent starts, capped by P. }
  AssertEquals(4, Stage3SimulatePeak(4, 4));
  AssertEquals(2, Stage3SimulatePeak(4, 2));
end;

initialization

  RegisterTest(TTestPhasedStage3Coord);

end.