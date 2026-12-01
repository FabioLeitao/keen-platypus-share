unit kpreviewgrounding;

{$mode objfpc}{$H+}

{ Shared PR review checkout grounding (KP_REVIEW_ROOT, origin/HEAD checks). }

interface

uses
  Classes, SysUtils;

type
  TChangedFile = record
    Status: string;
    Filename: string;
  end;
  TChangedFiles = array of TChangedFile;

function ReviewRoot(const Fallback: string): string;
function ParseChangedFiles(const Changed: string): TChangedFiles;
function ChangedFileRemoved(const F: TChangedFile): Boolean;
function ParseGitHubRepoFromRemote(const Raw: string): string;
function GroundingCheck(const Root, Repo, PR: string; const Files: TChangedFiles;
  out Detail: string): Boolean;

implementation

uses
  kpcommon;

function ReviewRoot(const Fallback: string): string;
var
  E: string;
begin
  E := Trim(KpGetenv('KP_REVIEW_ROOT'));
  if E <> '' then
    Result := ExpandFileName(E)
  else
    Result := Fallback;
end;

function ParseChangedFiles(const Changed: string): TChangedFiles;
var
  SL: TStringList;
  i, P: Integer;
  Line: string;
begin
  SetLength(Result, 0);
  SL := TStringList.Create;
  try
    SL.Text := Changed;
    for i := 0 to SL.Count - 1 do
    begin
      Line := Trim(SL[i]);
      if Line = '' then
        Continue;
      SetLength(Result, Length(Result) + 1);
      P := Pos(#9, Line);
      if P = 0 then
      begin
        Result[High(Result)].Status := '';
        Result[High(Result)].Filename := Line;
      end
      else
      begin
        Result[High(Result)].Status := Trim(Copy(Line, 1, P - 1));
        Result[High(Result)].Filename := Trim(Copy(Line, P + 1, MaxInt));
      end;
    end;
  finally
    SL.Free;
  end;
end;

function ChangedFileRemoved(const F: TChangedFile): Boolean;
var
  S: string;
begin
  S := LowerCase(Trim(F.Status));
  Result := (S = 'removed') or (S = 'd') or (S = 'deleted');
end;

function ParseGitHubRepoFromRemote(const Raw: string): string;
var
  S, Rest, Owner, Repo: string;
  P, i, Slash: Integer;
begin
  Result := '';
  S := Trim(Raw);
  P := Pos('github.com', LowerCase(S));
  if P = 0 then
    Exit;
  Rest := Copy(S, P + Length('github.com'), MaxInt);
  if (Rest <> '') and (Rest[1] = ':') then
  begin
    i := 2;
    while (i <= Length(Rest)) and (Rest[i] in ['0'..'9']) do
      Inc(i);
    if (i > 2) and (i <= Length(Rest)) and (Rest[i] in [':', '/']) then
      Rest := Copy(Rest, i, MaxInt);
  end;
  if (Rest = '') or not (Rest[1] in [':', '/']) then
    Exit;
  Rest := Copy(Rest, 2, MaxInt);
  while (Rest <> '') and (Rest[Length(Rest)] = '/') do
    Delete(Rest, Length(Rest), 1);
  Slash := Pos('/', Rest);
  if Slash < 2 then
    Exit;
  Owner := Copy(Rest, 1, Slash - 1);
  Repo := Copy(Rest, Slash + 1, MaxInt);
  Slash := Pos('/', Repo);
  if Slash > 0 then
    Repo := Copy(Repo, 1, Slash - 1);
  if (Length(Repo) > 4) and SameText(Copy(Repo, Length(Repo) - 3, 4), '.git') then
    Delete(Repo, Length(Repo) - 3, 4);
  if (Owner = '') or (Repo = '') then
    Exit;
  Result := LowerCase(Owner + '/' + Repo);
end;

function GroundingCheck(const Root, Repo, PR: string; const Files: TChangedFiles;
  out Detail: string): Boolean;
var
  Out1, Head, PRHead, Slug, StdErr: string;
  Code, i: Integer;
begin
  Result := False;
  Detail := '';
  if not RunCapture('git', ['-C', Root, 'rev-parse', '--is-inside-work-tree'], 20000, Out1, Code) or
    (Trim(Out1) <> 'true') then
  begin
    Detail := 'checkout_missing: checkout não é um repositório git (use gh pr checkout ou --diff-only)';
    Exit;
  end;
  if not RunCapture('git', ['-C', Root, 'remote', 'get-url', 'origin'], 20000, Out1, Code) then
  begin
    Detail := 'repo_mismatch: git remote get-url origin falhou';
    Exit;
  end;
  Slug := ParseGitHubRepoFromRemote(Out1);
  if Slug = '' then
  begin
    Detail := 'repo_mismatch: origin não reconhecido: ' + Trim(Out1);
    Exit;
  end;
  if Slug <> LowerCase(Trim(Repo)) then
  begin
    Detail := 'repo_mismatch: origin "' + Slug + '" != --repo "' + LowerCase(Trim(Repo)) + '"';
    Exit;
  end;
  for i := 0 to High(Files) do
  begin
    if ChangedFileRemoved(Files[i]) then
      Continue;
    if not FileExists(IncludeTrailingPathDelimiter(Root) + Files[i].Filename) then
    begin
      Detail := 'checkout_missing: arquivo do PR ausente no checkout: ' + Files[i].Filename;
      Exit;
    end;
  end;
  if not RunCapture('git', ['-C', Root, 'rev-parse', 'HEAD'], 20000, Head, Code) then
  begin
    Detail := 'checkout_missing: git rev-parse HEAD falhou';
    Exit;
  end;
  if not RunCaptureStreams('gh', ['pr', 'view', PR, '--repo', Repo, '--json', 'headRefOid', '--jq',
    '.headRefOid'], 60000, PRHead, StdErr, Code) then
  begin
    Detail := 'checkout_missing: gh pr view headRefOid: ' + Trim(StdErr);
    if Trim(StdErr) = '' then
      Detail := Detail + ' ' + Trim(PRHead);
    Exit;
  end;
  if not SameText(Trim(Head), Trim(PRHead)) then
  begin
    Detail := 'ref_mismatch: HEAD local ' + Copy(Trim(Head), 1, 12) + ' != PR head ' +
      Copy(Trim(PRHead), 1, 12) + ' (gh pr checkout ou merge ref)';
    Exit;
  end;
  Result := True;
end;

end.
