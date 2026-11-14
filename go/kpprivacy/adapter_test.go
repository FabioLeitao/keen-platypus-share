package kpprivacy

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func testDataBoarEntry() kpinventory.ToolPlanEntry {
	return kpinventory.ToolPlanEntry{
		Adapter:   ToolName,
		SignalIDs: []string{"data.fixture"},
	}
}

func writeStubBoar(t *testing.T, helpBody string) string {
	t.Helper()
	dir := t.TempDir()
	path := filepath.Join(dir, "data-boar")
	script := "#!/bin/sh\n" +
		"case \"$1\" in\n" +
		"  --help) printf '%s' \"" + strings.ReplaceAll(helpBody, "\"", "\\\"") + "\" ; exit 0 ;;\n" +
		"  --version) echo 'Data Boar 9.9.9-stub' ; exit 0 ;;\n" +
		"  *) exit 1 ;;\n" +
		"esac\n"
	if err := os.WriteFile(path, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestRunPrivacyAdapter_binaryMissing(t *testing.T) {
	res, err := RunPrivacyAdapter(context.Background(), ".", testDataBoarEntry(), Config{
		Resolve: Resolver{
			Getenv: func(string) string { return "" },
			LookPath: func(string) (string, error) {
				return "", os.ErrNotExist
			},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if res.Tool.Coverage != kpreceipt.CoverageNotInstalled {
		t.Fatalf("coverage %q want not_installed", res.Tool.Coverage)
	}
	if len(res.Findings) != 0 {
		t.Fatalf("findings %d want 0", len(res.Findings))
	}
	if res.Diagnostic == "" {
		t.Fatal("expected diagnostic explaining missing binary")
	}
	if res.Tool.Path != "" {
		t.Fatalf("path should be empty when not installed, got %q", res.Tool.Path)
	}
}

func TestRunPrivacyAdapter_oldBoarWithoutExportL1(t *testing.T) {
	stub := writeStubBoar(t, "Data Boar 1.7.4.post12\n  --config PATH  run scan\n")
	res, err := RunPrivacyAdapter(context.Background(), ".", testDataBoarEntry(), Config{
		Resolve: Resolver{
			Getenv:   func(string) string { return stub },
			LookPath: func(string) (string, error) { return "", os.ErrNotExist },
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if res.Tool.Coverage != kpreceipt.CoverageNotInstalled {
		t.Fatalf("coverage %q want not_installed", res.Tool.Coverage)
	}
	if len(res.Findings) != 0 {
		t.Fatalf("findings %d want 0", len(res.Findings))
	}
	if !strings.Contains(res.Diagnostic, "export-l1") {
		t.Fatalf("diagnostic %q should mention export-l1", res.Diagnostic)
	}
	if res.Tool.Path == "" {
		t.Fatal("expected absolute path recorded on tool row")
	}
}
