package kpadapter

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpprivacy"
)

// ToolResolver resolves an adapter binary to an absolute host path (#229 hook point).
type ToolResolver interface {
	Resolve(adapterName string) (absPath string, digest string, err error)
}

// mapResolver is a test-only ToolResolver.
type mapResolver map[string]string

func (m mapResolver) Resolve(adapterName string) (string, string, error) {
	p, ok := m[adapterName]
	if !ok || p == "" {
		return "", "", fmt.Errorf("kp-adapter: %q not on PATH", adapterName)
	}
	return p, "", nil
}

// LookPathResolver uses exec.LookPath and optional SHA-256 of the binary bytes.
type LookPathResolver struct {
	LookPath func(file string) (string, error)
}

// NewLookPathResolver returns a production resolver using exec.LookPath.
func NewLookPathResolver() LookPathResolver {
	return LookPathResolver{LookPath: exec.LookPath}
}

func (r LookPathResolver) Resolve(adapterName string) (string, string, error) {
	if adapterName == kpprivacy.ToolName {
		if override := strings.TrimSpace(os.Getenv(kpprivacy.EnvDataBoarBin)); override != "" {
			abs, err := filepath.Abs(override)
			if err != nil {
				return "", "", err
			}
			if _, err := os.Stat(abs); err != nil { //#nosec G703 -- abs is the operator-supplied tool override (env), Stat before use
				return "", "", err
			}
			digest, err := fileSHA256Hex(abs)
			if err != nil {
				return abs, "", nil
			}
			return abs, digest, nil
		}
	}
	look := r.LookPath
	if look == nil {
		look = exec.LookPath
	}
	path, err := look(adapterName)
	if err != nil {
		return "", "", err
	}
	digest, err := fileSHA256Hex(path)
	if err != nil {
		return path, "", nil
	}
	return path, digest, nil
}

func fileSHA256Hex(path string) (string, error) {
	b, err := os.ReadFile(path) //#nosec G304,G703 -- path is a KP-resolved or operator-supplied tool binary, read only to hash it for the receipt
	if err != nil {
		return "", err
	}
	sum := sha256.Sum256(b)
	return hex.EncodeToString(sum[:]), nil
}
