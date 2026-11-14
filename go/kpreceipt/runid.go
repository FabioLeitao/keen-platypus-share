package kpreceipt

import (
	"crypto/sha256"
	"encoding/hex"
	"strings"
)

// DeriveRunID returns a stable run identifier from receipt identity fields (#242).
// The aggregate receipt.json may omit run_id; module receipts include it at schema >= 1.5.
func DeriveRunID(r *RunReceipt) string {
	if r == nil {
		return ""
	}
	payload := strings.Join([]string{
		r.Repo,
		r.Mission,
		r.BaseSHA,
		r.HeadSHA,
		r.Scope,
		r.Timings.StartedAt,
		r.InstructionsDigest,
	}, "\n")
	sum := sha256.Sum256([]byte(payload))
	return hex.EncodeToString(sum[:16])
}
