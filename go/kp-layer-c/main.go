package main

import (
	"encoding/json"
	"fmt"
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"io"
	"os"
	"strings"
)

func usage() {
	fmt.Fprintln(os.Stderr, `uso: kp-layer-c [--target HOST] [--fingerprint FILE] [findings.json]

Stage 4.5 Layer C (ADR-0006): mechanical flags only, zero LLM, never a verdict.
Reads a security-finding envelope (or {"findings":[...]}) from a file or stdin.
Exit: 0 classified, 2 usage, 3 JSON inválido.`)
}

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	os.Exit(run(os.Args[1:], os.Stdin, os.Stdout, os.Stderr))
}

func run(args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	target := ""
	fpPath := ""
	jsonPath := ""
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "-h", "--help":
			usage()
			return 0
		case "--target":
			if i+1 >= len(args) {
				fmt.Fprintln(stderr, "kp-layer-c: --target exige HOST")
				return 2
			}
			i++
			target = args[i]
		case "--fingerprint":
			if i+1 >= len(args) {
				fmt.Fprintln(stderr, "kp-layer-c: --fingerprint exige FILE")
				return 2
			}
			i++
			fpPath = args[i]
		case "--":
			continue
		default:
			if strings.HasPrefix(args[i], "-") {
				fmt.Fprintf(stderr, "kp-layer-c: opção desconhecida: %s\n", args[i])
				usage()
				return 2
			}
			if jsonPath != "" {
				fmt.Fprintln(stderr, "kp-layer-c: um único arquivo de findings")
				return 2
			}
			jsonPath = args[i]
		}
	}

	raw, err := readInput(jsonPath, stdin)
	if err != nil {
		fmt.Fprintf(stderr, "kp-layer-c: %v\n", err)
		return 3
	}
	env, err := parseEnvelope(raw)
	if err != nil {
		fmt.Fprintf(stderr, "kp-layer-c: JSON inválido: %v\n", err)
		return 3
	}
	if len(env.Findings) == 0 {
		fmt.Fprintln(stderr, "kp-layer-c: nenhum finding (lista vazia)")
		return 3
	}

	sibling := ""
	if fpPath != "" {
		b, err := os.ReadFile(fpPath) //#nosec G703 -- operator/CLI-supplied path; read-only
		if err != nil {
			fmt.Fprintf(stderr, "kp-layer-c: fingerprint: %v\n", err)
			return 3
		}
		sibling = string(b)
	}

	report := LayerCReport{Tool: "kp-layer-c", Target: target, Findings: make([]LayerCResult, 0, len(env.Findings))}
	for _, f := range env.Findings {
		report.Findings = append(report.Findings, classifyFinding(f, target, sibling))
	}
	enc := json.NewEncoder(stdout)
	enc.SetIndent("", "  ")
	if err := enc.Encode(report); err != nil {
		fmt.Fprintf(stderr, "kp-layer-c: encode: %v\n", err)
		return 1
	}
	return 0
}

func readInput(path string, stdin io.Reader) ([]byte, error) {
	if path == "" || path == "-" {
		return io.ReadAll(stdin)
	}
	return os.ReadFile(path) //#nosec G703,G304 -- operator/CLI-supplied path; read-only
}

func parseEnvelope(raw []byte) (Envelope, error) {
	raw = []byte(strings.TrimSpace(string(raw)))
	var env Envelope
	if err := json.Unmarshal(raw, &env); err != nil {
		return Envelope{}, err
	}
	if len(env.Findings) > 0 {
		return env, nil
	}
	// Single finding object
	var one Finding
	if err := json.Unmarshal(raw, &one); err == nil && (one.FindingID != "" || one.Message != "") {
		env.Findings = []Finding{one}
		return env, nil
	}
	return env, nil
}
