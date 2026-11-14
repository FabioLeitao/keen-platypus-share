package main

import (
	"bytes"
	"crypto/ed25519"
	"crypto/mldsa"
	_ "embed"
	"fmt"
	"os"

	"github.com/DataBoar/license-studio/pkg/verify"
)

//go:embed trust/golden-ed25519.pub
var embeddedEd25519SSH []byte

//go:embed trust/golden-mldsa.pub
var embeddedMLDSAPEM []byte

//go:embed trust/golden-ed25519.pkix.pem
var embeddedEd25519PKIX []byte

//go:embed trust/golden-mldsa.pub.ed25519sig
var embeddedEd25519OverMLDSASig []byte

//go:embed trust/golden-ed25519.pkix.mldsasig
var embeddedMLDSAOverEd25519Sig []byte

// LicenseTestPubkeyOverrideEnv is read only by a -tags licensetest build.
// Release binaries refuse the switch and refuse -ed25519-pub / -mldsa-pub.
const LicenseTestPubkeyOverrideEnv = "KP_LICENSE_TEST_PUBKEY_OVERRIDE"

func embeddedCrossSignReport() (crossSignReport, error) {
	edPub, edDER, err := ParseEd25519PKIXPublicKey(embeddedEd25519PKIX)
	if err != nil {
		return crossSignReport{}, fmt.Errorf("embedded ed25519 pkix: %w", err)
	}
	mldsaPub, err := ParseMLDSAPublicKeyPEM(embeddedMLDSAPEM)
	if err != nil {
		return crossSignReport{}, fmt.Errorf("embedded mldsa: %w", err)
	}
	edSig, err := ParseBase64Sig(embeddedEd25519OverMLDSASig)
	if err != nil {
		return crossSignReport{}, fmt.Errorf("embedded ed25519 sig: %w", err)
	}
	mldsaSig, err := ParseBase64Sig(embeddedMLDSAOverEd25519Sig)
	if err != nil {
		return crossSignReport{}, fmt.Errorf("embedded mldsa sig: %w", err)
	}
	sshPub, err := ParseEd25519SSHPublicKey(embeddedEd25519SSH)
	if err != nil {
		return crossSignReport{}, fmt.Errorf("embedded ed25519 ssh: %w", err)
	}
	if !bytes.Equal(sshPub, edPub) {
		return crossSignReport{}, fmt.Errorf("embedded OpenSSH and PKIX Ed25519 keys differ")
	}
	return verifyGoldenCrossSign(edPub, edDER, mldsaPub, edSig, mldsaSig), nil
}

func embeddedJWTKeys() (ed25519.PublicKey, *mldsa.PublicKey, error) {
	edPub, err := ParseEd25519SSHPublicKey(embeddedEd25519SSH)
	if err != nil {
		return nil, nil, err
	}
	mldsaPub, err := ParseMLDSAPublicKeyPEM(embeddedMLDSAPEM)
	if err != nil {
		return nil, nil, err
	}
	if mldsaPub == nil {
		return nil, nil, fmt.Errorf("embedded ML-DSA public key is empty")
	}
	return edPub, mldsaPub, nil
}

// verifyTokenHybridRequired rejects a token that does not carry a verifying
// dbmldsa_sig. Presence of the key is not enough: JSON null is present and
// not a signature (#222). Ed25519-only tokens are not a paid-gate pass.
func verifyTokenHybridRequired(token string, edPub ed25519.PublicKey, mldsaPub *mldsa.PublicKey) verify.Result {
	if mldsaPub == nil {
		return verify.Result{State: verify.StateInvalid, Error: "ML-DSA public key required"}
	}
	r := verifyToken(token, edPub, mldsaPub)
	if r.Claims != nil {
		s, ok := r.Claims[verify.ClaimMLDSASig].(string)
		if !ok || s == "" {
			r.State = verify.StateInvalid
			if r.Error == "" {
				r.Error = "hybrid ML-DSA signature required"
			}
			return r
		}
	} else if r.State == verify.StateValid || r.State == verify.StateExpired {
		r.State = verify.StateInvalid
		r.Error = "hybrid ML-DSA signature required"
	}
	return r
}

func getenvDefault(key string) string {
	return os.Getenv(key)
}
