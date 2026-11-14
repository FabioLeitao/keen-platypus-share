package kpadapter

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// TrustedSupplyConfig is the osv-scanner and grype config copied from a hex
// commit. Both paths are always set. When the base has no file, the copy is
// a file that names no ignore, so a hostile file in the tree is not the one
// the tool reads. Trivy is TrustedTrivyConfig: its yaml and ignore file
// are a different pair, measured with the 0.75.0 image.
type TrustedSupplyConfig struct {
	OSVConfig   string
	GrypeConfig string
	cleanup     func()
}

// Cleanup removes the private copies.
func (c TrustedSupplyConfig) Cleanup() {
	if c.cleanup != nil {
		c.cleanup()
	}
}

const (
	osvNeutralConfig   = "# kp-base\n"
	grypeNeutralConfig = "ignore: []\n"
)

func MaterializeTrustedSupplyConfig(repo, ref string) (TrustedSupplyConfig, error) {
	if !isHexCommit(ref) {
		return TrustedSupplyConfig{}, fmt.Errorf("kpadapter: supply config ref must be a hex commit, got %q", ref)
	}
	dir, err := os.MkdirTemp("", "kp-supply-config-")
	if err != nil {
		return TrustedSupplyConfig{}, err
	}
	fail := func(err error) (TrustedSupplyConfig, error) {
		_ = os.RemoveAll(dir)
		return TrustedSupplyConfig{}, err
	}
	osvBody, err := fileAtRefOrEmpty(repo, ref, "osv-scanner.toml")
	if err != nil {
		return fail(err)
	}
	if len(strings.TrimSpace(string(osvBody))) == 0 {
		osvBody = []byte(osvNeutralConfig)
	}
	osvPath := filepath.Join(dir, "osv-scanner.toml")
	if err := os.WriteFile(osvPath, osvBody, 0o600); err != nil {
		return fail(err)
	}
	grypeBody, err := fileAtRefOrEmpty(repo, ref, ".grype.yaml")
	if err != nil {
		return fail(err)
	}
	if len(strings.TrimSpace(string(grypeBody))) == 0 {
		grypeBody = []byte(grypeNeutralConfig)
	}
	grypePath := filepath.Join(dir, "grype.yaml")
	if err := os.WriteFile(grypePath, grypeBody, 0o600); err != nil {
		return fail(err)
	}
	return TrustedSupplyConfig{
		OSVConfig:   osvPath,
		GrypeConfig: grypePath,
		cleanup:     func() { _ = os.RemoveAll(dir) },
	}, nil
}
