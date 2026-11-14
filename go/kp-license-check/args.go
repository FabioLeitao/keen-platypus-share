package main

import (
	"flag"
	"fmt"
	"os"
)

type cliArgs struct {
	tokenPath   string
	ed25519Path string
	mldsaPath   string // optional; empty means hybrid (ML-DSA) verification is skipped
	jsonOutput  bool

	verifyCrossSign bool   // alternate mode: verify golden-key cross-sign instead of a JWT
	ed25519PKIXPath string // PKIX PEM form of the Ed25519 pubkey (cross-sign payload)
	ed25519SigPath  string // Ed25519 sig over the ML-DSA pubkey bytes
	mldsaSigPath    string // ML-DSA sig over the Ed25519 PKIX DER bytes

	requireGrant string // JWT mode: bestial key that must have a non-empty grants[] entry
}

func parseArgs(argv []string) (cliArgs, error) {
	fs := flag.NewFlagSet("kp-license-check", flag.ContinueOnError)
	var a cliArgs
	fs.StringVar(&a.tokenPath, "token", "", "path to the license/grant JWT file (required unless -verify-cross-sign)")
	fs.StringVar(&a.ed25519Path, "ed25519-pub", "", "refused in a release build; OpenSSH Ed25519 public key exists only with -tags licensetest plus "+LicenseTestPubkeyOverrideEnv+"=1")
	fs.StringVar(&a.mldsaPath, "mldsa-pub", "", "refused in a release build; ML-DSA-65 public key PEM exists only with -tags licensetest plus "+LicenseTestPubkeyOverrideEnv+"=1, together with -ed25519-pub")
	fs.BoolVar(&a.jsonOutput, "json", false, "print the result as JSON (verify.FormatJSON)")
	fs.StringVar(&a.requireGrant, "require-grant", "", "JWT mode: require claims.grants[<bestial>] to be exactly \"licensed\" (e.g. -require-grant keen-platypus)")

	fs.BoolVar(&a.verifyCrossSign, "verify-cross-sign", false, "alternate mode: verify the golden Ed25519/ML-DSA-65 keys cross-sign each other, instead of verifying a JWT")
	fs.StringVar(&a.ed25519PKIXPath, "ed25519-pkix-pub", "", "path to the Ed25519 public key, PKIX PEM form (required for -verify-cross-sign)")
	fs.StringVar(&a.ed25519SigPath, "ed25519-sig", "", "path to the Ed25519 signature over the ML-DSA pubkey, base64 (required for -verify-cross-sign)")
	fs.StringVar(&a.mldsaSigPath, "mldsa-sig", "", "path to the ML-DSA signature over the Ed25519 PKIX pubkey, base64 (required for -verify-cross-sign)")

	fs.Usage = func() {
		fmt.Fprintf(fs.Output(), "kp-license-check -- verify a data-boar license/grant JWT against the embedded hybrid trust anchor (Ed25519 + ML-DSA-65)\n\n")
		fmt.Fprintf(fs.Output(), "Usage:\n  kp-license-check -token <file> [-require-grant <bestial>] [-json]\n")
		fmt.Fprintf(fs.Output(), "  kp-license-check -verify-cross-sign\n")
		fmt.Fprintf(fs.Output(), "  kp-license-check -verify-cross-sign -ed25519-pkix-pub <file> -mldsa-pub <file> -ed25519-sig <file> -mldsa-sig <file>\n\n")
		fmt.Fprintf(fs.Output(), "Release builds verify only the embedded trust anchor. -ed25519-pub, -mldsa-pub, and %s are refused; they exist only in a -tags licensetest build.\n\n", LicenseTestPubkeyOverrideEnv)
		fs.PrintDefaults()
	}
	if err := fs.Parse(argv); err != nil {
		return cliArgs{}, err
	}

	if a.verifyCrossSign {
		supplied := a.ed25519PKIXPath != "" || a.mldsaPath != "" || a.ed25519SigPath != "" || a.mldsaSigPath != ""
		if !supplied {
			return a, nil
		}
		if a.ed25519PKIXPath == "" {
			return cliArgs{}, fmt.Errorf("-ed25519-pkix-pub is required with -verify-cross-sign")
		}
		if a.mldsaPath == "" {
			return cliArgs{}, fmt.Errorf("-mldsa-pub is required with -verify-cross-sign")
		}
		if a.ed25519SigPath == "" {
			return cliArgs{}, fmt.Errorf("-ed25519-sig is required with -verify-cross-sign")
		}
		if a.mldsaSigPath == "" {
			return cliArgs{}, fmt.Errorf("-mldsa-sig is required with -verify-cross-sign")
		}
		return a, nil
	}

	if a.tokenPath == "" {
		return cliArgs{}, fmt.Errorf("-token is required")
	}
	if (a.ed25519Path == "") != (a.mldsaPath == "") {
		return cliArgs{}, fmt.Errorf("hybrid public-key pair incomplete: -ed25519-pub and -mldsa-pub are both required when either is set")
	}
	return a, nil
}

func mustExit(err error) {
	fmt.Fprintln(os.Stderr, "kp-license-check:", err)
	os.Exit(1)
}
