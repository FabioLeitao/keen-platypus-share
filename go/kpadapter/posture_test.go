package kpadapter

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func postureEntry() kpinventory.ToolPlanEntry {
	return kpinventory.ToolPlanEntry{SignalIDs: []string{"host.posture"}}
}

func TestGrype_fixtureMatch(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "grype", "matches.json"))
	if err != nil {
		t.Fatal(err)
	}
	adapter := &GrypeAdapter{Exec: func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return raw, nil, 0, nil
	}}
	res, err := adapter.Run(context.Background(), ".", kpinventory.ToolPlanEntry{SignalIDs: []string{"lockfile.go.sum"}}, "/bin/grype")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %s", res.Coverage)
	}
	if len(res.Findings) != 1 || res.Findings[0].RuleID != "GHSA-test" {
		t.Fatalf("findings %+v", res.Findings)
	}
	if res.Findings[0].Location.Path != "go.sum" {
		t.Fatalf("path %s", res.Findings[0].Location.Path)
	}
}

func TestGrype_emptyMatchesCompleted(t *testing.T) {
	adapter := &GrypeAdapter{Exec: func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return []byte(`{"matches":[]}`), nil, 0, nil
	}}
	res, err := adapter.Run(context.Background(), ".", kpinventory.ToolPlanEntry{SignalIDs: []string{"manifest.go.mod"}}, "/bin/grype")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted || len(res.Findings) != 0 {
		t.Fatalf("coverage %s findings %d", res.Coverage, len(res.Findings))
	}
}

func TestOscap_missingContentDoesNotExec(t *testing.T) {
	called := false
	adapter := &OscapAdapter{
		Enabled:     true,
		Profile:     "cis",
		ContentPath: filepath.Join(t.TempDir(), "missing"),
		Exec: func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
			called = true
			return nil, nil, 0, nil
		},
	}
	res, err := adapter.Run(context.Background(), ".", postureEntry(), "/bin/oscap")
	if err != nil {
		t.Fatal(err)
	}
	if called {
		t.Fatal("oscap exec ran without SCAP content")
	}
	if res.Coverage != kpreceipt.CoverageNotConfigured {
		t.Fatalf("coverage %s", res.Coverage)
	}
}

func TestOscap_textFail(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "oscap", "report.txt"))
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	content := filepath.Join(dir, "ssg-test.xml")
	if err := os.WriteFile(content, []byte("<Benchmark/>"), 0o644); err != nil {
		t.Fatal(err)
	}
	adapter := &OscapAdapter{
		Enabled:     true,
		Profile:     "cis",
		ContentPath: content,
		Exec: func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
			return raw, nil, 0, nil
		},
	}
	res, err := adapter.Run(context.Background(), ".", postureEntry(), "/bin/oscap")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted || len(res.Findings) != 1 {
		t.Fatalf("coverage %s findings %d", res.Coverage, len(res.Findings))
	}
	if res.Findings[0].RuleID != "xccdf_rule_accounts_tmout" {
		t.Fatalf("rule %s", res.Findings[0].RuleID)
	}
}

func TestResolveSCAPFile_picksDatastreamOnly(t *testing.T) {
	dir := t.TempDir()
	for _, name := range []string{
		"ssg-debian12-cpe-dictionary.xml",
		"ssg-debian12-oval.xml",
		"ssg-debian12-xccdf.xml",
		"ssg-debian12-ds.xml",
	} {
		if err := os.WriteFile(filepath.Join(dir, name), []byte("<Benchmark/>"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	got, err := resolveSCAPFile(dir)
	if err != nil {
		t.Fatal(err)
	}
	if filepath.Base(got) != "ssg-debian12-ds.xml" {
		t.Fatalf("datastream %s", got)
	}
	if err := os.Remove(filepath.Join(dir, "ssg-debian12-ds.xml")); err != nil {
		t.Fatal(err)
	}
	if _, err := resolveSCAPFile(dir); err == nil {
		t.Fatal("expected no datastream")
	}
	adapter := &OscapAdapter{
		Enabled:     true,
		Profile:     "cis",
		ContentPath: dir,
		Exec: func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
			t.Fatal("oscap ran without a datastream")
			return nil, nil, 0, nil
		},
	}
	res, err := adapter.Run(context.Background(), ".", postureEntry(), "/bin/oscap")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageNotConfigured {
		t.Fatalf("coverage %s", res.Coverage)
	}
}

func TestOscap_disabledIsNotApplicable(t *testing.T) {
	t.Setenv("KP_HOST_POSTURE", "")
	adapter := &OscapAdapter{Enabled: false, Profile: "cis", ContentPath: t.TempDir()}
	res, err := adapter.Run(context.Background(), ".", postureEntry(), "/bin/oscap")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageNotApplicable {
		t.Fatalf("coverage %s", res.Coverage)
	}
}

func TestLynis_warning(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "lynis", "report.txt"))
	if err != nil {
		t.Fatal(err)
	}
	adapter := &LynisAdapter{Enabled: true, Exec: func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return raw, nil, 0, nil
	}}
	res, err := adapter.Run(context.Background(), ".", postureEntry(), "/bin/lynis")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted || len(res.Findings) != 1 {
		t.Fatalf("coverage %s findings %d", res.Coverage, len(res.Findings))
	}
	if res.Findings[0].RuleID != "AUTH-9283" {
		t.Fatalf("rule %s", res.Findings[0].RuleID)
	}
}

func TestLynis_missingIndexIsFailed(t *testing.T) {
	adapter := &LynisAdapter{Enabled: true, Exec: func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return []byte("hello\n"), nil, 0, nil
	}}
	res, err := adapter.Run(context.Background(), ".", postureEntry(), "/bin/lynis")
	if err == nil {
		t.Fatal("expected error")
	}
	if res.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %s", res.Coverage)
	}
}
