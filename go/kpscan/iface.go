package kpscan

import (
	"runtime"
	"strings"
)

// CaptureIface is the interface that reaches target. "any" exists on Linux only; the BSDs and
// macOS have no ip(8) and answer through route(8). "" means unknown.
func CaptureIface(target string) string {
	argv, key := []string{"ip", "-o", "route", "get", target}, "dev"
	if runtime.GOOS != "linux" {
		argv, key = []string{"route", "-n", "get", target}, "interface:"
	}
	out, _ := RunArgv(argv, 5, nil)
	fields := strings.Fields(string(out))
	for i, f := range fields {
		if f == key && i+1 < len(fields) {
			return fields[i+1]
		}
	}
	return ""
}
