package kpreceipt

import (
	"encoding/json"
	"fmt"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func TestAdditionalProperties_goRejectsUnknownKeys(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		name string
		mut  func(map[string]any)
	}{
		{"root", func(m map[string]any) { m["__unknown__"] = true }},
		{"tools[0]", func(m map[string]any) {
			tools, _ := m["tools"].([]any)
			tool, _ := tools[0].(map[string]any)
			tool["__unknown__"] = true
		}},
		{"egress", func(m map[string]any) {
			eg, _ := m["egress"].(map[string]any)
			eg["__unknown__"] = true
		}},
		{"timings", func(m map[string]any) {
			tm, _ := m["timings"].(map[string]any)
			tm["__unknown__"] = true
		}},
		{"findings[0]", func(m map[string]any) {
			findings, _ := m["findings"].([]any)
			f, _ := findings[0].(map[string]any)
			f["__unknown__"] = true
		}},
		{"findings[0].location", func(m map[string]any) {
			findings, _ := m["findings"].([]any)
			f, _ := findings[0].(map[string]any)
			loc, _ := f["location"].(map[string]any)
			loc["__unknown__"] = true
		}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			mut := cloneJSONMap(doc)
			tc.mut(mut)
			assertParseFails(t, mut)
		})
	}
}

func TestEnumValues_goRejectsOutsideSchemaVocabulary(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		name  string
		mut   func(map[string]any)
		field string
	}{
		{"coverage_state", func(m map[string]any) {
			tools, _ := m["tools"].([]any)
			tool, _ := tools[0].(map[string]any)
			tool["coverage"] = "not_a_coverage_state"
		}, "coverage"},
		{"egress_state", func(m map[string]any) {
			eg, _ := m["egress"].(map[string]any)
			eg["state"] = "not_egress"
		}, "egress.state"},
		{"candidate_state", func(m map[string]any) {
			findings, _ := m["findings"].([]any)
			f, _ := findings[0].(map[string]any)
			f["candidate_state"] = "not_candidate"
		}, "candidate_state"},
	}
	for _, tc := range cases {
		t.Run(tc.name+"/reject", func(t *testing.T) {
			mut := cloneJSONMap(doc)
			tc.mut(mut)
			assertParseFails(t, mut)
		})
	}
	for _, state := range AllCoverageStates {
		t.Run("coverage_state/accept/"+string(state), func(t *testing.T) {
			mut := cloneJSONMap(doc)
			tools, _ := mut["tools"].([]any)
			tool, _ := tools[0].(map[string]any)
			tool["coverage"] = string(state)
			if state != CoverageCompleted {
				// findings require completed tool — drop findings for non-completed coverage
				mut["findings"] = []any{}
			}
			if state == CoverageNotConfigured {
				mut["schema_version"] = "1.6"
				mut["run_id"] = "0123456789abcdef0123456789abcdef"
			}
			assertParseOK(t, mut)
		})
	}
}

func assertParseOK(t *testing.T, doc map[string]any) {
	t.Helper()
	out, err := json.Marshal(doc)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ParseRunReceipt(strings.NewReader(string(out))); err != nil {
		t.Fatalf("expected valid: %v", err)
	}
}

func TestMinimum_goRejectsBelowSchema(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	t.Run("location.start_line", func(t *testing.T) {
		mut := cloneJSONMap(doc)
		findings, _ := mut["findings"].([]any)
		f, _ := findings[0].(map[string]any)
		loc, _ := f["location"].(map[string]any)
		loc["start_line"] = 0
		assertParseFails(t, mut)
	})
	t.Run("usage.input", func(t *testing.T) {
		mut := cloneJSONMap(doc)
		mut["usage"] = map[string]any{"input": -1}
		assertParseFails(t, mut)
	})
}

