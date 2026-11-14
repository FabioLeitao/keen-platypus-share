package kpprivacy

import "github.com/DataBoar/keen-platypus/go/kpgit"

// ReadFileAtRef reads a repo-relative path at ref (delegates to go/kpgit).
func ReadFileAtRef(repoRoot, ref, repoRelPath string) ([]byte, error) {
	return kpgit.ReadFileAtRef(repoRoot, ref, repoRelPath)
}
