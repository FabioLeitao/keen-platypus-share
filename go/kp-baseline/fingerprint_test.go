package kpbaseline

import (
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func sampleFinding(path string, startLine int) kpreceipt.Finding {
	return kpreceipt.Finding{
		RuleID:         "go.lang.security.unsafe",
		Tool:           "semgrep",
		Location:       kpreceipt.Location{Path: path, StartLine: startLine, EndLine: startLine + 2, SnapshotSHA: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},
		ToolSeverity:   "ERROR",
		CandidateState: kpreceipt.CandidateConfirmed,
	}
}

func TestFingerprintIgnoresLineNumbers(t *testing.T) {
	a, err := FingerprintFinding(sampleFinding("pkg/example.go", 10))
	if err != nil {
		t.Fatal(err)
	}
	b, err := FingerprintFinding(sampleFinding("pkg/example.go", 40))
	if err != nil {
		t.Fatal(err)
	}
	if a != b {
		t.Fatalf("line shift must not change fingerprint: %q vs %q", a, b)
	}
}

func TestFingerprintIgnoresCandidateReason(t *testing.T) {
	a := sampleFinding("hosts/lab.example/tcp/80", 1)
	b := a
	b.CandidateReason = "nginx 1.25"
	afp, err := FingerprintFinding(a)
	if err != nil {
		t.Fatal(err)
	}
	bfp, err := FingerprintFinding(b)
	if err != nil {
		t.Fatal(err)
	}
	if afp != bfp {
		t.Fatalf("candidate_reason must not change fingerprint: %q vs %q", afp, bfp)
	}
}

func TestFingerprintNormalizesPath(t *testing.T) {
	cases := []struct {
		name string
		a    string
		b    string
	}{
		{"dot_slash", "./pkg/example.go", "pkg/example.go"},
		{"backslash", "pkg\\nested\\example.go", "pkg/nested/example.go"},
		{"case_kept", "Pkg/Example.go", "Pkg/Example.go"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			fpA, err := FingerprintFinding(sampleFinding(tc.a, 1))
			if err != nil {
				t.Fatal(err)
			}
			fpB, err := FingerprintFinding(sampleFinding(tc.b, 1))
			if err != nil {
				t.Fatal(err)
			}
			if tc.name == "case_kept" {
				if fpA != fpB {
					t.Fatalf("same casing must match")
				}
				other, err := FingerprintFinding(sampleFinding("pkg/example.go", 1))
				if err != nil {
					t.Fatal(err)
				}
				if fpA == other {
					t.Fatal("path casing must affect fingerprint")
				}
				return
			}
			if fpA != fpB {
				t.Fatalf("normalized paths must match: %q vs %q", fpA, fpB)
			}
		})
	}
}

func TestFingerprintDiffersByTool(t *testing.T) {
	base := sampleFinding("src/a.py", 1)
	other := base
	other.Tool = "bandit"
	a, err := FingerprintFinding(base)
	if err != nil {
		t.Fatal(err)
	}
	b, err := FingerprintFinding(other)
	if err != nil {
		t.Fatal(err)
	}
	if a == b {
		t.Fatal("different tools must yield different fingerprints")
	}
}

func TestFingerprintStableAcrossRuns(t *testing.T) {
	want := strings.TrimSpace(readGoldenFingerprint(t))
	got, err := FingerprintFinding(sampleFinding("pkg/example.go", 10))
	if err != nil {
		t.Fatal(err)
	}
	if got != want {
		t.Fatalf("golden fingerprint mismatch:\ngot  %s\nwant %s", got, want)
	}
	got2, err := FingerprintFinding(sampleFinding("pkg/example.go", 99))
	if err != nil || got2 != want {
		t.Fatalf("second run must match golden: %s %v", got2, err)
	}
}

func TestFingerprintIgnoresCommitAndExistsAtHead(t *testing.T) {
	base := sampleFinding("pkg/example.go", 10)
	withHistory := base
	exists := false
	withHistory.Commit = strings.Repeat("b", 40)
	withHistory.ExistsAtHead = &exists
	a, err := FingerprintFinding(base)
	if err != nil {
		t.Fatal(err)
	}
	b, err := FingerprintFinding(withHistory)
	if err != nil {
		t.Fatal(err)
	}
	want := strings.TrimSpace(readGoldenFingerprint(t))
	if a != want || b != want {
		t.Fatalf("commit must not change golden fingerprint:\nbase %s\nhist %s\nwant %s", a, b, want)
	}
}

func TestFingerprintRejectsInvalidPath(t *testing.T) {
	_, err := FingerprintFinding(sampleFinding("../escape.go", 1))
	if err == nil {
		t.Fatal("expected path validation error")
	}
}

func readGoldenFingerprint(t *testing.T) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	b, err := os.ReadFile(filepath.Join(filepath.Dir(file), "testdata", "fingerprint_golden.txt"))
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}
