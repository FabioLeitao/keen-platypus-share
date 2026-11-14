unit kpzreview;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  ExitReviewFail = 1;

function ParseOllamaListTags(const ListOut: string): TStringList;
function ModelsToStop(Loaded: TStringList; const Keep: string): TStringList;
function CwdHasSkills(const Cwd: string): Boolean;
function RunZeroReview(const Model, Cwd, Prompt, BinPath: string;
  out TextErr: string; out ExitCode: Integer): Boolean;

implementation

uses
  kpcommon, kpharnessinvoke;

function ParseOllamaListTags(const ListOut: string): TStringList;
var
  SL: TStringList;
  i, Sp: Integer;
  Line, Tag: string;
begin
  Result := TStringList.Create;
  Result.CaseSensitive := True;
  SL := TStringList.Create;
  try
    SL.Text := ListOut;
    for i := 1 to SL.Count - 1 do
    begin
      Line := Trim(SL[i]);
      if Line = '' then
        Continue;
      Sp := Pos(' ', Line);
      if Sp = 0 then
        Tag := Line
      else
        Tag := Copy(Line, 1, Sp - 1);
      if Tag <> '' then
        Result.Add(Tag);
    end;
  finally
    SL.Free;
  end;
end;

function ModelsToStop(Loaded: TStringList; const Keep: string): TStringList;
var
  i: Integer;
begin
  Result := TStringList.Create;
  if Loaded = nil then
    Exit;
  for i := 0 to Loaded.Count - 1 do
    if Loaded[i] <> Keep then
      Result.Add(Loaded[i]);
end;

function CwdHasSkills(const Cwd: string): Boolean;
var
  Names, Paths: TStringList;
begin
  Names := TStringList.Create;
  Paths := TStringList.Create;
  try
    CollectSkillDirs(Cwd, Names, Paths);
    Result := Names.Count > 0;
  finally
    Names.Free;
    Paths.Free;
  end;
end;

function RunZeroReview(const Model, Cwd, Prompt, BinPath: string;
  out TextErr: string; out ExitCode: Integer): Boolean;
var
  RealCwd, Session, Provider, Timeout, Bin, Combined, OllamaBin, ZeroBin, TmuxBin, RepoRoot,
    ErrMsg: string;
  Code, i: Integer;
  Tags, Loaded, StopList, SkillNames, SkillPaths: TStringList;
  Found: Boolean;
  SL: TStringList;
