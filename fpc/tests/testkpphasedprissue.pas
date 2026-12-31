unit testkpphasedprissue;

{$mode objfpc}{$H+}

{ keen-platypus#304: --pr N when N is an issue, does not exist, or the repository has no access. The payloads are
  the shapes GitHub answered on 2026-12-30, through the gh stub. }

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPhasedPrIssue = class(TTestCase)
  private
    FPath: string;
    function Note(const Payload: string; out IsIssue: Boolean): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestIssueWithThePrThatClosesIt;
    procedure TestIssueWithoutAPr;
    procedure TestNumberThatDoesNotExist;
    procedure TestRepositoryWithoutAccess;
    procedure TestNoNoteWhenTheQueryDoesNotSay;
  end;

implementation

uses
  kpcommon, kpphasedprissue;

function IssueJson(const Title, Nodes: string): string;
begin
  Result := '{"data":{"repository":{"issueOrPullRequest":{"__typename":"Issue","title":"' + Title +
    '","closedByPullRequestsReferences":{"nodes":[' + Nodes + ']}}}}}';
end;

function PrNode(const Number, Repo: string): string;
begin
  Result := '{"number":' + Number + ',"repository":{"nameWithOwner":"' + Repo + '"}}';
end;

procedure TTestPhasedPrIssue.SetUp;
begin
  FPath := KpGetenv('PATH');
  KpSetEnv('PATH', ExpandFileName('../../tests/fixtures/bin-stubs') + PathSeparator + FPath);
end;

procedure TTestPhasedPrIssue.TearDown;
begin
  KpSetEnv('PATH', FPath);
  KpSetEnv('KP_GH_STUB_GRAPHQL', '');
end;

function TTestPhasedPrIssue.Note(const Payload: string; out IsIssue: Boolean): string;
begin
  KpSetEnv('KP_GH_STUB_GRAPHQL', Payload);
  Result := PrNumberNote('DataBoar/latent-lynx', '11', IsIssue);
end;

procedure TTestPhasedPrIssue.TestIssueWithThePrThatClosesIt;
var
  Is_: Boolean;
begin
  AssertEquals('#11 é uma issue ("feat: busca"), não um PR. PRs que a fecham: #12, Outro/repo#7',
    Note(IssueJson('feat: busca', PrNode('12', 'DataBoar/latent-lynx') + ',' + PrNode('7', 'Outro/repo')), Is_));
  AssertTrue(Is_);
  { the title is text of a third party: one line, no control character }
  AssertEquals(0, Pos(#27, Note(IssueJson('a\u001b[31mb\nkp-review-phased: refused', ''), Is_)));
  AssertEquals(0, Pos(#10, Note(IssueJson('a\u001b[31mb\nkp-review-phased: refused', ''), Is_)));
end;

procedure TTestPhasedPrIssue.TestIssueWithoutAPr;
var
  Is_: Boolean;
begin
  AssertEquals('#11 é uma issue ("roadmap"), não um PR. Nenhum PR ligado a ela a fecha.',
    Note(IssueJson('roadmap', ''), Is_));
  { the title keeps its UTF-8 bytes: a plain GetJSON loses the accents and the dash }
  AssertEquals('#11 é uma issue ("busca (hoje é só índice) — bloqueio"), não um PR. Nenhum PR ligado a ela a fecha.',
    Note(IssueJson('busca (hoje é só índice) — bloqueio', ''), Is_));
  AssertTrue(Is_);
end;

procedure TTestPhasedPrIssue.TestNumberThatDoesNotExist;
var
  Is_: Boolean;
begin
  AssertEquals('#11 não existe em DataBoar/latent-lynx, nem como PR nem como issue.',
    Note('{"data":{"repository":{"issueOrPullRequest":null}},"errors":[{"type":"NOT_FOUND",' +
    '"path":["repository","issueOrPullRequest"],"message":"Could not resolve"}]}', Is_));
  AssertFalse(Is_);
end;

procedure TTestPhasedPrIssue.TestRepositoryWithoutAccess;
var
  Is_: Boolean;
begin
  AssertEquals('o repositório DataBoar/latent-lynx não existe, ou é privado e a conta do gh não tem acesso a ele.',
    Note('{"data":{"repository":null},"errors":[{"type":"NOT_FOUND","path":["repository"],' +
    '"message":"Could not resolve to a Repository"}]}', Is_));
  AssertFalse(Is_);
end;

procedure TTestPhasedPrIssue.TestNoNoteWhenTheQueryDoesNotSay;
const
  Payloads: array[0..5] of string = ('', 'gh auth login', '[]', '{"data":null}',
    '{"data":{"repository":null},"errors":[{"type":"RATE_LIMITED"}]}',
    '{"data":{"repository":{"issueOrPullRequest":{"__typename":"PullRequest"}}}}');
var
  Is_: Boolean;
  i: Integer;
begin
  for i := 0 to High(Payloads) do
  begin
    AssertEquals(Payloads[i], '', Note(Payloads[i], Is_));
    AssertFalse(Payloads[i], Is_);
  end;
end;

initialization
  RegisterTest(TTestPhasedPrIssue);
end.
