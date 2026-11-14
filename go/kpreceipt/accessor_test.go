package kpreceipt

import (
	"strings"
	"testing"
)

func TestReceiptAccessorsTable(t *testing.T) {
	cases := []struct {
		name         string
		file         string
		mutate       func(*RunReceipt)
		wantVerdict  Verdict
		wantComplete bool
		wantHasFind  bool
	}{
		{
			name:         "clean",
			file:         "receipt_clean.json",
			wantVerdict:  VerdictClean,
			wantComplete: true,
			wantHasFind:  false,
		},
		{
			name:         "findings_only",
			file:         "receipt_with_findings.json",
			wantVerdict:  VerdictFindings,
			wantComplete: true,
			wantHasFind:  true,
		},
		{
			name:         "failed_tool_only",
			file:         "receipt_incomplete_failed_tool.json",
			wantVerdict:  VerdictIncomplete,
			wantComplete: false,
			wantHasFind:  false,
		},
		{
			name:         "findings_and_failed_tool",
			file:         "receipt_incomplete_with_findings.json",
			wantVerdict:  VerdictIncomplete,
			wantComplete: false,
			wantHasFind:  true,
		},
		{
			name: "claims_dropped_incomplete_not_complete",
			file: "receipt_clean.json",
			mutate: func(r *RunReceipt) {
				r.ClaimsDropped = &ClaimsDropped{
					Count:         1,
					ReasonsDigest: "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",
				}
			},
			wantVerdict:  VerdictIncomplete,
			wantComplete: false,
			wantHasFind:  false,
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			raw := readFile(t, testdataPath(t, tc.file))
			receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
			if err != nil {
				t.Fatal(err)
			}
			if tc.mutate != nil {
				tc.mutate(receipt)
			}
			if got := receipt.Verdict(); got != tc.wantVerdict {
				t.Fatalf("Verdict: got %q want %q", got, tc.wantVerdict)
			}
			if got := receipt.Complete(); got != tc.wantComplete {
				t.Fatalf("Complete: got %v want %v", got, tc.wantComplete)
			}
			if got := receipt.HasFindings(); got != tc.wantHasFind {
				t.Fatalf("HasFindings: got %v want %v", got, tc.wantHasFind)
			}
		})
	}
}
