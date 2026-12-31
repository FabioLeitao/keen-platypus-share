unit kpphasedprissue;

{$mode objfpc}{$H+}

{ keen-platypus#304: --pr N when N is an issue. pulls/N/files answers 404 for an issue, for a number that does not
  exist and for a repository without access; one read-only query tells them apart. }

interface

{ what the number is, one line without the line end; '' when the query does not say (then the caller keeps the
  error of gh alone). IsIssue: the number is an issue, so the note replaces that error }
function PrNumberNote(const Repo, PR: string; out IsIssue: Boolean): string;

implementation

uses
  SysUtils, fpjson, kpcommon, kpjsonutf8, kpphasedclaims;

const
  Query = 'query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){' +
    'issueOrPullRequest(number:$number){__typename ... on Issue{title ' +
    'closedByPullRequestsReferences(first:10,includeClosedPrs:true){nodes{number repository{nameWithOwner}}}}}}}';

{ the PRs linked as closing the issue: #12, or owner/repo#12 when the PR is in another repository }
function ClosingPrs(Issue: TJSONObject; const Repo: string): string;
var
  Nodes, N, R: TJSONData;
  i: Integer;
  Name: string;
begin
  Result := '';
  Nodes := Issue.FindPath('closedByPullRequestsReferences.nodes');
  if not (Nodes is TJSONArray) then
    Exit;
  for i := 0 to Nodes.Count - 1 do
  begin
    N := Nodes.Items[i].FindPath('number');
    R := Nodes.Items[i].FindPath('repository.nameWithOwner');
    if not (N is TJSONNumber) or not (R is TJSONString) then
      Continue;
    Name := SanitizeOneLine(KpJsonValueUtf8(R), 200);
    if SameText(Name, Repo) then
      Name := '';
    if Result <> '' then
      Result := Result + ', ';
    Result := Result + Name + '#' + IntToStr(N.AsInt64);
  end;
end;

{ GitHub answers NOT_FOUND both for a missing repository and for a private one without access }
function NotFoundAt(Root: TJSONData): Boolean;
var
  Kind: TJSONData;
begin
  Kind := Root.FindPath('errors[0].type');
  Result := (Kind is TJSONString) and ((Kind.AsString = 'NOT_FOUND') or (Kind.AsString = 'FORBIDDEN'));
end;

function NoteOf(Root: TJSONData; const Repo, PR: string; out IsIssue: Boolean): string;
var
  RepoNode, Item, Kind, Title: TJSONData;
  Prs: string;
begin
  Result := '';
  IsIssue := False;
  RepoNode := Root.FindPath('data.repository');
  if RepoNode is TJSONNull then
  begin
    if NotFoundAt(Root) then
      Result := 'o repositório ' + Repo + ' não existe, ou é privado e a conta do gh não tem acesso a ele.';
    Exit;
  end;
  if not (RepoNode is TJSONObject) then
    Exit;
  Item := TJSONObject(RepoNode).Find('issueOrPullRequest');
  if (Item is TJSONNull) and NotFoundAt(Root) then
    Exit('#' + PR + ' não existe em ' + Repo + ', nem como PR nem como issue.');
  if not (Item is TJSONObject) then
    Exit;
  Kind := TJSONObject(Item).Find('__typename');
  Title := TJSONObject(Item).Find('title');
  if not (Kind is TJSONString) or (Kind.AsString <> 'Issue') or not (Title is TJSONString) then
    Exit;
  IsIssue := True;
  Result := '#' + PR + ' é uma issue ("' + SanitizeOneLine(KpJsonValueUtf8(Title), 200) + '"), não um PR. ';
  Prs := ClosingPrs(TJSONObject(Item), Repo);
  if Prs <> '' then
    Result := Result + 'PRs que a fecham: ' + Prs
  else
    Result := Result + 'Nenhum PR ligado a ela a fecha.';
end;

function PrNumberNote(const Repo, PR: string; out IsIssue: Boolean): string;
var
  Slash, Code: Integer;
  OutS, ErrS: string;
  Root: TJSONData;
begin
  Result := '';
  IsIssue := False;
  Slash := Pos('/', Repo);
  { gh exits 1 when the answer has errors, with the JSON on stdout: the JSON decides, not the exit code }
  RunCaptureStreams('gh', ['api', 'graphql', '-f', 'query=' + Query, '-f', 'owner=' + Copy(Repo, 1, Slash - 1),
    '-f', 'name=' + Copy(Repo, Slash + 1, MaxInt), '-F', 'number=' + PR], 60000, OutS, ErrS, Code);
  try
    Root := KpJsonParseUtf8(OutS);
  except
    on E: Exception do
      Exit;
  end;
  if Root = nil then
    Exit;
  try
    Result := NoteOf(Root, Repo, PR, IsIssue);
  finally
    Root.Free;
  end;
end;

end.
