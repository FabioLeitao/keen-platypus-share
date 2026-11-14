package kpprivacy

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// ToolName is the inventory adapter id for the Data Boar privacy detector.
const ToolName = kpreceipt.PrivacyAdapterToolName

// EnvDataBoarBin overrides PATH lookup for the data-boar executable (#229 / driver default).
const EnvDataBoarBin = "DATA_BOAR_BIN"

// Resolver locates the data-boar binary (DATA_BOAR_BIN first, then PATH).
type Resolver struct {
	Getenv   func(string) string
	LookPath func(file string) (string, error)
}

// Resolve returns an absolute path and SHA-256 hex digest of the binary bytes.
func (r Resolver) Resolve() (absPath string, digest string, err error) {
	getenv := r.Getenv
	if getenv == nil {
		getenv = os.Getenv
	}
	if override := strings.TrimSpace(getenv(EnvDataBoarBin)); override != "" {
		abs, err := filepath.Abs(override)
		if err != nil {
			return "", "", err
		}
		if _, err := os.Stat(abs); err != nil {
			return "", "", err
		}
		d, herr := fileSHA256Hex(abs)
		if herr != nil {
			return abs, "", nil
		}
		return abs, d, nil
	}
	look := r.LookPath
	if look == nil {
		look = exec.LookPath
	}
	path, err := look(ToolName)
	if err != nil {
		return "", "", err
	}
	abs, err := filepath.Abs(path)
	if err != nil {
		abs = path
	}
	d, err := fileSHA256Hex(abs)
	if err != nil {
		return abs, "", nil
	}
	return abs, d, nil
}

func fileSHA256Hex(path string) (string, error) {
	b, err := os.ReadFile(path) //#nosec G304 -- bin is a KP-resolved tool path; argv built by KP, not from untrusted input
	if err != nil {
		return "", err
	}
	sum := sha256.Sum256(b)
	return hex.EncodeToString(sum[:]), nil
}

// DefaultResolver uses DATA_BOAR_BIN and exec.LookPath("data-boar").
func DefaultResolver() Resolver {
	return Resolver{LookPath: exec.LookPath}
}

// MissingBinaryError formats a stable not-installed reason.
func MissingBinaryError() error {
	return fmt.Errorf("kp-privacy: %q not found (set %s or install on PATH)", ToolName, EnvDataBoarBin)
}
