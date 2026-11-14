package main

import (
	"fmt"
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"io"
	"os"
)

func usage(w io.Writer) {
	fmt.Fprintln(w, "usage: kp-release-verify --install-dir DIR --provenance FILE")
	fmt.Fprintln(w, "       Verify release artifact digests from local provenance JSON (offline, no network).")
}

func runCLI(args []string, stdout, stderr io.Writer) int {
	installDir, provenance, err := parseArgs(args)
	if err != nil {
		if err.Error() == "help" {
			usage(stdout)
			return 0
		}
		fmt.Fprintf(stderr, "kp-release-verify: %v\n", err)
		usage(stderr)
		return 2
	}
	if err := VerifyInstallDir(installDir, provenance); err != nil {
		fmt.Fprintf(stderr, "%v\n", err)
		return 1
	}
	fmt.Fprintln(stderr, "kp-release-verify: OK")
	return 0
}

func parseArgs(args []string) (installDir, provenance string, err error) {
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "-h", "--help":
			return "", "", fmt.Errorf("help")
		case "--install-dir":
			i++
			if i >= len(args) {
				return "", "", fmt.Errorf("--install-dir requires a value")
			}
			installDir = args[i]
		case "--provenance":
			i++
			if i >= len(args) {
				return "", "", fmt.Errorf("--provenance requires a value")
			}
			provenance = args[i]
		default:
			return "", "", fmt.Errorf("unknown argument %q", args[i])
		}
	}
	if installDir == "" || provenance == "" {
		return "", "", fmt.Errorf("--install-dir and --provenance are required")
	}
	return installDir, provenance, nil
}

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	os.Exit(runCLI(os.Args[1:], os.Stdout, os.Stderr))
}
