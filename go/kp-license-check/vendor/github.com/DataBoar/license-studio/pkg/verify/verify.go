package verify

import (
	"crypto/ed25519"
	"encoding/json"
	"errors"
	"fmt"
	"time"
)

// State is the machine-readable verify outcome.
type State string

const (
	StateValid   State = "VALID"
	StateExpired State = "EXPIRED"
	StateInvalid State = "INVALID"
)

var (
	ErrBadToken = errors.New("malformed token")
	ErrBadSig   = errors.New("signature verification failed")
)

// Result is the structured outcome of Token (and JSON-printed by `studio verify`).
type Result struct {
	State  State          `json:"state"`
	Sub    string         `json:"sub,omitempty"`
	DBTier string         `json:"dbtier,omitempty"`
	Exp    string         `json:"exp,omitempty"`
	Claims map[string]any `json:"claims,omitempty"`
	Error  string         `json:"error,omitempty"`
}

// Token verifies EdDSA signature and classifies VALID / EXPIRED / INVALID.
// Fingerprint and HWM are intentionally not applied.
//
// Ed25519-only tokens are unchanged. If ClaimMLDSASig is present, verification
// fails unless TokenWithMLDSA is used with the matching ML-DSA public key.
func Token(token string, pub ed25519.PublicKey, now time.Time) Result {
	return verifyToken(token, pub, nil, now)
}

func claimUnix(v any) (int64, bool) {
	switch t := v.(type) {
	case float64:
		return int64(t), true
	case json.Number:
		i, err := t.Int64()
		return i, err == nil
	case int64:
		return t, true
	case int:
		return int64(t), true
	default:
		return 0, false
	}
}

// ExitCode maps state to process exit: 0 VALID, 1 otherwise.
func ExitCode(s State) int {
	if s == StateValid {
		return 0
	}
	return 1
}

// FormatJSON returns a compact JSON line for CLI stdout.
func FormatJSON(r Result) (string, error) {
	summary := map[string]any{
		"state": r.State,
	}
	if r.Sub != "" {
		summary["sub"] = r.Sub
	}
	if r.DBTier != "" {
		summary["dbtier"] = r.DBTier
	}
	if r.Exp != "" {
		summary["exp"] = r.Exp
	}
	if r.Error != "" {
		summary["error"] = r.Error
	}
	b, err := json.Marshal(summary)
	if err != nil {
		return "", fmt.Errorf("verify: encode: %w", err)
	}
	return string(b), nil
}
