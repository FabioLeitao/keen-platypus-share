package kpadapter

import (
	"context"
	"os"
	"testing"
)

func TestDefaultToolExec_ScrubbedEnv(t *testing.T) {
	if os.Getenv(execTestWantHelper) == "1" {
		dispatchExecTestHelper(os.Getenv(execTestHelperEnv))
		return
	}
	t.Setenv("GH_TOKEN", "fake-not-printed")
	t.Setenv("BW_SESSION", "fake-not-printed")
	t.Setenv("SSH_AUTH_SOCK", "/tmp/fake.sock")
	t.Setenv("AWS_SECRET_ACCESS_KEY", "fake-not-printed")
	t.Setenv("SEMGREP_APP_TOKEN", "fake-not-printed")
	t.Setenv("HTTPS_PROXY", "http://127.0.0.1:9")
	t.Setenv("KP_FAKE_SECRET_TOKEN", "fake-not-printed")
	t.Setenv("GIT_DIR", "/tmp/wrong.git")
	t.Setenv("GIT_WORK_TREE", "/tmp/wrong")
	t.Setenv("GIT_INDEX_FILE", "/tmp/wrong.index")
	t.Setenv("GIT_CONFIG_GLOBAL", "/tmp/wrong.config")
	t.Setenv("LANG", "C.UTF-8")
	t.Setenv("TZ", "UTC")

	_, stderr, code, err := defaultToolExec(context.Background(), os.Args[0], []string{"-test.run=^" + t.Name() + "$"}, "", testHelperExtraEnv("env_probe"))
	if err != nil {
		t.Fatalf("exec err %v stderr %q", err, stderr)
	}
	if code != 0 {
		t.Fatalf("helper exit %d stderr %q", code, stderr)
	}
}

func TestSemgrepForcedEnv_Subprocess(t *testing.T) {
	if os.Getenv(execTestWantHelper) == "1" {
		dispatchExecTestHelper(os.Getenv(execTestHelperEnv))
		return
	}
	extra := append(semgrepForcedEnv(), testHelperExtraEnv("semgrep_env")...)
	execFn := toolExecOrDefault(nil, extra)
	_, stderr, code, err := execFn(context.Background(), os.Args[0], []string{"-test.run=^" + t.Name() + "$"}, "")
	if err != nil {
		t.Fatalf("err %v stderr %q", err, stderr)
	}
	if code != 0 {
		t.Fatalf("code %d stderr %q", code, stderr)
	}
}
