package main

import (
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"os"
)

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}
