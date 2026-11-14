//go:build licensetest

package main

import (
	"crypto/ed25519"
	"crypto/mldsa"
	"fmt"
)

// resolveJWTTrust keeps the test override. KP_LICENSE_ED25519_PUB and
// KP_LICENSE_MLDSA_PUB are ignored unless KP_LICENSE_TEST_PUBKEY_OVERRIDE=1.
// Release builds do not compile this file.
func resolveJWTTrust(flagEd, flagMl string, getenv func(string) string) (ed25519.PublicKey, *mldsa.PublicKey, error) {
	report, err := embeddedCrossSignReport()
	if err != nil {
		return nil, nil, err
	}
	if !report.AllOK() {
		return nil, nil, fmt.Errorf("embedded trust anchor failed cross-sign: ed25519=%q mldsa=%q", report.Ed25519SignsMLDSA.Err, report.MLDSASignsEd25519.Err)
	}

	edPath, mlPath := flagEd, flagMl
	if edPath == "" && mlPath == "" && getenv(LicenseTestPubkeyOverrideEnv) == "1" {
		edPath = getenv("KP_LICENSE_ED25519_PUB")
		mlPath = getenv("KP_LICENSE_MLDSA_PUB")
	}
	if edPath == "" && mlPath == "" {
		return embeddedJWTKeys()
	}
	if edPath == "" || mlPath == "" {
		return nil, nil, fmt.Errorf("hybrid public-key pair incomplete (Ed25519 and ML-DSA are both required)")
	}
	if getenv(LicenseTestPubkeyOverrideEnv) != "1" {
		return nil, nil, fmt.Errorf("public-key paths are not the trust anchor; unset them or set %s=1 for a test pair", LicenseTestPubkeyOverrideEnv)
	}
	edPub, err := LoadEd25519SSHPublicKey(edPath)
	if err != nil {
		return nil, nil, err
	}
	mldsaPub, err := LoadMLDSAPublicKeyPEM(mlPath)
	if err != nil {
		return nil, nil, err
	}
	if mldsaPub == nil {
		return nil, nil, fmt.Errorf("ML-DSA public key required")
	}
	return edPub, mldsaPub, nil
}
