package main

import (
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"os"

	kpcodesecurity "github.com/DataBoar/keen-platypus/go/kp-code-security"
)

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	os.Exit(kpcodesecurity.RunCLI(os.Args[1:], os.Stdout, os.Stderr))
}
