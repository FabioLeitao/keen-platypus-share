// Command kp-license-check verifies a data-boar license/grant JWT against the
// embedded golden Ed25519 + ML-DSA-65 trust anchor (license-studio#48/#49).
// ML-DSA is mandatory in JWT mode. Caller-supplied public keys exist only in
// a -tags licensetest build; a release binary refuses -ed25519-pub,
// -mldsa-pub, and KP_LICENSE_TEST_PUBKEY_OVERRIDE.
//
// It is a verification primitive: it answers "is this token valid right now",
// nothing more. Sidecar dispatch (Sage/Ferret/Tortoise, KP#8) is not yet real;
// this tool exists so that plumbing can be built and tested against it ahead
// of that work landing.
package main

import (
	"crypto/ed25519"
	"crypto/mldsa"
	"fmt"
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"os"
	"strings"
	"time"

	"github.com/DataBoar/license-studio/pkg/verify"
)

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	args, err := parseArgs(os.Args[1:])
	if err != nil {
		mustExit(err)
	}

	if args.verifyCrossSign {
		if args.ed25519PKIXPath == "" {
			report, err := embeddedCrossSignReport()
			if err != nil {
				mustExit(err)
			}
			emitCrossSignReport(args.jsonOutput, report)
			return
		}
		runVerifyCrossSign(args)
		return
	}

	ed25519Pub, mldsaPub, err := resolveJWTTrust(args.ed25519Path, args.mldsaPath, getenvDefault)
	if err != nil {
		mustExit(err)
	}

	tokenRaw, err := os.ReadFile(args.tokenPath)
	if err != nil {
		mustExit(fmt.Errorf("read token %s: %w", args.tokenPath, err))
	}
	token := strings.TrimSpace(string(tokenRaw))

	result := verifyTokenHybridRequired(token, ed25519Pub, mldsaPub)

	if args.requireGrant != "" && result.State == verify.StateValid {
		if !hasGrant(result, args.requireGrant) {
			result.State = verify.StateInvalid
			result.Error = fmt.Sprintf("grants[%q] must be \"licensed\"", args.requireGrant)
		}
	}

	if args.jsonOutput {
		out, err := verify.FormatJSON(result)
		if err != nil {
			mustExit(fmt.Errorf("format result: %w", err))
		}
		fmt.Println(out)
	} else {
		printHuman(result)
	}

	os.Exit(verify.ExitCode(result.State))
}

// verifyToken calls verify.TokenWithMLDSA always: with mldsaPub nil, a token
// carrying no hybrid claim verifies exactly like plain Ed25519 (verify.Token).
// A token that DOES carry the hybrid claim while mldsaPub is nil is correctly
// rejected as invalid by license-studio itself (hybrid claim requires the key).
func verifyToken(token string, ed25519Pub ed25519.PublicKey, mldsaPub *mldsa.PublicKey) verify.Result {
	return verify.TokenWithMLDSA(token, ed25519Pub, mldsaPub, time.Now())
}

// hasGrant reports whether grants[bestial] is exactly "licensed".
// "full", empty, and any other shape are refused (#228).
func hasGrant(r verify.Result, bestial string) bool {
	grantsRaw, ok := r.Claims["grants"]
	if !ok {
		return false
	}
	grants, ok := grantsRaw.(map[string]any)
	if !ok {
		return false
	}
	v, ok := grants[bestial]
	if !ok {
		return false
	}
	s, ok := v.(string)
	return ok && s == "licensed"
}

func printHuman(r verify.Result) {
	fmt.Printf("state:   %s\n", r.State)
	if r.Sub != "" {
		fmt.Printf("sub:     %s\n", r.Sub)
	}
	if r.DBTier != "" {
		fmt.Printf("dbtier:  %s\n", r.DBTier)
	}
	if r.Exp != "" {
		fmt.Printf("exp:     %s\n", r.Exp)
	}
	if r.Error != "" {
		fmt.Printf("error:   %s\n", r.Error)
	}
}
