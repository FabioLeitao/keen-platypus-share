//go:build licensetest

package main

import (
	"bytes"
	"strings"
	"testing"
)

func TestResolveJWTTrustIgnoresEnvWithoutOverride(t *testing.T) {
	ed, ml, err := resolveJWTTrust("", "", func(k string) string {
		switch k {
		case "KP_LICENSE_ED25519_PUB":
			return "attacker.pub"
		case "KP_LICENSE_MLDSA_PUB":
			return "attacker.pem"
		default:
			return ""
		}
	})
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

func TestResolveJWTTrustRejectsPathsWithoutOverride(t *testing.T) {
	_, _, err := resolveJWTTrust("a.pub", "a.pem", func(string) string { return "" })
	if err == nil || !strings.Contains(err.Error(), "not the trust anchor") {
		t.Fatalf("err=%v", err)
	}
}
