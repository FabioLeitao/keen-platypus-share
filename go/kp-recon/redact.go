package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
)

func isExecutableFile(path string) bool {
	st, err := os.Stat(path) //#nosec G703 -- path is the KP-resolved redact binary (os.Executable-derived), not user input
	if err != nil || st.IsDir() {
		return false
	}
	return st.Mode()&0o111 != 0
}

// resolveRedactBin mirrors bin/kp-recon: PATH first, then a sibling of this
// executable. During coexistence the Go binary lives under go/kp-recon/, so we
// also try ../../bin/kp-redact relative to the executable.
func resolveRedactBin(exePath string) (string, error) {
	if p, err := exec.LookPath("kp-redact"); err == nil && isExecutableFile(p) {
		return p, nil
	}
	dir := filepath.Dir(exePath)
	candidates := []string{
		filepath.Join(dir, "kp-redact"),
		filepath.Join(dir, "..", "..", "bin", "kp-redact"),
	}
	var last string
	for _, c := range candidates {
		abs, err := filepath.Abs(c)
		if err != nil {
			continue
		}
		last = abs
		if isExecutableFile(abs) {
			return abs, nil
		}
	}
	if last == "" {
		last = filepath.Join(dir, "kp-redact")
	}
	return "", fmt.Errorf("kp-recon: ERRO: kp-redact ausente em %s — abortando", last)
}
