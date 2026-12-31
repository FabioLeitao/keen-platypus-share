unit kpphasedprobe;

{$mode objfpc}{$H+}

{ 5.45 D5.45-20 (contract 13, revisão de 03/dez): the tier-1 probe of the pool, on exec channel P, overlapping
  the first stage-2 wave when P > 1; marked on its own ladder (TLadderContext.IsProbe). }

interface

uses
  Classes, SysUtils, kpharnessacp, kpphasedclaims, kpphasedprofiles, kpphasedcall, kpphasedladder, kpphasedladderasync;

const
  PhasedProbePromptText = 'Responda só com a palavra OK.';

type
  TParallelProbe = record
    Active, Done: Boolean;
    Ladder: TLadderAsync;
  end;

procedure ParallelProbeInit(out P: TParallelProbe);
procedure ParallelProbeStart(var P: TParallelProbe; const ProbeNames: TStrArr; const Profiles: TProfileList;
  Acp: TAcpHelper; AllowExternal: Boolean; const RootDir, Prompt, Model, SessPrefix: string; TimeoutS, MaxTurns: Integer;
  var SessSeq: Integer; Log: TStringList);
function ParallelProbeTick(var P: TParallelProbe; var SessSeq: Integer): Boolean;
procedure ParallelProbeCancel(var P: TParallelProbe);

implementation

uses
  kpphasedrunstate, kpphasedladderstep;

procedure ParallelProbeInit(out P: TParallelProbe);
begin
  P.Active := False;
  P.Done := False;
  LadderAsyncInit(P.Ladder);
end;

procedure ParallelProbeStart(var P: TParallelProbe; const ProbeNames: TStrArr; const Profiles: TProfileList;
  Acp: TAcpHelper; AllowExternal: Boolean; const RootDir, Prompt, Model, SessPrefix: string; TimeoutS, MaxTurns: Integer;
  var SessSeq: Integer; Log: TStringList);
begin
  { the pool probe runs on the exec channel P; with P = 1 there is no pool and the probe runs in series }
  if GPhasedParallel <= 1 then
    raise Exception.Create('ParallelProbeStart: a sonda da pool exige P >= 2 (com P = 1 ela roda em série)');
  ParallelProbeCancel(P);
  if Length(ProbeNames) = 0 then
    Exit;
  P.Active := True;
  P.Done := False;
  try
    { contract 13 (revisão de 03/dez): the probe is marked on its own ladder (IsProbe), never by a process
      global, and holds channel P; GCallsOn stays the switch of the run }
    LadderAsyncStart(P.Ladder, 0, GPhasedParallel, 'sonda', ProbeNames, Profiles, Acp, AllowExternal, RootDir, Prompt,
      Model, '', '', 'new', '', '', SessPrefix, TimeoutS, MaxTurns, Log, lakAny, SessSeq, True);
  except
    ParallelProbeCancel(P);
    raise;
  end;
end;

function ParallelProbeTick(var P: TParallelProbe; var SessSeq: Integer): Boolean;
var
  Res: TCallResult;
begin
  Result := P.Done;
  if not P.Active then
    Exit;
  { one tick per turn of the coordinator, never a loop and never a wait on the probe child (contract 13) }
  if not P.Ladder.Done then
    LadderAsyncTick(P.Ladder, SessSeq);
  if P.Ladder.Done then
  begin
    Res := P.Ladder.Res;
    { the result and the time come from the probe's own ladder, never from GLastCallMade, which a lot may set }
    if P.Ladder.Succeeded then
      GProbe.Result := 'ok'
    else if P.Ladder.Attempted > 0 then
    begin
      GProbe.Result := 'failed';
      GProbe.Cls := Res.Failure;
    end
    else
      GProbe.Result := 'skipped';
    if P.Ladder.Attempted > 0 then
      GProbe.Secs := Res.Secs;
    ParallelProbeCancel(P);
    Result := True;
  end;
end;

procedure ParallelProbeCancel(var P: TParallelProbe);
begin
  if P.Active then
  begin
    LadderAsyncCancel(P.Ladder);
    P.Active := False;
    P.Done := True;
  end;
end;

end.