package main

import (
	"crypto/ed25519"
	"crypto/mldsa"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"os"
	"strings"
)

// The org's golden Ed25519 and ML-DSA-65 keys cross-sign each other so a
// verifier can confirm both belong to the same authority. Payload framing
// was determined empirically (2026-09-17) by testing candidates against the
// real signatures in ~/.keys/data-boar -- not assumed from either project's
// JWT conventions, which use different framing:
//   - Ed25519 sig (over the ML-DSA key) covers the raw ML-DSA-65 public key
//     encoding -- pem.Decode(golden-mldsa.pub).Bytes, i.e. mldsaPub.Bytes().
//   - ML-DSA sig (over the Ed25519 key) covers the full DER-encoded PKIX
//     SubjectPublicKeyInfo -- pem.Decode(license-pub-v1.pem).Bytes, NOT the
//     raw 32-byte key and NOT the OpenSSH form.

// LoadEd25519PKIXPublicKey reads an Ed25519 public key from standard PKIX PEM
// ("-----BEGIN PUBLIC KEY-----", SubjectPublicKeyInfo) -- the format license-
// pub-v1.pem uses, distinct from the OpenSSH form LoadEd25519SSHPublicKey
// reads. Returns the parsed key and the raw DER bytes (the cross-sign payload).
func LoadEd25519PKIXPublicKey(path string) (ed25519.PublicKey, []byte, error) {
	raw, err := os.ReadFile(path) //#nosec G304 -- key/license file path is operator/CLI-supplied; read-only parse
	if err != nil {
		return nil, nil, fmt.Errorf("ed25519 pkix: read %s: %w", path, err)
	}
	pub, der, err := ParseEd25519PKIXPublicKey(raw)
	if err != nil {
		return nil, nil, fmt.Errorf("ed25519 pkix: %s: %w", path, err)
	}
	return pub, der, nil
}

// ParseEd25519PKIXPublicKey parses a PKIX SubjectPublicKeyInfo PEM and returns
// the key plus the raw DER bytes (the ML-DSA cross-sign payload).
func ParseEd25519PKIXPublicKey(raw []byte) (ed25519.PublicKey, []byte, error) {
	blk, _ := pem.Decode(raw)
	if blk == nil {
		return nil, nil, fmt.Errorf("not PEM")
	}
	pub, err := x509.ParsePKIXPublicKey(blk.Bytes)
	if err != nil {
		return nil, nil, err
	}
	edPub, ok := pub.(ed25519.PublicKey)
	if !ok {
		return nil, nil, fmt.Errorf("not an Ed25519 key")
	}
	return edPub, blk.Bytes, nil
}

// LoadBase64SigFile reads a detached signature stored as a single base64
// (standard encoding) line, the format the org's golden cross-signatures use
// (golden-mldsa.pub.ed25519sig, license-pub-v1.pem.mldsasig) -- not the
// "-----BEGIN SSH SIGNATURE-----" PEM envelope used elsewhere in this project.
func LoadBase64SigFile(path string) ([]byte, error) {
	raw, err := os.ReadFile(path) //#nosec G304 -- key/license file path is operator/CLI-supplied; read-only parse
	if err != nil {
		return nil, fmt.Errorf("sig: read %s: %w", path, err)
	}
	sig, err := ParseBase64Sig(raw)
	if err != nil {
		return nil, fmt.Errorf("sig: %s: %w", path, err)
	}
	return sig, nil
}

// ParseBase64Sig decodes a single-line (or whitespace-stripped) standard base64 signature.
func ParseBase64Sig(raw []byte) ([]byte, error) {
	compact := strings.Join(strings.Fields(string(raw)), "")
	sig, err := base64.StdEncoding.DecodeString(compact)
	if err != nil {
		return nil, fmt.Errorf("bad base64: %w", err)
	}
	return sig, nil
}

// crossSignResult is one direction's outcome (Ed25519-signs-MLDSA or
// MLDSA-signs-Ed25519); crossSignReport carries both.
type crossSignResult struct {
	Label string `json:"label"`
	OK    bool   `json:"ok"`
	Err   string `json:"error,omitempty"`
}

type crossSignReport struct {
	Ed25519SignsMLDSA crossSignResult `json:"ed25519_signs_mldsa"`
	MLDSASignsEd25519 crossSignResult `json:"mldsa_signs_ed25519"`
}

func (r crossSignReport) AllOK() bool {
	return r.Ed25519SignsMLDSA.OK && r.MLDSASignsEd25519.OK
}

// runVerifyCrossSign is main's entry point for -verify-cross-sign: loads both
// golden keys and both detached signatures, verifies both directions, prints
// a report, and exits 0 only if both directions verify.
func runVerifyCrossSign(a cliArgs) {
	edPub, edDER, err := LoadEd25519PKIXPublicKey(a.ed25519PKIXPath)
	if err != nil {
		mustExit(err)
	}
	mldsaPub, err := LoadMLDSAPublicKeyPEM(a.mldsaPath)
	if err != nil {
		mustExit(err)
	}
	ed25519Sig, err := LoadBase64SigFile(a.ed25519SigPath)
	if err != nil {
		mustExit(err)
	}
	mldsaSig, err := LoadBase64SigFile(a.mldsaSigPath)
	if err != nil {
		mustExit(err)
	}

	report := verifyGoldenCrossSign(edPub, edDER, mldsaPub, ed25519Sig, mldsaSig)

	emitCrossSignReport(a.jsonOutput, report)
}

func emitCrossSignReport(jsonOutput bool, report crossSignReport) {
	if jsonOutput {
		out, err := json.Marshal(report)
		if err != nil {
			mustExit(fmt.Errorf("format cross-sign report: %w", err))
		}
		fmt.Println(string(out))
	} else {
		printCrossSignHuman(report)
	}
	if !report.AllOK() {
		os.Exit(1)
	}
}

func printCrossSignHuman(r crossSignReport) {
	print1 := func(res crossSignResult) {
		if res.OK {
			fmt.Printf("OK    %s\n", res.Label)
		} else {
			fmt.Printf("FAIL  %s: %s\n", res.Label, res.Err)
		}
	}
	print1(r.Ed25519SignsMLDSA)
	print1(r.MLDSASignsEd25519)
}

// verifyGoldenCrossSign checks both directions of the golden-key cross-sign.
func verifyGoldenCrossSign(edPub ed25519.PublicKey, edDER []byte, mldsaPub *mldsa.PublicKey, ed25519OverMLDSASig, mldsaOverEd25519Sig []byte) crossSignReport {
	var report crossSignReport

	report.Ed25519SignsMLDSA.Label = "Ed25519 signs ML-DSA-65 pubkey"
	if ed25519.Verify(edPub, mldsaPub.Bytes(), ed25519OverMLDSASig) {
		report.Ed25519SignsMLDSA.OK = true
	} else {
		report.Ed25519SignsMLDSA.Err = "signature does not verify"
	}

	report.MLDSASignsEd25519.Label = "ML-DSA-65 signs Ed25519 pubkey (PKIX DER)"
	if err := mldsa.Verify(mldsaPub, edDER, mldsaOverEd25519Sig, &mldsa.Options{}); err != nil {
		report.MLDSASignsEd25519.Err = err.Error()
	} else {
		report.MLDSASignsEd25519.OK = true
	}

	return report
}
