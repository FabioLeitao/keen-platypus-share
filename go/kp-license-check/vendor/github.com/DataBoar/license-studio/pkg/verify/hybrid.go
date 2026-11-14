package verify

import (
	"crypto/ed25519"
	"crypto/mldsa"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"strings"
	"time"
)

// ClaimMLDSASig is the optional JWT payload claim holding a base64url-encoded
// ML-DSA-65 signature over the same signing input as EdDSA (header.payload
// without this claim). JOSE alg stays EdDSA (#48).
const ClaimMLDSASig = "dbmldsa_sig"

// TokenWithMLDSA verifies EdDSA like Token. When ClaimMLDSASig is present,
// mldsaPub must be non-nil and the ML-DSA signature is checked over the
// pre-hybrid signing input. Tokens without the claim behave exactly like Token.
func TokenWithMLDSA(token string, pub ed25519.PublicKey, mldsaPub *mldsa.PublicKey, now time.Time) Result {
	return verifyToken(token, pub, mldsaPub, now)
}

func verifyToken(token string, pub ed25519.PublicKey, mldsaPub *mldsa.PublicKey, now time.Time) Result {
	parts, err := splitJWT(token)
	if err != nil {
		return Result{State: StateInvalid, Error: err.Error()}
	}
	sig, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil {
		return Result{State: StateInvalid, Error: ErrBadToken.Error()}
	}
	signingInput := parts[0] + "." + parts[1]
	if !ed25519.Verify(pub, []byte(signingInput), sig) {
		return Result{State: StateInvalid, Error: ErrBadSig.Error()}
	}
	payload, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return Result{State: StateInvalid, Error: ErrBadToken.Error()}
	}
	var claims map[string]any
	if err := json.Unmarshal(payload, &claims); err != nil {
		return Result{State: StateInvalid, Error: "claims: " + err.Error()}
	}

	if raw, ok := claims[ClaimMLDSASig]; ok && raw != nil {
		if mldsaPub == nil {
			return Result{State: StateInvalid, Error: "hybrid claim present: ML-DSA public key required (use TokenWithMLDSA)"}
		}
		if err := verifyMLDSAClaim(parts[0], claims, raw, mldsaPub); err != nil {
			return Result{State: StateInvalid, Error: err.Error()}
		}
	}

	return classifyClaims(claims, now)
}

func verifyMLDSAClaim(headerB64 string, claims map[string]any, raw any, pub *mldsa.PublicKey) error {
	sigStr, ok := raw.(string)
	if !ok {
		return fmt.Errorf("%w: %s must be a string", ErrBadSig, ClaimMLDSASig)
	}
	mldsaSig, err := base64.RawURLEncoding.DecodeString(sigStr)
	if err != nil {
		return fmt.Errorf("%w: %s is not valid base64url", ErrBadSig, ClaimMLDSASig)
	}
	without := map[string]any{}
	for k, v := range claims {
		if k == ClaimMLDSASig {
			continue
		}
		without[k] = v
	}
	payloadJSON, err := json.Marshal(without)
	if err != nil {
		return fmt.Errorf("%w: rebuild payload: %v", ErrBadSig, err)
	}
	payloadB64 := base64.RawURLEncoding.EncodeToString(payloadJSON)
	msg := headerB64 + "." + payloadB64
	if err := mldsa.Verify(pub, []byte(msg), mldsaSig, &mldsa.Options{}); err != nil {
		return ErrBadSig
	}
	return nil
}

func splitJWT(token string) ([]string, error) {
	parts := strings.SplitN(token, ".", 4)
	if len(parts) != 3 {
		return nil, ErrBadToken
	}
	return parts, nil
}

func classifyClaims(claims map[string]any, now time.Time) Result {
	sub, _ := claims["sub"].(string)
	tier, _ := claims["dbtier"].(string)
	expUnix, ok := claimUnix(claims["exp"])
	expStr := ""
	if ok {
		expStr = time.Unix(expUnix, 0).UTC().Format("2006-01-02")
	}
	out := Result{
		Sub:    sub,
		DBTier: tier,
		Exp:    expStr,
		Claims: claims,
	}
	if !ok || expUnix <= 0 {
		out.State = StateInvalid
		out.Error = "missing or invalid exp"
		return out
	}
	if now.Unix() >= expUnix {
		out.State = StateExpired
		return out
	}
	out.State = StateValid
	return out
}
