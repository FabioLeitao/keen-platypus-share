package kpadapter

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestGitleaksAdapter_twoCommitsStayDistinct(t *testing.T) {
	shaA := strings.Repeat("a", 40)
	shaB := strings.Repeat("b", 40)
	rows := []map[string]any{
		{"RuleID": "generic-api-key", "File": "scripts/gen.py", "StartLine": 773, "EndLine": 773, "Commit": shaA, "Fingerprint": shaA + ":scripts/gen.py:generic-api-key:773"},
		{"RuleID": "generic-api-key", "File": "scripts/gen.py", "StartLine": 773, "EndLine": 773, "Commit": shaB, "Fingerprint": shaB + ":scripts/gen.py:generic-api-key:773"},
	}
	raw, err := json.Marshal(rows)
	if err != nil {
		t.Fatal(err)
	}
	calls := map[string]int{}
	pathExistsAtHead = func(root, sha, path string) (bool, error) {
		calls[path]++
		return true, nil
	}
	t.Cleanup(func() { pathExistsAtHead = defaultPathExistsAtHead })

	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA, Exec: stubGitleaks(raw)}
	res, err := adapter.Run(context.Background(), t.TempDir(), testGitleaksEntry(), "/bin/gitleaks")
	if err != nil {
		t.Fatal(err)
	}
	if len(res.Findings) != 2 {
		t.Fatalf("findings %d", len(res.Findings))
	}
	if res.Findings[0].RuleID == res.Findings[1].RuleID {
		t.Fatal("same path:line in two commits must keep distinct rule ids")
	}
	if res.Findings[0].Commit != shaA || res.Findings[1].Commit != shaB {
		t.Fatalf("commits %+v %+v", res.Findings[0].Commit, res.Findings[1].Commit)
	}
	if calls["scripts/gen.py"] != 1 {
		t.Fatalf("path cache calls %d", calls["scripts/gen.py"])
	}
}

func TestGitleaksAdapter_emptyCommitOmitsHistory(t *testing.T) {
	raw := []byte(`[{"RuleID":"generic-api-key","File":"config/leak.env","StartLine":10,"EndLine":10,"Commit":"","Fingerprint":"fp"}]`)
	called := false
	pathExistsAtHead = func(string, string, string) (bool, error) {
		called = true
		return true, nil
	}
	t.Cleanup(func() { pathExistsAtHead = defaultPathExistsAtHead })
	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA, Exec: stubGitleaks(raw)}
	res, err := adapter.Run(context.Background(), t.TempDir(), testGitleaksEntry(), "/bin/gitleaks")
	if err != nil {
		t.Fatal(err)
	}
	if called {
		t.Fatal("working-tree hit must not call git")
	}
	f := res.Findings[0]
	if f.Commit != "" || f.ExistsAtHead != nil {
		t.Fatalf("history fields set: %+v", f)
	}
}

func TestGitleaksAdapter_invalidCommitFailsClosed(t *testing.T) {
	raw := []byte(`[{"RuleID":"generic-api-key","File":"config/leak.env","StartLine":10,"EndLine":10,"Commit":"not-a-sha","Fingerprint":"fp"}]`)
	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA, Exec: stubGitleaks(raw)}
	res, err := adapter.Run(context.Background(), t.TempDir(), testGitleaksEntry(), "/bin/gitleaks")
	if err == nil || !strings.Contains(err.Error(), "invalid commit") {
		t.Fatalf("err %v", err)
	}
	if res.Coverage != kpreceipt.CoverageFailed || len(res.Findings) != 0 {
		t.Fatalf("coverage %q findings %d", res.Coverage, len(res.Findings))
	}
}

func TestGitleaksAdapter_absentAtHeadDespiteOnDisk(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "gone.env"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	sha := strings.Repeat("c", 40)
	raw := []byte(`[{"RuleID":"generic-api-key","File":"gone.env","StartLine":1,"EndLine":1,"Commit":"` + sha + `","Fingerprint":"fp-gone"}]`)
	pathExistsAtHead = func(string, string, string) (bool, error) {
		return false, nil
	}
	t.Cleanup(func() { pathExistsAtHead = defaultPathExistsAtHead })
	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA, Exec: stubGitleaks(raw)}
	res, err := adapter.Run(context.Background(), dir, testGitleaksEntry(), "/bin/gitleaks")
	if err != nil {
		t.Fatal(err)
	}
	if res.Findings[0].ExistsAtHead == nil || *res.Findings[0].ExistsAtHead {
		t.Fatal("on-disk path absent at HEAD must be false")
	}
}

func TestGitleaksAdapter_gitErrorNotCachedAsAbsent(t *testing.T) {
	sha := strings.Repeat("d", 40)
	raw := []byte(`[{"RuleID":"generic-api-key","File":"a.env","StartLine":1,"EndLine":1,"Commit":"` + sha + `","Fingerprint":"fp-a"}]`)
	n := 0
	pathExistsAtHead = func(string, string, string) (bool, error) {
		n++
		return false, os.ErrPermission
	}
	t.Cleanup(func() { pathExistsAtHead = defaultPathExistsAtHead })
	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA, Exec: stubGitleaks(raw)}
	_, err := adapter.Run(context.Background(), t.TempDir(), testGitleaksEntry(), "/bin/gitleaks")
	if err == nil {
		t.Fatal("expected git error")
	}
	_, err = adapter.Run(context.Background(), t.TempDir(), testGitleaksEntry(), "/bin/gitleaks")
	if err == nil {
		t.Fatal("expected git error on retry")
	}
	if n != 2 {
		t.Fatalf("errors must not be cached, calls %d", n)
	}
}

func TestGitleaksAdapter_parentPathDropped(t *testing.T) {
	sha := strings.Repeat("e", 40)
	raw := []byte(`[{"RuleID":"generic-api-key","File":"../secret","StartLine":1,"EndLine":1,"Commit":"` + sha + `","Fingerprint":"fp-dot"}]`)
	pathExistsAtHead = func(string, string, string) (bool, error) { return false, nil }
	t.Cleanup(func() { pathExistsAtHead = defaultPathExistsAtHead })
	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA, Exec: stubGitleaks(raw)}
	root := t.TempDir()
	res, err := adapter.Run(context.Background(), root, testGitleaksEntry(), "/bin/gitleaks")
	if err != nil {
		t.Fatal(err)
	}
	kept, dropped := normalizeAdapterFindings(root, res.Findings)
	if dropped != 1 || len(kept) != 0 {
		t.Fatalf("kept %d dropped %d", len(kept), dropped)
	}
}

func stubGitleaks(raw []byte) ToolExec {
	return func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
		if len(args) == 1 && args[0] == "version" {
			return []byte("8.30.1\n"), nil, 0, nil
		}
		return raw, nil, 1, nil
	}
}
