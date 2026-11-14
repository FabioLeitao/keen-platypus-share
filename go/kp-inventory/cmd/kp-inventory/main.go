package main

import (
	"fmt"
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"io"
	"os"

	"github.com/DataBoar/keen-platypus/go/kp-inventory"
)

func usage(w io.Writer) {
	fmt.Fprintln(w, "usage: kp-inventory <repo-root>")
	fmt.Fprintln(w, "       Repo file inventory for code-security (not network kp-recon). Read-only; never runs project code.")
}

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	if len(args) == 1 && (args[0] == "-h" || args[0] == "--help") {
		usage(stderr)
		return 0
	}
	if len(args) != 1 {
		usage(stderr)
		return 2
	}
	doc, err := kpinventory.Inventory(args[0])
	if err != nil {
		fmt.Fprintf(stderr, "kp-inventory: %v\n", err)
		return 1
	}
	out, err := kpinventory.MarshalCanonical(doc)
	if err != nil {
		fmt.Fprintf(stderr, "kp-inventory: %v\n", err)
		return 1
	}
	if _, err := stdout.Write(out); err != nil {
		fmt.Fprintf(stderr, "kp-inventory: %v\n", err)
		return 1
	}
	return 0
}
