package main

import (
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"os"
)

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	os.Exit(runValidate(os.Args[1:], os.Stdin, os.Stdout, os.Stderr))
}
