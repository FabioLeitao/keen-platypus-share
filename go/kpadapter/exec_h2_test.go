package kpadapter

import (
	"context"
	"errors"
	"os"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestDefaultToolExec_OutputCapStdout(t *testing.T) {
	if os.Getenv(execTestWantHelper) == "1" {
		dispatchExecTestHelper(os.Getenv(execTestHelperEnv))
		return
	}
	old := maxToolStdoutBytes
	maxToolStdoutBytes = 4096
	defer func() { maxToolStdoutBytes = old }()

	_, _, code, err := defaultToolExec(context.Background(), os.Args[0], []string{"-test.run=^" + t.Name() + "$"}, "", testHelperExtraEnv("flood_stdout"))
	if err == nil {
		t.Fatal("expected output limit error")
	}
	if code != 2 {
		t.Fatalf("code %d", code)
	}
	if !strings.Contains(err.Error(), "output_limit_exceeded") {
		t.Fatalf("err %v", err)
	}
}

func TestGitleaksAdapter_OutputLimitError_Failed(t *testing.T) {
	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return nil, nil, 2, errOutputLimitExceeded("stdout", 64<<20)
	}
	res, err := adapter.Run(context.Background(), ".", testGitleaksEntry(), "/bin/gitleaks")
	if err == nil || !strings.Contains(err.Error(), "output_limit_exceeded") {
		t.Fatalf("err %v", err)
	}
	if res.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", res.Coverage)
	}
}

func TestDefaultToolExec_OutputCapStderr(t *testing.T) {
	if os.Getenv(execTestWantHelper) == "1" {
		dispatchExecTestHelper(os.Getenv(execTestHelperEnv))
		return
	}
	old := maxToolStderrBytes
	maxToolStderrBytes = 2048
	defer func() { maxToolStderrBytes = old }()

	_, _, code, err := defaultToolExec(context.Background(), os.Args[0], []string{"-test.run=^" + t.Name() + "$"}, "", testHelperExtraEnv("flood_stderr"))
	if err == nil {
		t.Fatal("expected limit")
	}
	if code != 2 {
		t.Fatalf("code %d", code)
	}
	var limit *outputLimitError
	if !errors.As(err, &limit) {
		t.Fatalf("err type %T", err)
	}
	if limit.stream != "stderr" {
		t.Fatalf("stream %q", limit.stream)
	}
}
