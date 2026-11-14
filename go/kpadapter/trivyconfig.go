package kpadapter

import (
	"fmt"
	"os"
	"path/filepath"
)

// TrustedTrivyConfig is trivy.yaml and .trivyignore copied from a hex commit.
// Isolate is always set. An empty path is the measured way to pass --config
// "" or --ignorefile "" so a file that exists only in the tree is not read.
type TrustedTrivyConfig struct {
	ConfigPath string
	IgnorePath string
	Isolate    bool
	cleanup    func()
}

// Cleanup removes the private copies. It is a no-op when the base had neither file.
func (c TrustedTrivyConfig) Cleanup() {
	if c.cleanup != nil {
		c.cleanup()
	}
}

func MaterializeTrustedTrivyConfig(repo, ref string) (TrustedTrivyConfig, error) {
	if !isHexCommit(ref) {
		return TrustedTrivyConfig{}, fmt.Errorf("kpadapter: trivy config ref must be a hex commit, got %q", ref)
	}
	configBody, err := fileAtRefOrEmpty(repo, ref, "trivy.yaml")
	if err != nil {
		return TrustedTrivyConfig{}, err
	}
	ignoreBody, err := fileAtRefOrEmpty(repo, ref, ".trivyignore")
	if err != nil {
		return TrustedTrivyConfig{}, err
	}
	out := TrustedTrivyConfig{Isolate: true}
	if len(configBody) == 0 && len(ignoreBody) == 0 {
		return out, nil
	}
	dir, err := os.MkdirTemp("", "kp-trivy-config-")
	if err != nil {
		return TrustedTrivyConfig{}, err
	}
	fail := func(err error) (TrustedTrivyConfig, error) {
		_ = os.RemoveAll(dir)
		return TrustedTrivyConfig{}, err
	}
	if len(configBody) > 0 {
		path := filepath.Join(dir, "trivy.yaml")
		if err := os.WriteFile(path, configBody, 0o600); err != nil {
			return fail(err)
		}
		out.ConfigPath = path
	}
	if len(ignoreBody) > 0 {
		path := filepath.Join(dir, "trivyignore")
		if err := os.WriteFile(path, ignoreBody, 0o600); err != nil {
			return fail(err)
		}
		out.IgnorePath = path
	}
	out.cleanup = func() { _ = os.RemoveAll(dir) }
	return out, nil
}
