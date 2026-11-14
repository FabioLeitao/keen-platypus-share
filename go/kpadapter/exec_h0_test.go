package kpadapter

import (
	"context"
	"errors"
	"os"
	"testing"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestScannerFailedExit_Classification(t *testing.T) {
	cases := []struct {
		code int
		fail bool
	}{
		{-1, true},
		{0, false},
		{1, false},
		{2, true},
	}
	for _, tc := range cases {
		if scannerFailedExit(tc.code) != tc.fail {
			t.Fatalf("code %d fail=%v", tc.code, tc.fail)
		}
	}
}

func TestGitleaksAdapter_SignalStyleExitMinusOne_Failed(t *testing.T) {
	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return []byte("[]"), nil, -1, nil
	}
	res, err := adapter.Run(context.Background(), ".", testGitleaksEntry(), "/bin/gitleaks")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q want failed", res.Coverage)
	}
	if len(res.Findings) != 0 {
		t.Fatalf("findings %d", len(res.Findings))
	}
}

func TestRuffAdapter_SignalStyleExitMinusOne_Failed(t *testing.T) {
	adapter := &RuffAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return []byte("[]"), nil, -1, nil
	}
	res, err := adapter.Run(context.Background(), ".", testPythonEntry(RuffToolName), "/bin/ruff")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", res.Coverage)
	}
}

func TestSemgrepAdapter_SignalStyleExitMinusOne_Failed(t *testing.T) {
	root := repoRoot(t)
	adapter := &SemgrepAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return []byte(`{"results":[{"check_id":"x","path":"a.go","start":{"line":1},"end":{"line":1},"extra":{}}]}`), nil, -1, nil
	}
	res, err := adapter.Run(context.Background(), root, testSemgrepEntry(), "/bin/semgrep")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", res.Coverage)
	}
	if len(res.Findings) != 0 {
		t.Fatalf("findings %d", len(res.Findings))
	}
}

func TestDefaultToolExec_ContextTimeout_DirectChild(t *testing.T) {
	if os.Getenv(execTestWantHelper) == "1" {
		dispatchExecTestHelper(os.Getenv(execTestHelperEnv))
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	start := time.Now()
	_, _, code, err := defaultToolExec(ctx, os.Args[0], []string{"-test.run=^" + t.Name() + "$"}, "", testHelperExtraEnv("sleep30"))
	elapsed := time.Since(start)
	if elapsed > 3*time.Second {
		t.Fatalf("took %v", elapsed)
	}
	if err == nil || !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("err %v code %d", err, code)
	}
}

func TestDefaultToolExec_ContextTimeout_GrandchildHoldsPipe(t *testing.T) {
	if os.Getenv(execTestWantHelper) == "1" {
		dispatchExecTestHelper(os.Getenv(execTestHelperEnv))
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	start := time.Now()
	stdout, _, code, err := defaultToolExec(ctx, os.Args[0], []string{"-test.run=^" + t.Name() + "$"}, "", testHelperExtraEnv("grandchild_hold"))
	elapsed := time.Since(start)
	if elapsed > 3*time.Second {
		t.Fatalf("took %v", elapsed)
	}
	if err == nil || !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("err %v code %d stdout %q", err, code, stdout)
	}
}
