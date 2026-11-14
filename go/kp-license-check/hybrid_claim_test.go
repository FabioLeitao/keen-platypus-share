package main

import (
	"crypto/ed25519"
	"crypto/mldsa"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"os"
	"testing"
	"time"

	"github.com/DataBoar/license-studio/pkg/verify"
)

func signTestEd25519JWT(t *testing.T, priv ed25519.PrivateKey, claims map[string]any) string {
	t.Helper()
	header := base64.RawURLEncoding.EncodeToString([]byte(`{"alg":"EdDSA","typ":"JWT"}`))
	payload, err := json.Marshal(claims)
	if err != nil {
		t.Fatal(err)
	}
	payloadB64 := base64.RawURLEncoding.EncodeToString(payload)
	signing := header + "." + payloadB64
	sig := ed25519.Sign(priv, []byte(signing))
	return signing + "." + base64.RawURLEncoding.EncodeToString(sig)
}

func TestVerifyTokenHybridRequiredRejectsNonStringMLDSAClaim(t *testing.T) {
	edPub, edPriv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	mldsaPriv, err := mldsa.GenerateKey(mldsa.MLDSA65())
	if err != nil {
		t.Fatal(err)
	}
	exp := time.Now().Add(time.Hour).Unix()
	base := map[string]any{"sub": "forged", "exp": exp}

	for _, tc := range []struct {
		name string
		raw  any
	}{
		{"null", nil},
		{"empty", ""},
		{"number", 123},
		{"bool", true},
		{"object", map[string]any{}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			claims := map[string]any{"sub": base["sub"], "exp": base["exp"], verify.ClaimMLDSASig: tc.raw}
			tok := signTestEd25519JWT(t, edPriv, claims)
			r := verifyTokenHybridRequired(tok, edPub, mldsaPriv.PublicKey())
			if r.State != verify.StateInvalid {
				t.Fatalf("dbmldsa_sig %s: want INVALID, got %+v", tc.name, r)
			}
		})
	}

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
	if r := verifyTokenHybridRequired(string(token), ed, ml); r.State != verify.StateValid {
		t.Fatalf("hybrid fixture: want VALID, got %+v", r)
	}
}
