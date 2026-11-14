package kpadapter

import (
	"fmt"
	"os"
	"path/filepath"
)

// trustedKicsRelPaths are the files a base commit may name. KICS 2.1.20 does
// not discover any of them from the tree; --config is what makes one apply.
var trustedKicsRelPaths = []string{"kics-config.yaml", "kics-config.json"}

// TrustedKicsConfig is the kics config copied from a hex commit. ConfigPath
// is empty when the base has none: the measured tool does not read a config
// that sits in the tree, so there is no file to point at.
type TrustedKicsConfig struct {
	ConfigPath string
	cleanup    func()
}

// Cleanup removes the private copy. It is a no-op when the base had no file.
func (c TrustedKicsConfig) Cleanup() {
	if c.cleanup != nil {
		c.cleanup()
	}
}

func MaterializeTrustedKicsConfig(repo, ref string) (TrustedKicsConfig, error) {
	if !isHexCommit(ref) {
		return TrustedKicsConfig{}, fmt.Errorf("kpadapter: kics config ref must be a hex commit, got %q", ref)
	}
	var body []byte
	var name string
	for _, rel := range trustedKicsRelPaths {
		data, err := fileAtRefOrEmpty(repo, ref, rel)
		if err != nil {
			return TrustedKicsConfig{}, err
		}
		if len(data) == 0 {
			continue
		}
		body = data
		name = rel
		break
	}
	if name == "" {
		return TrustedKicsConfig{}, nil
	}
	dir, err := os.MkdirTemp("", "kp-kics-config-")
	if err != nil {
		return TrustedKicsConfig{}, err
	}
	path := filepath.Join(dir, name)
	if err := os.WriteFile(path, body, 0o600); err != nil {
		_ = os.RemoveAll(dir)
		return TrustedKicsConfig{}, err
	}
	return TrustedKicsConfig{
		ConfigPath: path,
		cleanup:    func() { _ = os.RemoveAll(dir) },
	}, nil
}
