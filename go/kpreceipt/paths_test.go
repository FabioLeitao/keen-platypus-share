package kpreceipt

import (
	"strings"
	"testing"
)

func TestProbeP6_ToolPathAbsoluteRulesSameOnAnyOS(t *testing.T) {
	cases := []struct {
		path    string
		absWant bool
	}{
		{"/opt/kp/bin/kp-semgrep", true},
		{"relative/bin", false},
		{"C:\\Tools\\semgrep.exe", true},
		{"C:/Tools/semgrep.exe", true},
		{"\\\\server\\share\\tool.exe", true},
	}
	for _, tc := range cases {
		if got := isAbsoluteToolPath(tc.path); got != tc.absWant {
			t.Fatalf("isAbsoluteToolPath(%q) = %v want %v", tc.path, got, tc.absWant)
		}
	}
}

func TestValidateCanonicalToolPath_acceptsAbsoluteForms(t *testing.T) {
	ok := []string{
		"/opt/kp/bin/kp-semgrep",
		"C:\\Tools\\semgrep.exe",
		"C:/Tools/semgrep.exe",
		"\\\\server\\share\\tool.exe",
	}
	for _, p := range ok {
		if err := validateCanonicalToolPath(p); err != nil {
			t.Fatalf("%q: %v", p, err)
		}
	}
}

func TestValidateCanonicalToolPath_rejectsInvalid(t *testing.T) {
	bad := []struct {
		path string
		sub  string
	}{
		{"/", "directory root"},
		{"/usr/bin/x/", "path separator"},
		{"C:\\", "directory root"},
		{"C:\\Tools\\..\\semgrep.exe", ".. segment"},
		{"\\\\server\\share", "directory root"},
	}
	for _, tc := range bad {
		err := validateCanonicalToolPath(tc.path)
		if err == nil {
			t.Fatalf("expected error for %q", tc.path)
		}
		if !strings.Contains(err.Error(), tc.sub) {
			t.Fatalf("%q: expected %q in %v", tc.path, tc.sub, err)
		}
	}
}

func TestParseRunReceipt_acceptsWindowsToolPathGolden(t *testing.T) {
	_, err := ParseRunReceipt(strings.NewReader(string(readFile(t, testdataPath(t, "windows_tool_path.json")))))
	if err != nil {
		t.Fatal(err)
	}
}

func TestProbeP13_LocationPathRepoRelativeRules(t *testing.T) {
	ok := []string{
		"go/kpreceipt/validate.go",
		"a..b.go",
		"pkg/foo.bar/baz.go",
	}
	for _, p := range ok {
		if err := validateRepoRelativeLocationPath(p); err != nil {
			t.Fatalf("expected ok for %q: %v", p, err)
		}
	}
	bad := []struct {
		path string
		sub  string
	}{
		{"/absolute.go", "repo-relative"},
		{"windows\\path.go", "backslash"},
		{"C:\\x.go", "backslash"},
		{"C:/x.go", "drive"},
		{"a/../b.go", ".. segment"},
		{"a//b.go", "empty segment"},
		{"./a.go", ". segment"},
		{"pkg/", "/"},
	}
	for _, tc := range bad {
		err := validateRepoRelativeLocationPath(tc.path)
		if err == nil || !strings.Contains(err.Error(), tc.sub) {
			t.Fatalf("path %q: expected error containing %q, got %v", tc.path, tc.sub, err)
		}
	}
}
