package kpreceipt

import (
	"path/filepath"
	"testing"
)

func TestCanonicalRepoRelativePath_accepted(t *testing.T) {
	ok := []string{
		"go/kpreceipt/validate.go",
		"a/..b/c.go",
		"a..b.go",
		"pkg/foo.bar/baz.go",
	}
	for _, p := range ok {
		if err := validateRepoRelativeLocationPath(p); err != nil {
			t.Fatalf("expected ok %q: %v", p, err)
		}
	}
}

func TestCanonicalRepoRelativePath_rejected(t *testing.T) {
	bad := []string{
		"..",
		"a/..",
		"a//b",
		"./a.go",
		"a/./b",
		"dir/",
	}
	for _, p := range bad {
		if err := validateRepoRelativeLocationPath(p); err == nil {
			t.Fatalf("expected reject %q", p)
		}
	}
}

func TestLocationPathPattern_schemaParity(t *testing.T) {
	dir := repoSchemasDir(t)
	findingSchema := readSchemaDoc(t, filepath.Join(dir, "kp-finding.v1.schema.json"))
	got := schemaStringPattern(t, findingSchema, "$defs", "location", "properties", "path")
	if got != locationPathSchemaPattern {
		t.Fatalf("schema pattern drift:\ngot  %q\nwant %q", got, locationPathSchemaPattern)
	}
}
