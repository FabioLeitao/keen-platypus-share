package kpreceipt

import (
	"strings"
	"testing"
)

func TestSchemaVersionFieldGates_documentedFields(t *testing.T) {
	want := map[string]int{
		"harness":                     1,
		"tools[].digest":              1,
		"tools[].signal_ids":          2,
		"inventory_digest":            2,
		"inventory_truncated":         2,
		"findings[].confirmations":    3,
		"candidates_summary":          3,
		"tools[].coverage_reason":     4,
		"tools[].module":              4,
		"findings[].module":           4,
		"surface":                     4,
		"snapshot_ages":               4,
		"run_id":                      5,
		"findings[].commit":           7,
		"findings[].exists_at_head":   7,
		"inventory_truncation":        8,
		"findings[].candidate_reason": 9,
	}
	if len(SchemaVersionFieldGates) != len(want) {
		t.Fatalf("gate table length %d want %d", len(SchemaVersionFieldGates), len(want))
	}
	for _, g := range SchemaVersionFieldGates {
		if want[g.Field] != g.MinMinor {
			t.Fatalf("field %q min minor %d want %d", g.Field, g.MinMinor, want[g.Field])
		}
	}
}

func TestSchemaVersionFieldGates_enforcedByValidator(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	for _, g := range SchemaVersionFieldGates {
		switch g.MinMinor {
		case 2:
			switch g.Field {
			case "inventory_digest":
				receipt.InventoryDigest = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
			case "inventory_truncated":
				receipt.InventoryTruncated = true
			case "tools[].signal_ids":
				receipt.Tools[0].SignalIDs = []string{"lang.go"}
			default:
				t.Fatalf("unhandled gate field %q", g.Field)
			}
			err = ValidateRunReceipt(receipt)
			if err == nil || !strings.Contains(err.Error(), ">= 1.2") {
				t.Fatalf("field %q: expected >= 1.2 error, got %v", g.Field, err)
			}
			receipt.InventoryDigest = ""
			receipt.InventoryTruncated = false
			receipt.Tools[0].SignalIDs = nil
		case 3:
			switch g.Field {
			case "findings[].confirmations":
				receipt.Findings[0].Confirmations = []Confirmation{{
					Source:   ConfirmationHuman,
					Tool:     "operator",
					Evidence: "ok",
				}}
				err = ValidateRunReceipt(receipt)
				if err == nil || !strings.Contains(err.Error(), ">= 1.3") {
					t.Fatalf("field %q: expected >= 1.3 error, got %v", g.Field, err)
				}
				receipt.Findings[0].Confirmations = nil
			case "candidates_summary":
				receipt.CandidatesSummary = &CandidatesSummary{Suspected: 1}
				err = ValidateRunReceipt(receipt)
				if err == nil || !strings.Contains(err.Error(), ">= 1.3") {
					t.Fatalf("field %q: expected >= 1.3 error, got %v", g.Field, err)
				}
				receipt.CandidatesSummary = nil
			default:
				t.Fatalf("unhandled gate field %q", g.Field)
			}
		default:
			continue
		}
	}
}
