package kpreceipt

// Verdict computes the aggregate outcome for a validated receipt (ADR-0015 / #230).
func (receipt *RunReceipt) Verdict() Verdict {
	if receipt == nil {
		return VerdictIncomplete
	}
	if receipt.ClaimsDropped != nil && receipt.ClaimsDropped.Count > 0 {
		return VerdictIncomplete
	}
	if receipt.InventoryTruncated {
		return VerdictIncomplete
	}
	for _, tool := range receipt.Tools {
		switch tool.Coverage {
		case CoverageNotApplicable, CoverageCompleted:
			continue
		case CoverageFailed, CoverageNotInstalled, CoverageNotAuthorized, CoverageNotConfigured:
			return VerdictIncomplete
		default:
			return VerdictIncomplete
		}
	}
	if !receipt.hasCompletedToolCoverage() {
		return VerdictIncomplete
	}
	if len(receipt.ActiveFindings()) > 0 {
		return VerdictFindings
	}
	return VerdictClean
}

// Complete reports whether every applicable tool finished successfully and no claims were dropped.
// Vacuously true when every tool is not_applicable (no tool failed, but nothing ran either).
// Orthogonal to Verdict(): a receipt may be incomplete while still HasFindings().
// kp-receipt-validate exposes this as no_tool_failed in CLI JSON; gate on verdict, not that flag alone.
func (receipt *RunReceipt) Complete() bool {
	if receipt == nil {
		return false
	}
	if receipt.ClaimsDropped != nil && receipt.ClaimsDropped.Count > 0 {
		return false
	}
	if receipt.InventoryTruncated {
		return false
	}
	for _, tool := range receipt.Tools {
		switch tool.Coverage {
		case CoverageNotApplicable, CoverageCompleted:
			continue
		default:
			return false
		}
	}
	return true
}

// ActiveFindings returns findings that still affect verdict semantics.
// Dismissed findings remain on the receipt for audit but are excluded here (#230 P14/P15).
// len(Findings) counts every stored finding, including dismissed.
func (receipt *RunReceipt) ActiveFindings() []Finding {
	if receipt == nil || len(receipt.Findings) == 0 {
		return nil
	}
	out := make([]Finding, 0, len(receipt.Findings))
	for _, f := range receipt.Findings {
		if !FindingAffectsVerdict(f) {
			continue
		}
		out = append(out, f)
	}
	return out
}

// HasFindings reports whether the receipt has at least one active (non-dismissed) finding.
func (receipt *RunReceipt) HasFindings() bool {
	if receipt == nil {
		return false
	}
	return len(receipt.ActiveFindings()) > 0
}

func (receipt *RunReceipt) hasCompletedToolCoverage() bool {
	for _, tool := range receipt.Tools {
		if tool.Coverage == CoverageCompleted {
			return true
		}
	}
	return false
}
