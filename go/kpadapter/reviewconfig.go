package kpadapter

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"

	"github.com/DataBoar/keen-platypus/go/kpgit"
)

// TrustedReviewConfig is the bandit and shellcheck config copied from a hex
// commit. BanditIni is always set: the base .bandit when it exists, otherwise
// an empty ini so a .bandit added on the PR head is not the file bandit reads.
// ShellcheckRC is empty when the base has no .shellcheckrc; the caller then
// passes --norc.
type TrustedReviewConfig struct {
	BanditIni    string
	ShellcheckRC string
	cleanup      func()
}

// Cleanup removes the private copies.
func (c TrustedReviewConfig) Cleanup() {
	if c.cleanup != nil {
		c.cleanup()
	}
}

func MaterializeTrustedReviewConfig(repo, ref string) (TrustedReviewConfig, error) {
	if !isHexCommit(ref) {
		return TrustedReviewConfig{}, fmt.Errorf("kpadapter: review config ref must be a hex commit, got %q", ref)
	}
	dir, err := os.MkdirTemp("", "kp-review-config-")
	if err != nil {
		return TrustedReviewConfig{}, err
	}
	iniPath := filepath.Join(dir, "bandit.ini")
	iniBody, err := fileAtRefOrEmpty(repo, ref, ".bandit")
	if err != nil {
		_ = os.RemoveAll(dir)
		return TrustedReviewConfig{}, err
	}
	if len(iniBody) == 0 {
		iniBody = []byte("[bandit]\n")
	}
	if err := os.WriteFile(iniPath, iniBody, 0o600); err != nil {
		_ = os.RemoveAll(dir)
		return TrustedReviewConfig{}, err
	}
	var rcPath string
	rcBody, err := fileAtRefOrEmpty(repo, ref, ".shellcheckrc")
	if err != nil {
		_ = os.RemoveAll(dir)
		return TrustedReviewConfig{}, err
	}
	if len(rcBody) > 0 {
		rcPath = filepath.Join(dir, ".shellcheckrc")
		if err := os.WriteFile(rcPath, rcBody, 0o600); err != nil {
			_ = os.RemoveAll(dir)
			return TrustedReviewConfig{}, err
		}
	}
	return TrustedReviewConfig{
		BanditIni:    iniPath,
		ShellcheckRC: rcPath,
		cleanup:      func() { _ = os.RemoveAll(dir) },
	}, nil
}

func fileAtRefOrEmpty(repo, ref, rel string) ([]byte, error) {
	data, err := kpgit.ReadFileAtRef(repo, ref, rel)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	return data, err
}
