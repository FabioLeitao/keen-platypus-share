package main

import (
	"fmt"
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"io"
	"os"
)

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	ignoreSigPipe()
	os.Exit(run(os.Stdin, os.Stdout, os.Stderr))
}

func run(in io.Reader, out, errw io.Writer) int {
	if err := redactStream(in, out); err != nil {
		if isBrokenPipe(err) {
			return 0
		}
		fmt.Fprintf(errw, "kp-redact: %v\n", err)
		return 1
	}
	return 0
}
