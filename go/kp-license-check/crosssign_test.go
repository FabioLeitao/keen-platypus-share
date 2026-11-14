package main

import "testing"

// Fixtures under testdata/{ed25519.pkix.pem,cross-ed25519.sig,cross-mldsa.sig}
// were minted for this suite only, from the same throwaway keypair as the JWT
// fixtures (testdata/{ed25519.pub,mldsa.pub.pem}) -- never the org's golden
// keys. The payload framing (Ed25519 signs mldsaPub.Bytes(); ML-DSA signs the
// full PKIX DER of the Ed25519 key) was determined empirically against the
// real golden cross-signatures in ~/.keys/data-boar before writing this code.

func TestVerifyGoldenCrossSign_BothDirectionsValid(t *testing.T) {
	edPub, edDER, err := LoadEd25519PKIXPublicKey(testdata("ed25519.pkix.pem"))
	if err != nil {
		t.Fatal(err)
	}
	mldsaPub, err := LoadMLDSAPublicKeyPEM(testdata("mldsa.pub.pem"))
	if err != nil {
		t.Fatal(err)
	}
	edSig, err := LoadBase64SigFile(testdata("cross-ed25519.sig"))
	if err != nil {
		t.Fatal(err)
	}
	mldsaSig, err := LoadBase64SigFile(testdata("cross-mldsa.sig"))
	if err != nil {
		t.Fatal(err)
	}

	report := verifyGoldenCrossSign(edPub, edDER, mldsaPub, edSig, mldsaSig)
	if !report.AllOK() {
		t.Fatalf("expected both directions to verify, got %+v", report)
	}
}

func TestVerifyGoldenCrossSign_WrongEd25519SigRejected(t *testing.T) {
	edPub, edDER, err := LoadEd25519PKIXPublicKey(testdata("ed25519.pkix.pem"))
	if err != nil {
		t.Fatal(err)
	}
	mldsaPub, err := LoadMLDSAPublicKeyPEM(testdata("mldsa.pub.pem"))
	if err != nil {
		t.Fatal(err)
	}
	// A signature from a DIFFERENT (throwaway) key must not verify against
	// this test key -- proves the check actually discriminates, hermetically.
	wrongEdSig, err := LoadBase64SigFile(testdata("cross-ed25519-wrongkey.sig"))
	if err != nil {
		t.Fatal(err)
	}
	mldsaSig, err := LoadBase64SigFile(testdata("cross-mldsa.sig"))
	if err != nil {
		t.Fatal(err)
	}

	report := verifyGoldenCrossSign(edPub, edDER, mldsaPub, wrongEdSig, mldsaSig)
	if report.Ed25519SignsMLDSA.OK {
		t.Fatal("expected Ed25519 direction to be rejected for a signature from a different key")
	}
	if !report.MLDSASignsEd25519.OK {
		t.Fatal("ML-DSA direction should still verify independently")
	}
	if report.AllOK() {
		t.Fatal("AllOK must be false when one direction fails")
	}
}

func TestLoadEd25519PKIXPublicKey(t *testing.T) {
	pub, der, err := LoadEd25519PKIXPublicKey(testdata("ed25519.pkix.pem"))
	if err != nil {
		t.Fatal(err)
	}
	if len(pub) != 32 {
		t.Fatalf("expected 32-byte key, got %d", len(pub))
	}
	if len(der) == 0 {
		t.Fatal("expected non-empty DER bytes")
	}
}

func TestLoadBase64SigFile_Errors(t *testing.T) {
	if _, err := LoadBase64SigFile("/nonexistent/path"); err == nil {
		t.Fatal("expected error for missing file")
	}
}
