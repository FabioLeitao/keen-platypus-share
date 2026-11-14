package kpreceipt

import (
	"strings"
	"testing"
)

func TestProbeP8_EgressExternalOptInRequiresProviderModelTier(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.Egress.State = EgressExternalOptIn
	receipt.Egress.Provider = ""
	receipt.Egress.Model = "m"
	receipt.Egress.Tier = "t"
	if err := ValidateRunReceipt(receipt); err == nil || !strings.Contains(err.Error(), "egress.provider") {
		t.Fatalf("expected provider required, got %v", err)
	}
	receipt.Egress.Provider = "p"
	receipt.Egress.Model = ""
	if err := ValidateRunReceipt(receipt); err == nil || !strings.Contains(err.Error(), "egress.model") {
		t.Fatalf("expected model required, got %v", err)
	}
	receipt.Egress.Model = "m"
	receipt.Egress.Tier = ""
	if err := ValidateRunReceipt(receipt); err == nil || !strings.Contains(err.Error(), "egress.tier") {
		t.Fatalf("expected tier required, got %v", err)
	}
}

func TestProbeP8_LocalOnlyMayRecordOptionalEgressFields(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.Egress.Provider = "recorded"
	receipt.Egress.Model = "recorded"
	receipt.Egress.Tier = "recorded"
	if err := ValidateRunReceipt(receipt); err != nil {
		t.Fatalf("local_only with optional egress metadata should validate: %v", err)
	}
}

func TestProbeP9_ScopeMustBeNonEmpty(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.Scope = "   "
	if err := ValidateRunReceipt(receipt); err == nil || !strings.Contains(err.Error(), "scope") {
		t.Fatalf("expected scope required, got %v", err)
	}
}

func TestProbeP10_ToolVersionRequiredWhenRan(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.Tools[0].Version = ""
	if err := ValidateRunReceipt(receipt); err == nil || !strings.Contains(err.Error(), "version") {
		t.Fatalf("completed without version: %v", err)
	}
	receipt.Tools[0].Coverage = CoverageFailed
	receipt.Tools[0].Version = ""
	if err := ValidateRunReceipt(receipt); err == nil || !strings.Contains(err.Error(), "version") {
		t.Fatalf("failed without version: %v", err)
	}
	receipt.Tools[0].Coverage = CoverageNotApplicable
	receipt.Tools[0].Version = ""
	receipt.Tools[1].Version = ""
	receipt.Tools[1].Coverage = CoverageNotApplicable
	if err := ValidateRunReceipt(receipt); err != nil {
		t.Fatalf("not_applicable may omit version: %v", err)
	}
}

func TestProbeP11_WindowsToolPathValidOnPOSIXHost(t *testing.T) {
	path := testdataPath(t, "windows_tool_path.json")
	_, err := ParseRunReceipt(strings.NewReader(string(readFile(t, path))))
	if err != nil {
		t.Fatalf("windows absolute tool path must validate on POSIX: %v", err)
	}
}

func TestProbeP2_FinishedAtMustNotBeBeforeStartedAt(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.Timings.StartedAt = "2026-09-26T12:00:10Z"
	receipt.Timings.FinishedAt = "2026-09-26T12:00:05Z"
	if err := ValidateRunReceipt(receipt); err == nil || !strings.Contains(err.Error(), "finished_at") {
		t.Fatalf("expected finished_at ordering error, got %v", err)
	}
}

func TestProbeP3_NegativeDurationRejected(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	neg := int64(-1)
	receipt.Timings.DurationMS = &neg
	if err := ValidateRunReceipt(receipt); err == nil || !strings.Contains(err.Error(), "duration_ms") {
		t.Fatalf("expected duration_ms error, got %v", err)
	}
}

func TestProbeP4_NegativeUsageRejected(t *testing.T) {
	path := testdataPath(t, "invalid/negative_usage.json")
	_, err := ParseRunReceipt(strings.NewReader(string(readFile(t, path))))
	if err == nil || !strings.Contains(err.Error(), "usage") {
		t.Fatalf("expected usage error, got %v", err)
	}
}

func TestProbeP16_SnapshotSHAMustMatchBaseOrHead(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.Findings[0].Location.SnapshotSHA = "cccccccccccccccccccccccccccccccccccccccc"
	if err := ValidateRunReceipt(receipt); err == nil || !strings.Contains(err.Error(), "snapshot_sha") {
		t.Fatalf("expected snapshot_sha error, got %v", err)
	}
}
