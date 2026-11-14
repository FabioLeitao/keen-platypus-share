package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/license-studio/pkg/verify"
)

// Fixtures under testdata/ were minted with license-studio's own `studio sign`
// CLI against a throwaway Ed25519+ML-DSA-65 keypair generated for this test
// suite only -- never the org's golden keys. See keys.go's loaders for the
// exact formats these fixtures exercise (OpenSSH ssh-ed25519, and the custom
// ML-DSA-65 PEM license-studio itself writes).

func testdata(name string) string {
	return filepath.Join("testdata", name)
}

func TestLoadEd25519SSHPublicKey(t *testing.T) {
	pub, err := LoadEd25519SSHPublicKey(testdata("ed25519.pub"))
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if len(pub) != 32 {
		t.Fatalf("expected a 32-byte Ed25519 key, got %d bytes", len(pub))
	}
}

func TestLoadEd25519SSHPublicKey_Errors(t *testing.T) {
	dir := t.TempDir()

	badAlgo := filepath.Join(dir, "bad-algo.pub")
	os.WriteFile(badAlgo, []byte("ssh-rsa AAAAB3NzaC1yc2EAAAA= comment\n"), 0o644)
	if _, err := LoadEd25519SSHPublicKey(badAlgo); err == nil {
		t.Fatal("expected error for non-ed25519 SSH key, got nil")
	}

	garbage := filepath.Join(dir, "garbage.pub")
	os.WriteFile(garbage, []byte("not an ssh key at all"), 0o644)
	if _, err := LoadEd25519SSHPublicKey(garbage); err == nil {
		t.Fatal("expected error for garbage input, got nil")
	}

	missing := filepath.Join(dir, "does-not-exist.pub")
	if _, err := LoadEd25519SSHPublicKey(missing); err == nil {
		t.Fatal("expected error for missing file, got nil")
	}
}

func TestLoadMLDSAPublicKeyPEM(t *testing.T) {
	pub, err := LoadMLDSAPublicKeyPEM(testdata("mldsa.pub.pem"))
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if pub == nil {
		t.Fatal("expected non-nil public key")
	}
}

func TestLoadMLDSAPublicKeyPEM_WrongPEMType(t *testing.T) {
	dir := t.TempDir()
	f := filepath.Join(dir, "wrong-type.pem")
	os.WriteFile(f, []byte("-----BEGIN PUBLIC KEY-----\nQUJD\n-----END PUBLIC KEY-----\n"), 0o644)
	if _, err := LoadMLDSAPublicKeyPEM(f); err == nil {
		t.Fatal("expected error for wrong PEM type, got nil")
	}
}

func TestVerifyToken_PlainEd25519Valid(t *testing.T) {
	ed25519Pub, err := LoadEd25519SSHPublicKey(testdata("ed25519.pub"))
	if err != nil {
		t.Fatal(err)
	}
	token, err := os.ReadFile(testdata("plain-valid.jwt"))
	if err != nil {
		t.Fatal(err)
	}
	r := verifyToken(string(token), ed25519Pub, nil)
	if r.State != verify.StateValid {
		t.Fatalf("expected VALID, got %s (error=%q)", r.State, r.Error)
	}
	if r.Sub != "kp-license-check-test" {
		t.Fatalf("unexpected sub: %q", r.Sub)
	}
}

func TestVerifyToken_PlainEd25519Expired(t *testing.T) {
	ed25519Pub, err := LoadEd25519SSHPublicKey(testdata("ed25519.pub"))
	if err != nil {
		t.Fatal(err)
	}
	token, err := os.ReadFile(testdata("plain-expired.jwt"))
	if err != nil {
		t.Fatal(err)
	}
	r := verifyToken(string(token), ed25519Pub, nil)
	if r.State != verify.StateExpired {
		t.Fatalf("expected EXPIRED, got %s (error=%q)", r.State, r.Error)
	}
}

func TestHasGrant(t *testing.T) {
	r := verify.Result{Claims: map[string]any{
		"grants": map[string]any{"keen-platypus": "licensed", "empty-one": ""},
	}}
	if !hasGrant(r, "keen-platypus") {
		t.Fatal("expected grant present for keen-platypus")
	}
	if hasGrant(r, "empty-one") {
		t.Fatal("an empty-string grant must not count as present")
	}
	if hasGrant(r, "no-such-bestial") {
		t.Fatal("expected no grant for an absent bestial key")
	}
	if hasGrant(verify.Result{}, "keen-platypus") {
		t.Fatal("expected false when Claims has no grants key at all")
	}
	refused := []any{"full", "unlicensed", "open-core", "trial", 1, true, map[string]any{}}
	for _, v := range refused {
		got := verify.Result{Claims: map[string]any{
			"grants": map[string]any{"keen-platypus": v},
		}}
		if hasGrant(got, "keen-platypus") {
			t.Fatalf("accepted %v", v)
		}
	}
}

func TestVerifyToken_RequireGrantPresent(t *testing.T) {
	ed25519Pub, err := LoadEd25519SSHPublicKey(testdata("ed25519.pub"))
	if err != nil {
		t.Fatal(err)
	}
	token, err := os.ReadFile(testdata("plain-valid.jwt"))
	if err != nil {
		t.Fatal(err)
	}
	r := verifyToken(string(token), ed25519Pub, nil)
	if r.State != verify.StateValid {
		t.Fatalf("expected VALID before the grant check, got %s", r.State)
	}
	if hasGrant(r, "keen-platypus") {
		t.Fatal("fixture plain-valid.jwt carries grants[keen-platypus]=full, which is refused")
	}
}

