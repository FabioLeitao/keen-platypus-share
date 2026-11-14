package kpadapter

import (
	"os"
	"path/filepath"
	"strings"
)

const defaultScannerPath = "/usr/local/bin:/usr/bin:/bin"

var scannerEnvForced = []string{
	"GIT_CONFIG_GLOBAL=/dev/null",
	"GIT_CONFIG_NOSYSTEM=1",
	"LC_ALL=C",
}

// scrubbedEnv builds a deny-by-default environment for untrusted-repo scanner subprocesses.
// extra contains adapter-declared name=value pairs (merged last, overriding allowlist copies).
func scrubbedEnv(extra []string) []string {
	allowed := make(map[string]string)
	for _, kv := range os.Environ() {
		name, _, ok := splitEnvKV(kv)
		if !ok {
			continue
		}
		if envNameAllowed(name) {
			allowed[name] = kv
		}
	}
	if kv, ok := allowed["PATH"]; ok {
		_, val, _ := splitEnvKV(kv)
		allowed["PATH"] = "PATH=" + sanitizePathEnv(val)
	}
	for _, kv := range extra {
		name, _, ok := splitEnvKV(kv)
		if !ok {
			continue
		}
		allowed[name] = kv
	}
	for _, kv := range scannerEnvForced {
		name, _, ok := splitEnvKV(kv)
		if !ok {
			continue
		}
		allowed[name] = kv
	}
	out := make([]string, 0, len(allowed))
	for _, kv := range allowed {
		out = append(out, kv)
	}
	return out
}

func sanitizePathEnv(pathEnv string) string {
	parts := strings.Split(pathEnv, string(os.PathListSeparator))
	abs := make([]string, 0, len(parts))
	for _, p := range parts {
		p = strings.TrimSpace(p)
		if p == "" {
			continue
		}
		if !filepath.IsAbs(p) {
			continue
		}
		abs = append(abs, p)
	}
	if len(abs) == 0 {
		return defaultScannerPath
	}
	return strings.Join(abs, string(os.PathListSeparator))
}

func splitEnvKV(kv string) (name, value string, ok bool) {
	i := strings.IndexByte(kv, '=')
	if i < 0 {
		return "", "", false
	}
	return kv[:i], kv[i+1:], true
}

func envNameAllowed(name string) bool {
	switch name {
	case "PATH", "HOME", "TMPDIR", "TZ", "LANG":
		return true
	}
	if strings.HasPrefix(name, "LC_") {
		return true
	}
	return false
}
