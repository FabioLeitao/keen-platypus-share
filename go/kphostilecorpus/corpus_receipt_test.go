package kphostilecorpus

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestReceiptOracles(t *testing.T) {
	root := t.TempDir()
	if err := Materialize(root); err != nil {
		t.Fatal(err)
	}
	var got int
	for _, o := range Oracles {
		if o.Kind != KindReceipt {
			if o.ReceiptRule != "" {
				t.Fatalf("%s names a rule but is not a receipt case", o.ID)
			}
			continue
		}
		got++
		if o.ReceiptRule == "" {
			t.Fatalf("%s receipt oracle has no rule", o.ID)
		}
		body, err := os.ReadFile(filepath.Join(root, o.ID, filepath.FromSlash(o.Rel)))
		if err != nil {
			t.Fatal(err)
		}
		if o.AddedText != "" && !strings.Contains(string(body), o.AddedText) {
			t.Fatalf("%s file does not contain the added marker", o.ID)
		}
		rec, err := ReceiptFor(o)
		if err != nil {
			t.Fatal(err)
		}
		if !receiptHas(rec.Findings, o.ReceiptRule, filepath.ToSlash(o.Rel)) {
			t.Fatalf("%s: receipt missing %s at %s: %+v", o.ID, o.ReceiptRule, o.Rel, rec.Findings)
		}
	}
	if got != 3 {
		t.Fatalf("receipt cases: %d", got)
	}
}

func receiptHas(findings []kpreceipt.Finding, rule, path string) bool {
	for _, f := range findings {
		if f.RuleID == rule && f.Location.Path == path && f.Tool == "kp-config-guard" {
			return true
		}
	}
	return false
}