func TestPatternParity_goBehaviorTables(t *testing.T) {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	dir := filepath.Join(filepath.Dir(file), "..", "..", "schemas")
	receiptSchema := readSchemaDoc(t, filepath.Join(dir, "kp-run-receipt.v1.schema.json"))
	findingSchema := readSchemaDoc(t, filepath.Join(dir, "kp-finding.v1.schema.json"))

	tables := []patternParityTable{
		{
			name:                "schema_version",
			schemaPattern:       schemaStringPattern(t, receiptSchema, "properties", "schema_version"),
			pinnedSchemaPattern: schemaVersionPattern,
			goAccepted:          []string{"1", "1.0", "1.2"},
			goRejected:          []string{"01", "+1", "1.2.3"},
		},
		{
			name:                "sha256_hex",
			schemaPattern:       schemaDefPattern(t, receiptSchema, "sha256_hex"),
			pinnedSchemaPattern: `^[0-9a-f]{64}$`,
			goAccepted:          []string{"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"},
			goRejected:          []string{"not-hex", "CC" + strings.Repeat("c", 62)},
		},
		{
			name:                "immutable_sha",
			schemaPattern:       schemaDefPattern(t, receiptSchema, "immutable_sha"),
			pinnedSchemaPattern: `^([0-9a-f]{40}|[0-9a-f]{64})$`,
			goAccepted:          []string{"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", strings.Repeat("a", 64)},
			goRejected:          []string{"short", "GG" + strings.Repeat("a", 38)},
		},
		{
			name:                "location.path",
			schemaPattern:       schemaStringPattern(t, findingSchema, "$defs", "location", "properties", "path"),
			pinnedSchemaPattern: locationPathSchemaPattern,
			goAccepted:          []string{"go/kpreceipt/validate.go", "src/main.rs", "a/..b/c.go"},
			goRejected:          []string{"/abs", "a/..", "..", "a//b", "./x", "x/"},
		},
	}
	for _, tbl := range tables {
		t.Run(tbl.name, func(t *testing.T) {
			if tbl.schemaPattern != tbl.pinnedSchemaPattern {
				t.Fatalf("schema pattern changed without updating parity table: got %q", tbl.schemaPattern)
			}
			for _, s := range tbl.goAccepted {
				if err := tbl.checkGoAccept(s); err != nil {
					t.Fatalf("go should accept %q: %v", s, err)
				}
			}
			for _, s := range tbl.goRejected {
				if tbl.goAccepts(s) {
					t.Fatalf("go should reject %q", s)
				}
			}
		})
	}
}

type patternParityTable struct {
	name                string
	schemaPattern       string
	pinnedSchemaPattern string
	goAccepted          []string
	goRejected          []string
	schemaOnlyAccepted  []string
}

func (tbl patternParityTable) checkGoAccept(sample string) error {
	switch tbl.name {
	case "schema_version":
		return validateCanonicalSchemaVersion(sample)
	case "sha256_hex":
		if !sha256HexRE.MatchString(sample) {
			return fmt.Errorf("no match")
		}
		return nil
	case "immutable_sha":
		if !immutableSHARe.MatchString(sample) {
			return fmt.Errorf("no match")
		}
		return nil
	case "location.path":
		return validateRepoRelativeLocationPath(sample)
	default:
		return fmt.Errorf("unknown table")
	}
}

func (tbl patternParityTable) goAccepts(sample string) bool {
	switch tbl.name {
	case "schema_version", "sha256_hex", "immutable_sha", "location.path":
		return tbl.checkGoAccept(sample) == nil
	default:
		return false
	}
}

func schemaStringPattern(t *testing.T, doc map[string]any, path ...string) string {
	t.Helper()
	cur := doc
	for i, p := range path {
		if i == len(path)-1 {
			field, ok := cur[p].(map[string]any)
			if !ok {
				t.Fatalf("missing field %s", p)
			}
			pat, ok := field["pattern"].(string)
			if !ok {
				t.Fatalf("%v: pattern missing", path)
			}
			return pat
		}
		cur = cur[p].(map[string]any)
	}
	t.Fatal("path")
	return ""
}

func schemaDefPattern(t *testing.T, doc map[string]any, def string) string {
	t.Helper()
	defs := doc["$defs"].(map[string]any)
	d := defs[def].(map[string]any)
	pat, ok := d["pattern"].(string)
	if !ok {
		t.Fatalf("def %s pattern", def)
	}
	return pat
}