func TestVerifyToken_RequireGrantAbsentForOtherBestial(t *testing.T) {
	ed25519Pub, err := LoadEd25519SSHPublicKey(testdata("ed25519.pub"))
	if err != nil {
		t.Fatal(err)
	}
	token, err := os.ReadFile(testdata("plain-valid.jwt"))
	if err != nil {
		t.Fatal(err)
	}
	r := verifyToken(string(token), ed25519Pub, nil)
	if hasGrant(r, "some-other-bestial-not-in-fixture") {
		t.Fatal("fixture must not carry a grant for an unrelated bestial")
	}
}

func TestVerifyToken_HybridRequiresMLDSAKey(t *testing.T) {
	ed25519Pub, err := LoadEd25519SSHPublicKey(testdata("ed25519.pub"))
	if err != nil {
		t.Fatal(err)
	}
	token, err := os.ReadFile(testdata("hybrid-valid.jwt"))
	if err != nil {
		t.Fatal(err)
	}
	r := verifyToken(string(token), ed25519Pub, nil)
	if r.State != verify.StateInvalid {
		t.Fatalf("expected INVALID when hybrid claim present but no ML-DSA key given, got %s", r.State)
	}
}

func TestVerifyToken_HybridValid(t *testing.T) {
	ed25519Pub, err := LoadEd25519SSHPublicKey(testdata("ed25519.pub"))
	if err != nil {
		t.Fatal(err)
	}
	mldsaPub, err := LoadMLDSAPublicKeyPEM(testdata("mldsa.pub.pem"))
	if err != nil {
		t.Fatal(err)
	}
	token, err := os.ReadFile(testdata("hybrid-valid.jwt"))
	if err != nil {
		t.Fatal(err)
	}
	r := verifyToken(string(token), ed25519Pub, mldsaPub)
	if r.State != verify.StateValid {
		t.Fatalf("expected VALID for correct hybrid signature, got %s (error=%q)", r.State, r.Error)
	}
}

func TestVerifyToken_HybridWrongMLDSAKeyRejected(t *testing.T) {
	ed25519Pub, err := LoadEd25519SSHPublicKey(testdata("ed25519.pub"))
	if err != nil {
		t.Fatal(err)
	}
	wrongPub, err := LoadMLDSAPublicKeyPEM(testdata("wrong-mldsa.pub.pem"))
	if err != nil {
		t.Fatal(err)
	}
	token, err := os.ReadFile(testdata("hybrid-valid.jwt"))
	if err != nil {
		t.Fatal(err)
	}
	r := verifyToken(string(token), ed25519Pub, wrongPub)
	if r.State != verify.StateInvalid {
		t.Fatalf("expected INVALID for wrong ML-DSA key (tamper detection), got %s", r.State)
	}
}

func TestVerifyToken_MalformedToken(t *testing.T) {
	ed25519Pub, err := LoadEd25519SSHPublicKey(testdata("ed25519.pub"))
	if err != nil {
		t.Fatal(err)
	}
	r := verifyToken("not.a.jwt.at.all", ed25519Pub, nil)
	if r.State != verify.StateInvalid {
		t.Fatalf("expected INVALID for malformed token, got %s", r.State)
	}
}

func TestParseArgs(t *testing.T) {
	a, err := parseArgs([]string{"-token", "t.jwt"})
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if a.tokenPath != "t.jwt" || a.ed25519Path != "" || a.mldsaPath != "" || a.jsonOutput {
		t.Fatalf("unexpected parsed args: %+v", a)
	}

	if _, err := parseArgs([]string{"-ed25519-pub", "k.pub"}); err == nil {
		t.Fatal("expected error when -token is missing")
	}
	if _, err := parseArgs([]string{"-token", "t.jwt", "-ed25519-pub", "k.pub"}); err == nil {
		t.Fatal("expected error when only one half of the hybrid pair is set")
	}
	both, err := parseArgs([]string{"-token", "t.jwt", "-ed25519-pub", "k.pub", "-mldsa-pub", "m.pem"})
	if err != nil {
		t.Fatal(err)
	}
	if both.ed25519Path != "k.pub" || both.mldsaPath != "m.pem" {
		t.Fatalf("%+v", both)
	}
}

func TestEmbeddedTrustAnchorCrossSigns(t *testing.T) {
	report, err := embeddedCrossSignReport()
	if err != nil {
		t.Fatal(err)
	}
	if !report.AllOK() {
		t.Fatalf("%+v", report)
	}
}

func TestVerifyTokenHybridRequiredRejectsPlainEd25519(t *testing.T) {
	ed, err := LoadEd25519SSHPublicKey(testdata("ed25519.pub"))
	if err != nil {
		t.Fatal(err)
	}
	ml, err := LoadMLDSAPublicKeyPEM(testdata("mldsa.pub.pem"))
	if err != nil {
		t.Fatal(err)
	}
	token, err := os.ReadFile(testdata("plain-valid.jwt"))
	if err != nil {
		t.Fatal(err)
	}
	r := verifyTokenHybridRequired(string(token), ed, ml)
	if r.State != verify.StateInvalid || !strings.Contains(r.Error, "hybrid ML-DSA") {
		t.Fatalf("state=%s err=%q", r.State, r.Error)
	}
}

func TestVerifyTokenHybridRequiredAcceptsFixture(t *testing.T) {
	ed, err := LoadEd25519SSHPublicKey(testdata("ed25519.pub"))
	if err != nil {
		t.Fatal(err)
	}
	ml, err := LoadMLDSAPublicKeyPEM(testdata("mldsa.pub.pem"))
	if err != nil {
		t.Fatal(err)
	}
	token, err := os.ReadFile(testdata("hybrid-valid.jwt"))
	if err != nil {
		t.Fatal(err)
	}
	r := verifyTokenHybridRequired(string(token), ed, ml)
	if r.State != verify.StateValid {
		t.Fatalf("state=%s err=%q", r.State, r.Error)
	}
}
