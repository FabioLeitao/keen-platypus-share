unit testkpinference;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, fpjson, fpcunit, testregistry, kpinference, kpcommon;

type
  TTestInference = class(TTestCase)
  published
    procedure TestLocalProbeHosts;
    procedure TestNonLocalHostNotProbed;
  end;

implementation

procedure TTestInference.TestLocalProbeHosts;
begin
  AssertTrue(IsLocalInferenceProbeHost('127.0.0.1'));
  AssertTrue(IsLocalInferenceProbeHost('10.0.0.5'));
  AssertTrue(IsLocalInferenceProbeHost('192.168.1.2'));
  AssertTrue(IsLocalInferenceProbeHost('172.16.0.1'));
  AssertTrue(IsLocalInferenceProbeHost('localhost'));
  AssertTrue(IsLocalInferenceProbeHost('ollama.local'));
  AssertTrue(IsLocalInferenceProbeHost('::1'));
  AssertFalse(IsLocalInferenceProbeHost('example.invalid'));
  AssertFalse(IsLocalInferenceProbeHost('api.openai.com'));
end;

procedure TTestInference.TestNonLocalHostNotProbed;
var
  Inf: TJSONObject;
  LogPath, PrevOpenAI, PrevOllama, PrevFix, PrevBackend, PrevLog: string;
  Reach: TJSONData;
  SL: TStringList;
begin
  LogPath := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-inference-http-log-' +
    IntToStr(GetProcessID) + '.log';
  if FileExists(LogPath) then
    DeleteFile(LogPath);
  PrevOpenAI := KpGetenv('KP_OPENAI_BASE_URL');
  PrevOllama := KpGetenv('KP_OLLAMA_URL');
  PrevFix := KpGetenv('KP_INFERENCE_FIXTURE');
  PrevBackend := KpGetenv('KP_INFERENCE_BACKEND');
  PrevLog := KpGetenv('KP_INFERENCE_HTTP_LOG');
  try
    KpSetEnv('KP_INFERENCE_FIXTURE', '');
    KpSetEnv('KP_OLLAMA_URL', '');
    KpSetEnv('KP_OPENAI_BASE_URL', 'https://example.invalid');
    KpSetEnv('KP_INFERENCE_BACKEND', 'openai-compat');
    KpSetEnv('KP_INFERENCE_HTTP_LOG', LogPath);
    Inf := ProbeInference;
    try
      Reach := Inf.Find('reachable');
      AssertTrue((Reach <> nil) and (Reach is TJSONNull));
      AssertTrue(Pos('non-local endpoint not probed', Inf.Find('notes').AsString) > 0);
    finally
      Inf.Free;
    end;
    SL := TStringList.Create;
    try
      if FileExists(LogPath) then
        SL.LoadFromFile(LogPath);
      AssertEquals(0, SL.Count);
    finally
      SL.Free;
    end;
  finally
    KpSetEnv('KP_OPENAI_BASE_URL', PrevOpenAI);
    KpSetEnv('KP_OLLAMA_URL', PrevOllama);
    KpSetEnv('KP_INFERENCE_FIXTURE', PrevFix);
    KpSetEnv('KP_INFERENCE_BACKEND', PrevBackend);
    KpSetEnv('KP_INFERENCE_HTTP_LOG', PrevLog);
    if FileExists(LogPath) then
      DeleteFile(LogPath);
  end;
end;

initialization
  RegisterTest(TTestInference);

end.
