package kpreceipt

import (
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func testdataPath(t *testing.T, elem ...string) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	return filepath.Join(filepath.Dir(file), "testdata", filepath.Join(elem...))
}

func readFile(t *testing.T, path string) []byte {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func TestGoldenValidReceipts(t *testing.T) {
	cases := []struct {
		name    string
		file    string
		verdict Verdict
	}{
		{"clean", "receipt_clean.json", VerdictClean},
		{"with_findings", "receipt_with_findings.json", VerdictFindings},
		{"incomplete_failed_tool", "receipt_incomplete_failed_tool.json", VerdictIncomplete},
		{"identity_1_2", "receipt_identity_1_2.json", VerdictClean},
		{"snapshot_ages_1_4", "receipt_snapshot_ages_1_4.json", VerdictClean},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			path := testdataPath(t, tc.file)
			f, err := os.Open(path)
			if err != nil {
				t.Fatal(err)
			}
			defer f.Close()
			receipt, err := ParseRunReceipt(f)
			if err != nil {
				t.Fatalf("expected valid receipt: %v", err)
			}
			if got := receipt.Verdict(); got != tc.verdict {
				t.Fatalf("verdict: got %q want %q", got, tc.verdict)
			}
		})
	}
}

func TestGoldenInvalidReceipts(t *testing.T) {
	cases := []struct {
		name      string
		file      string
		errSubstr string
	}{
		{"unknown_field", "invalid/unknown_field.json", "unknown field"},
		{"relative_tool_path", "invalid/relative_tool_path.json", "absolute"},
		{"bad_sha", "invalid/bad_sha.json", "base_sha"},
		{"finding_from_failed_tool", "invalid/finding_from_failed_tool.json", "failed tools never yield findings"},
		{"missing_coverage", "invalid/missing_coverage.json", "coverage"},
		{"unknown_coverage_state", "invalid/unknown_coverage_state.json", "coverage"},
		{"path_with_dotdot", "invalid/path_with_dotdot.json", ".. segment"},
		{"egress_with_content", "invalid/egress_with_content.json", "unknown field"},
		{"negative_usage", "invalid/negative_usage.json", "usage"},
		{"timing_offset", "invalid/timing_offset.json", "Z suffix"},
		{"empty_scope", "invalid/empty_scope.json", "scope"},
		{"egress_external_incomplete", "invalid/egress_external_incomplete.json", "egress.provider"},
		{"finished_before_started", "invalid/finished_before_started.json", "finished_at"},
		{"missing_tool_version", "invalid/missing_tool_version_when_completed.json", "version"},
		{"location_drive_prefix", "invalid/location_drive_prefix.json", "drive"},
		{"snapshot_sha_mismatch", "invalid/snapshot_sha_mismatch.json", "snapshot_sha"},
		{"bad_inventory_digest", "invalid/bad_inventory_digest.json", "inventory_digest"},
		{"confirmed_llm_only", "invalid/confirmed_llm_only.json", "deterministic or human"},
		{"confirmations_require_1_3", "invalid/confirmations_require_1_3.json", ">= 1.3"},
		{"confirmed_requires_1_3", "invalid/confirmed_requires_1_3.json", "confirmed requires schema_version >= 1.3"},
		{"not_configured_requires_1_6", "invalid/not_configured_requires_1_6.json", "not_configured requires schema_version >= 1.6"},
		{"commit_requires_1_7", "invalid/commit_requires_1_7.json", "commit requires schema_version >= 1.7"},
		{"inventory_truncation_requires_1_8", "invalid/inventory_truncation_requires_1_8.json", "inventory_truncation requires schema_version >= 1.8"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			path := testdataPath(t, tc.file)
			f, err := os.Open(path)
			if err != nil {
				t.Fatal(err)
			}
			defer f.Close()
			_, err = ParseRunReceipt(f)
			if err == nil {
				t.Fatal("expected validation error")
			}
			if !strings.Contains(strings.ToLower(err.Error()), strings.ToLower(tc.errSubstr)) {
				t.Fatalf("error %q should contain %q", err, tc.errSubstr)
			}
		})
	}
}

func TestFindingRequiresCompletedCoverage(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.Tools[0].Coverage = CoverageNotInstalled
	err = ValidateRunReceipt(receipt)
	if err == nil || !strings.Contains(err.Error(), "completed") {
		t.Fatalf("expected completed coverage error, got %v", err)
	}
}

func TestFailedToolNeverYieldsFinding(t *testing.T) {
	raw := readFile(t, testdataPath(t, "invalid/finding_from_failed_tool.json"))
	_, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err == nil || !strings.Contains(err.Error(), "failed tools never yield findings") {
		t.Fatalf("expected failed-tool finding rejection, got %v", err)
	}
}

func TestZeroFindingsRequiresToolCoverageListed(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	if len(receipt.Findings) != 0 {
		t.Fatal("expected zero findings")
	}
	if len(receipt.Tools) == 0 {
		t.Fatal("expected per-tool coverage entries")
	}
	for _, tool := range receipt.Tools {
		if tool.Coverage == "" {
			t.Fatalf("tool %q missing coverage", tool.Name)
		}
	}
}

func TestFailedScannerReceiptIsIncompleteNeverClean(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_incomplete_failed_tool.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	if len(receipt.Findings) != 0 {
		t.Fatal("failed scanner must not produce findings in golden receipt")
	}
	v := receipt.Verdict()
	if v == VerdictClean {
		t.Fatal("failed scanner must never yield clean verdict")
	}
	if v != VerdictIncomplete {
		t.Fatalf("expected incomplete, got %q", v)
	}
}

func TestParseRunReceipt_rejectsInventoryDigestBelow12(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.InventoryDigest = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	err = ValidateRunReceipt(receipt)
	if err == nil || !strings.Contains(err.Error(), "inventory_digest requires schema_version >= 1.2") {
		t.Fatalf("expected inventory_digest gate, got %v", err)
	}
}

func TestParseRunReceipt_rejectsInventoryTruncatedBelow12(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.InventoryTruncated = true
	err = ValidateRunReceipt(receipt)
	if err == nil || !strings.Contains(err.Error(), "inventory_truncated requires schema_version >= 1.2") {
		t.Fatalf("expected inventory_truncated gate, got %v", err)
	}
}

func TestSignalIDsRequireSchema12(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.Tools[0].SignalIDs = []string{"lang.go"}
	err = ValidateRunReceipt(receipt)
	if err == nil || !strings.Contains(err.Error(), "1.2") {
		t.Fatalf("expected signal_ids requires 1.2, got %v", err)
	}
}

func TestClaimsDroppedForcesIncompleteVerdict(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.ClaimsDropped = &ClaimsDropped{
		Count:         2,
		ReasonsDigest: "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd",
	}
	if receipt.Verdict() != VerdictIncomplete {
		t.Fatalf("claims_dropped>0 must be incomplete, got %q", receipt.Verdict())
	}
	if receipt.Verdict() == VerdictClean {
		t.Fatal("claims_dropped must never be clean")
	}
}
