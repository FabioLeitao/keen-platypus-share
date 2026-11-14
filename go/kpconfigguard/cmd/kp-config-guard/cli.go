package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"

	"github.com/DataBoar/keen-platypus/go/kpconfigguard"
)

func usage(w io.Writer) {
	fmt.Fprintln(w, "usage: kp-config-guard --diff-json <file> --out <file>")
	fmt.Fprintln(w, "       Trust-model-B detector: scanner config changes and suppression markers on added lines (#271).")
}

func run(args []string, stdout, stderr io.Writer) int {
	if len(args) == 0 {
		usage(stderr)
		return 2
	}
	if args[0] == "-h" || args[0] == "--help" {
		usage(stderr)
		return 0
	}
	var diffPath, outPath string
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "--diff-json":
			if i+1 >= len(args) {
				fmt.Fprintln(stderr, "kp-config-guard: missing value for --diff-json")
				return 2
			}
			diffPath = args[i+1]
			i++
		case "--out":
			if i+1 >= len(args) {
				fmt.Fprintln(stderr, "kp-config-guard: missing value for --out")
				return 2
			}
			outPath = args[i+1]
			i++
		default:
			usage(stderr)
			return 2
		}
	}
	if diffPath == "" || outPath == "" {
		usage(stderr)
		return 2
	}
	f, err := os.Open(diffPath) //#nosec G304,G703 -- operator-supplied CLI path (--diff/--out); diff CONTENT is treated as untrusted by the parser, the PATH is operator input
	if err != nil {
		fmt.Fprintf(stderr, "kp-config-guard: %v\n", err)
		return 2
	}
	defer f.Close()
	in, err := kpconfigguard.ParseDiffInput(f)
	if err != nil {
		fmt.Fprintf(stderr, "kp-config-guard: %v\n", err)
		if errors.Is(err, kpconfigguard.ErrIncomplete) {
			return 4
		}
		return 2
	}
	out := kpconfigguard.Analyze(in)
	payload, err := json.MarshalIndent(out, "", "  ")
	if err != nil {
		fmt.Fprintf(stderr, "kp-config-guard: %v\n", err)
		return 2
	}
	payload = append(payload, '\n')
	if err := os.WriteFile(outPath, payload, 0o600); err != nil { //#nosec G703 -- operator-supplied CLI path (--diff/--out); diff CONTENT is treated as untrusted by the parser, the PATH is operator input
		fmt.Fprintf(stderr, "kp-config-guard: %v\n", err)
		return 2
	}
	return 0
}
