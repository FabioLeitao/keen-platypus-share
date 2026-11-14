package kpadapter

import (
	"os"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func osMkdirTempVersion() (string, error) {
	return os.MkdirTemp("", "kp-tool-version-*")
}

func osRemoveAll(dir string) {
	_ = os.RemoveAll(dir)
}

// sanitizeToolVersionBanner keeps printable ASCII for receipt tools[].version validation.
func sanitizeToolVersionBanner(line string) string {
	line = stripANSI(line)
	var b strings.Builder
	for _, r := range line {
		if r < 0x20 || r > 0x7e {
			continue
		}
		b.WriteRune(r)
	}
	out := strings.TrimSpace(b.String())
	if len(out) > kpreceipt.MaxLenToolVersion {
		out = out[:kpreceipt.MaxLenToolVersion]
	}
	return out
}

func stripANSI(s string) string {
	var b strings.Builder
	b.Grow(len(s))
	esc := false
	for i := 0; i < len(s); i++ {
		if esc {
			if s[i] == 'm' {
				esc = false
			}
			continue
		}
		if s[i] == '\x1b' {
			esc = true
			continue
		}
		b.WriteByte(s[i])
	}
	return b.String()
}
