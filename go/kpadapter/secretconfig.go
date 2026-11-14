package kpadapter

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// TrustedSecretConfig is the gitleaks config and ignore file, plus the
// semgrep exclude patterns, copied from a hex commit. GitleaksConfig is
// always set: the base .gitleaks.toml, or a file that only extends the
// built-in rules when the base has none. GitleaksIgnore is always set:
// the base .gitleaksignore, or an empty file. SemgrepExcludes are the
// non-comment, non-negation lines of the base .semgrepignore.
type TrustedSecretConfig struct {
	GitleaksConfig      string
	GitleaksIgnore      string
	SemgrepExcludes     []string
	SemgrepBaseNegation bool
	cleanup             func()
}

// Cleanup removes the private copies.
func (c TrustedSecretConfig) Cleanup() {
	if c.cleanup != nil {
		c.cleanup()
	}
}

const gitleaksExtendDefault = "title = \"kp-base\"\n[extend]\nuseDefault = true\n"

func MaterializeTrustedSecretConfig(repo, ref string) (TrustedSecretConfig, error) {
	if !isHexCommit(ref) {
		return TrustedSecretConfig{}, fmt.Errorf("kpadapter: secret config ref must be a hex commit, got %q", ref)
	}
	dir, err := os.MkdirTemp("", "kp-secret-config-")
	if err != nil {
		return TrustedSecretConfig{}, err
	}
	fail := func(err error) (TrustedSecretConfig, error) {
		_ = os.RemoveAll(dir)
		return TrustedSecretConfig{}, err
	}
	cfgBody, err := fileAtRefOrEmpty(repo, ref, ".gitleaks.toml")
	if err != nil {
		return fail(err)
	}
	if len(strings.TrimSpace(string(cfgBody))) == 0 {
		cfgBody = []byte(gitleaksExtendDefault)
	}
	cfgPath := filepath.Join(dir, "gitleaks.toml")
	if err := os.WriteFile(cfgPath, cfgBody, 0o600); err != nil {
		return fail(err)
	}
	ignBody, err := fileAtRefOrEmpty(repo, ref, ".gitleaksignore")
	if err != nil {
		return fail(err)
	}
	ignPath := filepath.Join(dir, "gitleaksignore")
	if err := os.WriteFile(ignPath, ignBody, 0o600); err != nil {
		return fail(err)
	}
	sgBody, err := fileAtRefOrEmpty(repo, ref, ".semgrepignore")
	if err != nil {
		return fail(err)
	}
	excludes, negation := semgrepExcludePatterns(string(sgBody))
	return TrustedSecretConfig{
		GitleaksConfig:      cfgPath,
		GitleaksIgnore:      ignPath,
		SemgrepExcludes:     excludes,
		SemgrepBaseNegation: negation,
		cleanup:             func() { _ = os.RemoveAll(dir) },
	}, nil
}

// semgrepExcludePatterns returns positive patterns. A '!' line sets
// negation: dropping it would scan files the base ignore put back, so the
// caller must fail closed instead of scanning. ':include' lines are not
// exclude patterns.
func semgrepExcludePatterns(text string) (patterns []string, negation bool) {
	for _, line := range strings.Split(text, "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, ":include") {
			continue
		}
		if strings.HasPrefix(line, "!") {
			negation = true
			continue
		}
		patterns = append(patterns, line)
	}
	return patterns, negation
}
