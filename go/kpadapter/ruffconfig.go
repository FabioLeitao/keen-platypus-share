package kpadapter

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"path/filepath"

	"github.com/DataBoar/keen-platypus/go/kpgit"
)

// trustedRuffRelPaths is the discovery order ruff uses, limited to files this
// slice copies from the base ref. A pyproject.toml counts only when it has a
// ruff table; otherwise --config would point ruff at a file it cannot use.
var trustedRuffRelPaths = []string{"ruff.toml", ".ruff.toml", "pyproject.toml"}

func pyprojectHasRuffTable(data []byte) bool {
	for _, line := range bytes.Split(data, []byte("\n")) {
		line = bytes.TrimSpace(line)
		if bytes.HasPrefix(line, []byte("[tool.ruffish")) {
			continue
		}
		if bytes.HasPrefix(line, []byte("[tool.ruff")) {
			return true
		}
	}
	return false
}

func isHexCommit(ref string) bool {
	if len(ref) != 40 && len(ref) != 64 {
		return false
	}
	for _, c := range ref {
		switch {
		case c >= '0' && c <= '9':
		case c >= 'a' && c <= 'f':
		case c >= 'A' && c <= 'F':
		default:
			return false
		}
	}
	return true
}

func MaterializeTrustedRuffConfig(repo, ref string) (path string, cleanup func(), err error) {
	if !isHexCommit(ref) {
		return "", nil, fmt.Errorf("kpadapter: ruff config ref must be a hex commit, got %q", ref)
	}
	var chosen []byte
	var name string
	for _, rel := range trustedRuffRelPaths {
		data, readErr := kpgit.ReadFileAtRef(repo, ref, rel)
		if errors.Is(readErr, os.ErrNotExist) {
			continue
		}
		if readErr != nil {
			return "", nil, readErr
		}
		if rel == "pyproject.toml" && !pyprojectHasRuffTable(data) {
			continue
		}
		chosen = data
		name = rel
		break
	}
	if chosen == nil {
		return "", nil, nil
	}
	dir, err := os.MkdirTemp("", "kp-ruff-config-")
	if err != nil {
		return "", nil, err
	}
	destName := "ruff.toml"
	if name == "pyproject.toml" {
		destName = "pyproject.toml"
	}
	path = filepath.Join(dir, destName)
	if err := os.WriteFile(path, chosen, 0o600); err != nil {
		_ = os.Remove(path)
		_ = os.Remove(dir)
		return "", nil, err
	}
	cleanup = func() {
		_ = os.Remove(path)
		_ = os.Remove(dir)
	}
	return path, cleanup, nil
}
