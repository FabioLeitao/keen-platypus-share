package kpcodesecurity

import (
	"fmt"
	"os/exec"
	"strings"
	"time"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpadapter"
	"github.com/DataBoar/keen-platypus/go/kpgit"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// SnapshotFromGit resolves base/head SHAs and repo label for a code-security run (#233 hook point).
func SnapshotFromGit(repoRoot, baseRef string, policyDigest string) (kpadapter.Snapshot, error) {
	head, err := gitRevParse(repoRoot, "HEAD")
	if err != nil {
		return kpadapter.Snapshot{}, err
	}
	base := head
	scope := "full"
	if ref := strings.TrimSpace(baseRef); ref != "" {
		base, err = gitRevParse(repoRoot, ref)
		if err != nil {
			return kpadapter.Snapshot{}, err
		}
		scope = "diff"
	}
	repo := "local"
	if origin, err := gitRemoteURL(repoRoot); err == nil && origin != "" {
		repo = origin
	}
	now := time.Now().UTC()
	return kpadapter.Snapshot{
		Repo:               repo,
		Mission:            kpinventory.MissionCodeSecurity,
		BaseSHA:            base,
		HeadSHA:            head,
		Scope:              scope,
		InstructionsDigest: policyDigest,
		Timings: kpreceipt.Timings{
			StartedAt:  now.Format(time.RFC3339),
			FinishedAt: now.Format(time.RFC3339),
		},
	}, nil
}

func gitRevParse(repoRoot, ref string) (string, error) {
	bin, err := kpgit.TrustedTool(repoRoot, "git")
	if err != nil {
		return "", err
	}
	out, err := exec.Command(bin, "-C", repoRoot, "rev-parse", "--verify", ref+"^{commit}").Output() //#nosec G204 -- path is TrustedTool, outside the target
	if err != nil {
		return "", fmt.Errorf("kp-code-security: git rev-parse %s: %w", ref, err)
	}
	return strings.TrimSpace(string(out)), nil
}

func gitRemoteURL(repoRoot string) (string, error) {
	bin, err := kpgit.TrustedTool(repoRoot, "git")
	if err != nil {
		return "", err
	}
	out, err := exec.Command(bin, "-C", repoRoot, "remote", "get-url", "origin").Output() //#nosec G204 -- path is TrustedTool, outside the target
	if err != nil {
		return "", err
	}
	return strings.TrimSpace(string(out)), nil
}
