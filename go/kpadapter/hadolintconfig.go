package kpadapter

import (
	"fmt"
	"os"
	"path/filepath"
)

// hadolintNeutralConfig is what 2.15.1 accepts when the base has no file.
// An empty file is a parse error. `ignored: []` is not.
const hadolintNeutralConfig = "ignored: []\n"

// TrustedHadolintConfig is .hadolint.yaml (or .hadolint.yml) copied from a
// hex commit. ConfigPath is always set: the base file, or a neutral file
// when the base has neither. Hadolint 2.15.1 reads those two names from
// the working directory and stops there.
type TrustedHadolintConfig struct {
	ConfigPath string
	cleanup    func()
}

// Cleanup removes the private copy.
func (c TrustedHadolintConfig) Cleanup() {
	if c.cleanup != nil {
		c.cleanup()
	}
}

func MaterializeTrustedHadolintConfig(repo, ref string) (TrustedHadolintConfig, error) {
	if !isHexCommit(ref) {
		return TrustedHadolintConfig{}, fmt.Errorf("kpadapter: hadolint config ref must be a hex commit, got %q", ref)
	}
	body, name, err := hadolintBodyAtRef(repo, ref)
	if err != nil {
		return TrustedHadolintConfig{}, err
	}
	if name == "" {
		body = []byte(hadolintNeutralConfig)
		name = ".hadolint.yaml"
	}
	dir, err := os.MkdirTemp("", "kp-hadolint-config-")
	if err != nil {
		return TrustedHadolintConfig{}, err
	}
	path := filepath.Join(dir, name)
	if err := os.WriteFile(path, body, 0o600); err != nil {
		_ = os.RemoveAll(dir)
		return TrustedHadolintConfig{}, err
	}
	return TrustedHadolintConfig{
		ConfigPath: path,
		cleanup:    func() { _ = os.RemoveAll(dir) },
	}, nil
}

func hadolintBodyAtRef(repo, ref string) ([]byte, string, error) {
	for _, rel := range []string{".hadolint.yaml", ".hadolint.yml"} {
		body, err := fileAtRefOrEmpty(repo, ref, rel)
		if err != nil {
			return nil, "", err
		}
		if len(body) > 0 {
			return body, rel, nil
		}
	}
	return nil, "", nil
}
