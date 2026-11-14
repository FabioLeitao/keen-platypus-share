//go:build !licensetest

package main

import (
	"crypto/ed25519"
	"crypto/mldsa"
	"fmt"
)

// resolveJWTTrust is the release trust path. It cross-signs the embedded
// anchor and returns those keys. -ed25519-pub, -mldsa-pub, and
// KP_LICENSE_TEST_PUBKEY_OVERRIDE do not take effect; any of them is an error.
// The override exists only in a -tags licensetest build.
func resolveJWTTrust(flagEd, flagMl string, getenv func(string) string) (ed25519.PublicKey, *mldsa.PublicKey, error) {
	if flagEd != "" || flagMl != "" || getenv(LicenseTestPubkeyOverrideEnv) == "1" {
		return nil, nil, fmt.Errorf("public-key override is refused in this build; it exists only with -tags licensetest")
	}
	report, err := embeddedCrossSignReport()
	if err != nil {
		return nil, nil, err
	}
	if !report.AllOK() {
		return nil, nil, fmt.Errorf("embedded trust anchor failed cross-sign: ed25519=%q mldsa=%q", report.Ed25519SignsMLDSA.Err, report.MLDSASignsEd25519.Err)
	}
	return embeddedJWTKeys()
}
