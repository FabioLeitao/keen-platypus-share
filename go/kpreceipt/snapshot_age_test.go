package kpreceipt

import "testing"

func TestValidateRunReceipt_snapshotAgesRequires14(t *testing.T) {
	r := minimalValidReceipt()
	r.SchemaVersion = "1.2"
	r.SnapshotAges = []SnapshotAge{{
		Name: "rules", Kind: SnapshotKindRules,
		CapturedAt: "2026-09-26T12:00:00Z", AgeSeconds: 5,
	}}
	if err := ValidateRunReceipt(r); err == nil {
		t.Fatal("expected gate error")
	}
}

func TestValidateRunReceipt_snapshotAgesValid14(t *testing.T) {
	r := minimalValidReceipt()
	r.SchemaVersion = "1.4"
	r.SnapshotAges = []SnapshotAge{{
		Name: "kp-rules", Kind: SnapshotKindRules,
		CapturedAt: "2026-09-26T12:00:00Z", AgeSeconds: 5,
	}}
	if err := ValidateRunReceipt(r); err != nil {
		t.Fatal(err)
	}
}

func TestValidateRunReceipt_snapshotAgesRejectFutureCaptured(t *testing.T) {
	r := minimalValidReceipt()
	r.SchemaVersion = "1.4"
	r.SnapshotAges = []SnapshotAge{{
		Name: "kp-rules", Kind: SnapshotKindRules,
		CapturedAt: "2026-09-26T12:00:10Z", AgeSeconds: 0,
	}}
	if err := ValidateRunReceipt(r); err == nil {
		t.Fatal("expected future captured_at error")
	}
}

func TestValidateRunReceipt_snapshotAgesRejectNegativeAge(t *testing.T) {
	r := minimalValidReceipt()
	r.SchemaVersion = "1.4"
	r.SnapshotAges = []SnapshotAge{{
		Name: "kp-rules", Kind: SnapshotKindRules,
		CapturedAt: "2026-09-26T12:00:00Z", AgeSeconds: -1,
	}}
	if err := ValidateRunReceipt(r); err == nil {
		t.Fatal("expected negative age error")
	}
}

func TestValidateRunReceipt_snapshotAgesRejectNonUTC(t *testing.T) {
	r := minimalValidReceipt()
	r.SchemaVersion = "1.4"
	r.SnapshotAges = []SnapshotAge{{
		Name: "kp-rules", Kind: SnapshotKindRules,
		CapturedAt: "2026-09-26T12:00:00+00:00", AgeSeconds: 5,
	}}
	if err := ValidateRunReceipt(r); err == nil {
		t.Fatal("expected non-Z captured_at error")
	}
}
