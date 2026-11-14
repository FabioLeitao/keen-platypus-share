package main

import (
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

// Read-only ACP is the caller asking for plan. kp-acp's own default is auto.
// This fails if either production caller drops that request.
func TestReviewAndStrikerRequestPlan(t *testing.T) {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("runtime.Caller failed")
	}
	root := filepath.Clean(filepath.Join(filepath.Dir(file), "..", ".."))
	checks := []struct {
		rel    string
		needle string
	}{
		{"go/kp-striker/kp_striker.go", `openSession(harnessProfile(opt), acpRoot, opt.model, "plan")`},
		{"fpc/common/kpreviewphased.pas", `OpenSessionMode(Profile, Cwd, Model, 'plan', SessId, Err)`},
	}
	for _, c := range checks {
		body, err := os.ReadFile(filepath.Join(root, c.rel))
		if err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(string(body), c.needle) {
			t.Fatalf("%s no longer requests plan (%s)", c.rel, c.needle)
		}
	}
}
