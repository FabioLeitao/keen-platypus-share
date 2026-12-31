unit kpphasedrunstatus;

{$mode objfpc}{$H+}

{ 5.45 (docs/desenho/5.45.md, contract 12 and D5.45-33): the top-level status of a phased run, as a pure
  function of the counters of stage 2 and 3. A file of stage 2 left out of the answer of its batch
  (Stage2Omitted) never leaves the status ok; it is not a failed call, so FailCalls, the tier line, the
  breaker and calls[] do not see it. The 'failed' result is mapped by the caller through Stage1RunStatus
  (5.36), which reads the state of stage 1 and so stays out of this unit. }

interface

{ external_not_authorized | failed | partial | nothing_reviewed | ok, in this order }
function PhasedRunStatus(OkCalls, FailCalls, ConsentDenied, Stage2Omitted: Integer): string;

implementation

function PhasedRunStatus(OkCalls, FailCalls, ConsentDenied, Stage2Omitted: Integer): string;
begin
  if (OkCalls = 0) and (FailCalls > 0) and (ConsentDenied = FailCalls) then
    Result := 'external_not_authorized'
  else if (OkCalls = 0) and (FailCalls > 0) then
    Result := 'failed'
  else if (FailCalls > 0) or (Stage2Omitted > 0) then
    Result := 'partial'
  else if OkCalls = 0 then
    Result := 'nothing_reviewed'
  else
    Result := 'ok';
end;

end.
