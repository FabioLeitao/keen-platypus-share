package kpcodesecurity

import (
	"os"
	"path/filepath"
	"strings"

	kpbaseline "github.com/DataBoar/keen-platypus/go/kp-baseline"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
)

func loadBaselineAndSuppressions(repoRoot string, policy kppolicy.Policy, trustedRef string) (*kpbaseline.BaselineFile, *kpbaseline.SuppressionsFile, error) {
	ref := strings.TrimSpace(trustedRef)
	if ref == "" {
		return loadBaselineAndSuppressionsWorkingTree(repoRoot, policy)
	}
	baseRel, err := repoRelOrDefault(repoRoot, policy.BaselinePath, kpbaseline.DefaultBaselineRelPath)
	if err != nil {
		return nil, nil, err
	}
	supRel, err := repoRelOrDefault(repoRoot, policy.SuppressionsPath, kpbaseline.DefaultSuppressionsRelPath)
	if err != nil {
		return nil, nil, err
	}
	baseline, err := kpbaseline.LoadBaselineAtRef(repoRoot, ref, baseRel)
	if err != nil {
		return nil, nil, err
	}
	suppressions, err := kpbaseline.LoadSuppressionsAtRef(repoRoot, ref, supRel)
	if err != nil {
		return nil, nil, err
	}
	return baseline, suppressions, nil
}

func loadBaselineAndSuppressionsWorkingTree(repoRoot string, policy kppolicy.Policy) (*kpbaseline.BaselineFile, *kpbaseline.SuppressionsFile, error) {
	baseline, err := loadBaselineFile(policyBaselinePath(repoRoot, policy.BaselinePath))
	if err != nil {
		return nil, nil, err
	}
	suppressions, err := loadSuppressionsFile(policyBaselinePath(repoRoot, policy.SuppressionsPath))
	if err != nil {
		return nil, nil, err
	}
	return baseline, suppressions, nil
}

func policyBaselinePath(repoRoot, rel string) string {
	rel = strings.TrimSpace(rel)
	if rel == "" {
		return ""
	}
	return filepath.Join(repoRoot, rel)
}

func repoRelOrDefault(repoRoot, path, defaultRel string) (string, error) {
	if strings.TrimSpace(path) == "" {
		return defaultRel, nil
	}
	return kpbaseline.RepoRelPath(repoRoot, path)
}

func loadBaselineFile(path string) (*kpbaseline.BaselineFile, error) {
	if path == "" {
		return nil, nil
	}
	f, err := os.Open(path) //#nosec G304 -- operator-supplied CLI path or KP-derived path; not from untrusted input
	if err != nil {
		if os.IsNotExist(err) {
			return nil, nil
		}
		return nil, err
	}
	defer f.Close()
	return kpbaseline.ParseBaseline(f)
}

func loadSuppressionsFile(path string) (*kpbaseline.SuppressionsFile, error) {
	if path == "" {
		return nil, nil
	}
	f, err := os.Open(path) //#nosec G304 -- operator-supplied CLI path or KP-derived path; not from untrusted input
	if err != nil {
		if os.IsNotExist(err) {
			return nil, nil
		}
		return nil, err
	}
	defer f.Close()
	return kpbaseline.ParseSuppressions(f)
}
