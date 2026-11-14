package kpconfigguard

import (
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// ToReceiptFindings converts guard findings for kpreceipt.ValidateRunReceipt.
func ToReceiptFindings(in []Finding) []kpreceipt.Finding {
	out := make([]kpreceipt.Finding, 0, len(in))
	for _, f := range in {
		out = append(out, kpreceipt.Finding{
			RuleID: f.RuleID,
			Tool:   f.Tool,
			Location: kpreceipt.Location{
				Path:        f.Location.Path,
				StartLine:   f.Location.StartLine,
				EndLine:     f.Location.EndLine,
				SnapshotSHA: f.Location.SnapshotSHA,
			},
			ToolSeverity:   f.ToolSeverity,
			CandidateState: kpreceipt.CandidateState(f.CandidateState),
		})
	}
	return out
}
