package kpreceipt

import (
	"fmt"
	"strings"
)

// SchemaVersionForContent returns the lowest schema_version the receipt's fields require.
// not_configured raises the minor to 6. Receipts without that coverage stay at the lower minor
// their other fields already need (for example 1.5 when run_id is set and nothing is not_configured).
func SchemaVersionForContent(receipt *RunReceipt) string {
	if receipt == nil {
		return "1"
	}
	minor := 0
	bump := func(want int) {
		if want > minor {
			minor = want
		}
	}
	if receipt.Harness != nil {
		bump(1)
	}
	if receipt.InventoryDigest != "" || receipt.InventoryTruncated {
		bump(2)
	}
	if receipt.InventoryTruncation != nil {
		bump(8)
	}
	if receipt.CandidatesSummary != nil {
		bump(3)
	}
	if receipt.Surface != "" || len(receipt.SnapshotAges) > 0 {
		bump(4)
	}
	if receipt.RunID != "" {
		bump(5)
	}
	for _, tool := range receipt.Tools {
		if tool.Digest != "" {
			bump(1)
		}
		if len(tool.SignalIDs) > 0 {
			bump(2)
		}
		if tool.CoverageReason != "" || tool.Module != "" {
			bump(4)
		}
		if tool.Coverage == CoverageNotConfigured {
			bump(6)
		}
	}
	for _, f := range receipt.Findings {
		if len(f.Confirmations) > 0 || f.CandidateState == CandidateConfirmed {
			bump(3)
		}
		if f.Module != "" {
			bump(4)
		}
		if f.Commit != "" || f.ExistsAtHead != nil {
			bump(7)
		}
		if f.CandidateReason != "" {
			bump(9)
		}
	}
	if minor == 0 {
		return "1"
	}
	return fmt.Sprintf("%d.%d", ReceiptSchemaMajor, minor)
}

// Summary is the stderr line for a truncated inventory walk.
func (t *InventoryTruncation) Summary() string {
	if t == nil {
		return ""
	}
	return fmt.Sprintf("%s, max_file_bytes=%d, max_files=%d", strings.Join(t.Reasons, "+"), t.MaxFileBytes, t.MaxFiles)
}
