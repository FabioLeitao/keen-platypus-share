package main

import (
	"fmt"
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"os"
)

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	os.Exit(run(os.Args))
}

func run(args []string) int {
	if len(args) < 2 || args[1] == "" {
		fmt.Fprintln(os.Stderr, "uso: kp-recon <target-único>")
		return 1
	}
	target := args[1]
	if target == "--help" || target == "-h" {
		fmt.Fprintln(os.Stderr, "uso: kp-recon <target-único>")
		fmt.Fprintln(os.Stderr, "RDAP e nmap de um único host autorizado. Faixa, CIDR, lista e wildcard são recusados.")
		return 0
	}
	if !ValidateSingleTarget(target) {
		return 1
	}
	fmt.Fprintf(os.Stderr, "kp-recon: alvo validado = %s (único, sem CIDR/wildcard/lista)\n", target)

	exe, err := os.Executable()
	if err != nil {
		exe = args[0]
	}
	redact, err := resolveRedactBin(exe)
	if err != nil {
		fmt.Fprintln(os.Stderr, err.Error())
		return 1
	}

	fmt.Printf("=== kp-recon (blue-team): %s ===\n\n", target)
	if err := runRDAP(target, rdapTimeoutSeconds(), redact); err != nil {
		return 1
	}
	timeout := nmapTimeoutSeconds()
	if err := runNmap(target, timeout, redact); err != nil {
		return 1
	}
	fmt.Printf("\n=== kp-recon: fim (alvo único: %s) ===\n", target)
	return 0
}
