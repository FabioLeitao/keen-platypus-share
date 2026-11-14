package main

import (
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"os"
)

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	os.Exit(runTemplateScan(os.Args[1:], os.Args[0], os.Stdout, os.Stderr))
}
