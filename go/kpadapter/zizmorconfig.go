package kpadapter

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// TrustedZizmorConfig is the zizmor.yml copied from a hex commit. When the
// base has a file, ConfigPath is that copy and the adapter passes --config.
// When the base has none, NoConfig is set and the adapter passes --no-config.
type TrustedZizmorConfig struct {
	ConfigPath string
	NoConfig   bool
	cleanup    func()
}

// Cleanup removes the private copy. It is a no-op when the base had no file.
func (c TrustedZizmorConfig) Cleanup() {
	if c.cleanup != nil {
		c.cleanup()
	}
}

func MaterializeTrustedZizmorConfig(repo, ref string) (TrustedZizmorConfig, error) {
	if !isHexCommit(ref) {
		return TrustedZizmorConfig{}, fmt.Errorf("kpadapter: zizmor config ref must be a hex commit, got %q", ref)
	}
	body, err := fileAtRefOrEmpty(repo, ref, "zizmor.yml")
	if err != nil {
		return TrustedZizmorConfig{}, err
	}
	if len(strings.TrimSpace(string(body))) == 0 {
		return TrustedZizmorConfig{NoConfig: true}, nil
	}
	dir, err := os.MkdirTemp("", "kp-zizmor-config-")
	if err != nil {
		return TrustedZizmorConfig{}, err
	}
	path := filepath.Join(dir, "zizmor.yml")
	if err := os.WriteFile(path, body, 0o600); err != nil {
		_ = os.RemoveAll(dir)
		return TrustedZizmorConfig{}, err
	}
	return TrustedZizmorConfig{
		ConfigPath: path,
		cleanup:    func() { _ = os.RemoveAll(dir) },
	}, nil
}
