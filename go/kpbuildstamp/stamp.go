// Package kpbuildstamp prints the commit embedded by scripts/build-native-bins.sh.
// The build sets Commit and Dirty with -ldflags -X. A bare go build leaves them unknown.
package kpbuildstamp

import (
	"fmt"
	"os"
	"strings"
)

// Commit and Dirty are the build stamp. scripts/build-native-bins.sh sets them.
var (
	Commit = "unknown"
	Dirty  = "false"
)

// Line is the stdout of a bare --version.
func Line() string {
	commit := Commit
	if commit == "" {
		commit = "unknown"
	}
	dirty := "false"
	if Dirty == "true" {
		dirty = "true"
	}
	if commit == "unknown" {
		dirty = "unknown"
	}
	return "kp-build " + commit + " dirty=" + dirty
}

// WantsStamp reports a bare --version. A following operand is not this stamp:
// kp-cve-lookup --version 9.6p1 is a product version.
func WantsStamp(args []string) bool {
	for i, a := range args {
		if a != "--version" {
			continue
		}
		if i+1 < len(args) {
			next := args[i+1]
			if next != "" && !strings.HasPrefix(next, "-") {
				continue
			}
		}
		return true
	}
	return false
}

// ExitIfRequested prints Line and exits 0 when WantsStamp is true.
func ExitIfRequested(args []string) {
	if WantsStamp(args) {
		fmt.Println(Line())
		os.Exit(0)
	}
}
