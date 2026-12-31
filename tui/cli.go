package main

import (
	"fmt"
	"io"
)

// runCLI answers a help request or opens the interface, and returns the exit code.
// Help goes to stderr, as docs/man/kp-tui.1 states.
func runCLI(args []string, stderr io.Writer, open func() error) int {
	if len(args) > 0 {
		code := 0
		if len(args) > 1 || (args[0] != "--help" && args[0] != "-h") {
			fmt.Fprintf(stderr, "kp-tui: argumento não reconhecido: %q\n", args)
			code = 2
		}
		fmt.Fprintln(stderr, "uso: kp-tui")
		fmt.Fprintln(stderr, "Abre a interface de recon e code review no terminal. Não recebe argumentos.")
		return code
	}
	if err := open(); err != nil {
		fmt.Fprintln(stderr, "kp-tui: erro:", err)
		return 1
	}
	return 0
}