begin
  TextErr := '';
  ExitCode := 0;
  Result := True;
  if (Model = '') or (Cwd = '') then
  begin
    TextErr := 'uso: zero-review <model-tag> <cwd> ["prompt"]' + LineEnding;
    ExitCode := ExitReviewFail;
    Exit(False);
  end;
  RealCwd := ExpandTildePath(Cwd);
  if not DirectoryExists(RealCwd) then
  begin
    TextErr := 'zero-review: diretório não existe: ' + RealCwd + LineEnding;
    ExitCode := ExitReviewFail;
    Exit(False);
  end;
  if not RunCaptureWhich('ollama', ['list'], 20000, Combined, Code) then
  begin
    TextErr := 'zero-review: modelo ''' + Model + ''' não está em ''ollama list''. Tags disponíveis:' + LineEnding;
    ExitCode := ExitReviewFail;
    Exit(False);
  end;
  Tags := ParseOllamaListTags(Combined);
  try
    Found := Tags.IndexOf(Model) >= 0;
    if not Found then
    begin
      TextErr := 'zero-review: modelo ''' + Model + ''' não está em ''ollama list''. Tags disponíveis:' + LineEnding;
      for i := 0 to Tags.Count - 1 do
        TextErr := TextErr + '  ' + Tags[i] + LineEnding;
      ExitCode := ExitReviewFail;
      Exit(False);
    end;
  finally
    Tags.Free;
  end;

  Session := KpGetenv('ZERO_REVIEW_SESSION');
  if Session = '' then
    Session := 'zero-review';
  Provider := 'zero-review-' + SanitizeProviderName(Model);
  Timeout := KpGetenv('ZERO_RESPONSE_HEADER_TIMEOUT');
  if Timeout = '' then
    Timeout := '300s';
  if not HarnessExecutable(Bin, ErrMsg, Code) then
  begin
    TextErr := 'zero-review: ' + ErrMsg + LineEnding;
    ExitCode := ExitReviewFail;
    Exit(False);
  end;
  if not RecordHarnessEvidence(Bin, ErrMsg) then
  begin
    TextErr := ErrMsg + LineEnding;
    ExitCode := ExitReviewFail;
    Exit(False);
  end;
  ZeroBin := Bin;
  OllamaBin := Which('ollama');
  TmuxBin := Which('tmux');

  SkillNames := TStringList.Create;
  SkillPaths := TStringList.Create;
  try
    RepoRoot := ResolveRepoRoot(BinPath);
    if EnvTruthy('KP_ZERO_REVIEW_ALLOW_SKILL_INSTALL') then
    begin
      if not PathSameOrUnder(RealCwd, RepoRoot) then
        TextErr := TextErr + 'zero-review: KP_ZERO_REVIEW_ALLOW_SKILL_INSTALL=1 exige cwd dentro do repo KP (' +
          RepoRoot + ') — skills não instalados no zero global' + LineEnding
      else
      begin
        CollectSkillDirs(RepoRoot, SkillNames, SkillPaths);
        if SkillNames.Count > 0 then
        begin
          TextErr := TextErr + 'zero-review: instalando skills de ' + RepoRoot +
            '/skills/ no zero (sem --force; opt-in KP_ZERO_REVIEW_ALLOW_SKILL_INSTALL)...' + LineEnding;
          for i := 0 to SkillNames.Count - 1 do
          begin
            if RunCapture(ZeroBin, ['skills', 'add', SkillPaths[i], '--json'],
              120000, Combined, Code) then
              TextErr := TextErr + '  [ok] ' + SkillNames[i] + LineEnding
            else
              TextErr := TextErr + '  [fail] ' + SkillNames[i] + ' — ' + Combined + LineEnding;
          end;
        end;
      end;
    end
    else if CwdHasSkills(RealCwd) then
      TextErr := TextErr + 'zero-review: skills/ no cwd ignorados (use kp-harness-setup ou ' +
        'KP_ZERO_REVIEW_ALLOW_SKILL_INSTALL=1 com cwd dentro do repo KP)' + LineEnding;
  finally
    SkillNames.Free;
    SkillPaths.Free;
  end;

  TextErr := TextErr + 'zero-review: descarregando outros modelos carregados no Ollama...' + LineEnding;
  RunCapture(OllamaBin, ['ps'], 15000, Combined, Code);
  SL := TStringList.Create;
  Loaded := TStringList.Create;
  try
    SL.Text := Combined;
    for i := 1 to SL.Count - 1 do
      if Trim(SL[i]) <> '' then
        Loaded.Add(Trim(Copy(SL[i], 1, Pos(' ', SL[i] + ' ') - 1)));
    StopList := ModelsToStop(Loaded, Model);
    try
      for i := 0 to StopList.Count - 1 do
      begin
        TextErr := TextErr + '  ollama stop ' + StopList[i] + LineEnding;
        RunCapture(OllamaBin, ['stop', StopList[i]], 30000, Combined, Code);
      end;
    finally
      StopList.Free;
    end;
  finally
    Loaded.Free;
    SL.Free;
  end;

  TextErr := TextErr + 'zero-review: registrando provider ''' + Provider +
    ''' pro modelo ''' + Model + '''...' + LineEnding;
  RunCapture(ZeroBin, ['setup', 'ollama', '--model', Model, '--name', Provider,
    '--verify', '--json'], 120000, Combined, Code);
  TextErr := TextErr + Combined;
  RunCapture(ZeroBin, ['providers', 'use', Provider], 30000, Combined, Code);
  TextErr := TextErr + Combined;

  if TmuxBin = '' then
  begin
    TextErr := TextErr + 'zero-review: tmux não encontrado no PATH' + LineEnding;
    ExitCode := ExitReviewFail;
    Exit(False);
  end;
  if RunCapture(TmuxBin, ['has-session', '-t', Session], 5000, Combined, Code) then
  begin
    TextErr := TextErr + 'zero-review: sessão tmux ''' + Session +
      ''' já existe, matando pra recomeçar limpo...' + LineEnding;
    RunCapture(TmuxBin, ['kill-session', '-t', Session], 5000, Combined, Code);
  end;
  TextErr := TextErr + 'zero-review: abrindo tmux ''' + Session + ''' (cwd=' +
    RealCwd + ', bin=' + Bin + ', timeout=' + Timeout + ')...' + LineEnding;
  if not RunCapture(TmuxBin, ['new-session', '-d', '-s', Session, '-c', RealCwd],
    10000, Combined, Code) then
  begin
    TextErr := TextErr + Combined;
    ExitCode := ExitReviewFail;
    Exit(False);
  end;
  RunCapture(TmuxBin, ['set-option', '-t', Session, 'remain-on-exit', 'on'],
    5000, Combined, Code);
  RunCapture(TmuxBin, ['send-keys', '-t', Session,
    'export ZERO_RESPONSE_HEADER_TIMEOUT=' + Timeout + ' && ' + Bin, 'Enter'],
    5000, Combined, Code);
  Sleep(3000);
  if Prompt <> '' then
  begin
    Sleep(2000);
    RunCapture(TmuxBin, ['send-keys', '-t', Session, Prompt], 5000, Combined, Code);
    Sleep(1000);
    RunCapture(TmuxBin, ['send-keys', '-t', Session, 'Enter'], 5000, Combined, Code);
  end;
  TextErr := TextErr + 'zero-review: pronto. tmux attach -t ' + Session + LineEnding;
end;

end.
