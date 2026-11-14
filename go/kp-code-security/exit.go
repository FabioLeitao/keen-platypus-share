package kpcodesecurity

import (
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const (
	ExitOK             = 0
	ExitFindings       = 1
	ExitUsage          = 2
	ExitReceiptInvalid = 3
	ExitIncomplete     = 4
	ExitNotConfigured  = 5
)

// ExitCode maps a validated receipt and policy to a process exit status (#236).
// Incomplete runs never return ExitOK. Advisory mode does not block on findings alone.
func ExitCode(receipt *kpreceipt.RunReceipt, policy kppolicy.Policy) int {
	if receipt == nil {
		return ExitReceiptInvalid
	}
	verdict := receipt.Verdict()
	if verdict == kpreceipt.VerdictIncomplete {
		if coverageGapIsOnlyNotConfigured(receipt) {
			return ExitNotConfigured
		}
		return ExitIncomplete
	}
	active := len(receipt.ActiveFindings())
	if policy.Mode == kppolicy.ModeAdvisory {
		return ExitOK
	}
	if policy.Gate == nil {
		return ExitFindings
	}
	if active > policy.Gate.MaxActiveFindings {
		return ExitFindings
	}
	return ExitOK
}

// coverageGapIsOnlyNotConfigured is true when every gap is not_configured and
// at least one tool is not_configured. failed, not_installed, not_authorized,
// and not_run stay exit 4.
func coverageGapIsOnlyNotConfigured(receipt *kpreceipt.RunReceipt) bool {
	if receipt == nil {
		return false
	}
	if receipt.ClaimsDropped != nil && receipt.ClaimsDropped.Count > 0 {
		return false
	}
	if receipt.InventoryTruncated {
		return false
	}
	saw := false
	for _, tool := range receipt.Tools {
		switch tool.Coverage {
		case kpreceipt.CoverageNotApplicable, kpreceipt.CoverageCompleted:
			continue
		case kpreceipt.CoverageNotConfigured:
			saw = true
		default:
			return false
		}
	}
	return saw
}
