package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// The bytes in testdata are the harness "final" text from a real kp-striker
// phase-1 run (authorized target 127.0.0.1, evidence dir
// kp-striker-evidence-136713473, file fase0-fase1-recon-e-modelo.jsonl).
// They were copied verbatim. They are not a hand-written fixture.
func TestNormalizeRealPhase1InsufficientEvidence(t *testing.T) {
	raw, err := os.ReadFile("testdata/phase1-127.0.0.1-threat-model.md")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), "insufficient to classify") {
		t.Fatal("real report lost the insufficient-evidence sentence")
	}
	sum := sha256.Sum256(raw)
	snapshot := hex.EncodeToString(sum[:])
	const evidencePath = "go/kp-striker/testdata/phase1-127.0.0.1-threat-model.md"
	findings, err := NormalizeStrikerPhase1(string(raw), evidencePath, snapshot)
	if err != nil {
		t.Fatal(err)
	}
	schema := filepath.Join("..", "..", "schemas", "kp-finding.v1.schema.json")
	var insufficient *strikerFinding
	for i := range findings {
		f := &findings[i]
		if f.CandidateState != inconclusiveState {
			t.Fatalf("%s: state %q", f.RuleID, f.CandidateState)
		}
		if strings.Contains(f.CandidateReason, "insufficient") {
			insufficient = f
		}
		doc, err := json.Marshal(f)
		if err != nil {
			t.Fatal(err)
		}
		if err := validateFindingSchema(doc, schema); err != nil {
			t.Fatalf("%s: %v\n%s", f.RuleID, err, doc)
		}
	}
	if insufficient == nil {
		t.Fatal("no finding carried the real insufficient-evidence sentence")
	}
	if insufficient.Tool != "kp-striker" {
		t.Fatalf("tool %q", insufficient.Tool)
	}
	if insufficient.Location.StartLine < 1 || insufficient.Location.SnapshotSHA != snapshot {
		t.Fatalf("location %+v", insufficient.Location)
	}
}
