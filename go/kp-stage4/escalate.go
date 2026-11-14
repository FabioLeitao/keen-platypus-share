package main

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"strings"
)

// maybeEscalate offers a kp-striker handoff and runs it only after an explicit
// --confirm-escalate. A grounded finding is one CVE id that already appears in
// the lookup and in the scan text. Confirmation does not invent that id.
func maybeEscalate(opt options, findings []stage4Finding, cveText, reconText, vulnText string) int {
	if hasGrounded(findings) {
		fmt.Fprintln(os.Stderr, "kp-stage4: a CVE id appears in the lookup and in the scan text. Stage 5 is not the default. Re-run with --confirm-escalate --target HOST to pass this context to kp-striker as --dast.")
	}
	if !opt.confirm {
		return 0
	}
	if !hasGrounded(findings) {
		fmt.Fprintln(os.Stderr, "kp-stage4: --confirm-escalate does not create a grounded CVE. kp-striker was not started.")
		return 2
	}
	if opt.target == "" || strings.HasPrefix(opt.target, "-") || strings.ContainsAny(opt.target, " \t") {
		fmt.Fprintln(os.Stderr, "kp-stage4: --confirm-escalate requires one --target")
		return 2
	}
	ammo, err := writeAmmo(cveText, reconText, vulnText, findings)
	if err != nil {
		fmt.Fprintf(os.Stderr, "kp-stage4: %v\n", err)
		return 1
	}
	bin := os.Getenv("KP_STRIKER_BIN")
	if bin == "" {
		bin = "kp-striker"
	}
	cmd := exec.Command(bin, opt.target, "--dast", ammo) //#nosec G204 G702 -- target validated above: non-empty, no leading hyphen, no whitespace; bin is KP_STRIKER_BIN or the fixed name
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	err = cmd.Run()
	if rmErr := os.Remove(ammo); rmErr != nil {
		fmt.Fprintf(os.Stderr, "kp-stage4: %v\n", rmErr)
	}
	if err != nil {
		if ee, ok := err.(*exec.ExitError); ok {
			return ee.ExitCode()
		}
		fmt.Fprintf(os.Stderr, "kp-stage4: %v\n", err)
		return 1
	}
	return 0
}

func writeAmmo(cveText, reconText, vulnText string, findings []stage4Finding) (string, error) {
	doc, err := json.MarshalIndent(findings, "", "  ")
	if err != nil {
		return "", err
	}
	f, err := os.CreateTemp("", "kp-stage4-dast-*.txt")
	if err != nil {
		return "", err
	}
	defer f.Close()
	body := strings.Join([]string{
		"# kp-stage4 dast ammo",
		"## cve",
		cveText,
		"## recon",
		reconText,
		"## vuln",
		vulnText,
		"## findings",
		string(doc),
		"",
	}, "\n")
	if _, err := f.WriteString(body); err != nil {
		return "", err
	}
	return f.Name(), nil
}
