package kpadapter

import (
	"context"
	"os"
	"strings"
	"testing"
)

// Run with: go test -race -run TestDefaultToolExec_ConcurrentOutputCapNoRace ./...
func TestDefaultToolExec_ConcurrentOutputCapNoRace(t *testing.T) {
	if os.Getenv(execTestWantHelper) == "1" {
		dispatchExecTestHelper(os.Getenv(execTestHelperEnv))
		return
	}
	oldOut, oldErr := maxToolStdoutBytes, maxToolStderrBytes
	maxToolStdoutBytes = 8192
	maxToolStderrBytes = 8192
	defer func() {
		maxToolStdoutBytes = oldOut
		maxToolStderrBytes = oldErr
	}()

	_, _, code, err := defaultToolExec(
		context.Background(),
		os.Args[0],
		[]string{"-test.run=^" + t.Name() + "$"},
		"",
		testHelperExtraEnv("flood_both"),
	)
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
