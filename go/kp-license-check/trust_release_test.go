//go:build !licensetest

package main

import (
	"bytes"
	"strings"
	"testing"
)

func TestResolveJWTTrustReleaseRejectsFlags(t *testing.T) {
	_, _, err := resolveJWTTrust("testdata/ed25519.pub", "testdata/mldsa.pub.pem", func(string) string { return "1" })
	if err == nil || !strings.Contains(err.Error(), "licensetest") {
		t.Fatalf("release build must refuse key flags, err=%v", err)
	}
}

func TestResolveJWTTrustReleaseRejectsEnvOverride(t *testing.T) {
	_, _, err := resolveJWTTrust("", "", func(k string) string {
		if k == LicenseTestPubkeyOverrideEnv {
			return "1"
		}
		return "attacker.pub"
	})
	if err == nil || !strings.Contains(err.Error(), "licensetest") {
		t.Fatalf("release build must refuse the env override, err=%v", err)
	}
}

func TestResolveJWTTrustReleaseUsesEmbeddedWhenUnset(t *testing.T) {
	ed, ml, err := resolveJWTTrust("", "", func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	wantEd, wantMl, err := embeddedJWTKeys()
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(ed, wantEd) || !bytes.Equal(ml.Bytes(), wantMl.Bytes()) {
		t.Fatal("expected embedded keys")
	}
}
