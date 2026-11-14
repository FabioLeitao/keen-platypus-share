package kpprivacy

import (
	"strings"
)

const devWorkingTreeManifestDiagnostic = "kp-privacy: synthetic manifest read from working tree (--dev-trust-working-tree-manifest; local development only)"

// manifestLoader selects how .kp-synthetic-data is loaded (#273 C1–C2).
type manifestLoader struct {
	RepoRoot                 string
	TrustedRef               string
	AllowWorkingTreeManifest bool
}

func manifestLoaderFor(repoRoot, trustedRef string, allowWT bool) manifestLoader {
	return manifestLoader{
		RepoRoot:                 repoRoot,
		TrustedRef:               strings.TrimSpace(trustedRef),
		AllowWorkingTreeManifest: allowWT,
	}
}

func (l manifestLoader) LoadSyntheticGlobs() ([]string, error) {
	if l.TrustedRef != "" {
		globs, err := GitRefManifestSource{RepoRoot: l.RepoRoot, TrustedRef: l.TrustedRef}.LoadSyntheticGlobs()
		if err != nil {
			return nil, err
		}
		return filterSyntheticPathsUnchangedAtRef(l.RepoRoot, l.TrustedRef, globs)
	}
	if !l.AllowWorkingTreeManifest {
		return nil, nil
	}
	return loadSyntheticGlobs(l.RepoRoot)
}

func (l manifestLoader) SuccessDiagnostic() string {
	if l.TrustedRef == "" && l.AllowWorkingTreeManifest {
		return devWorkingTreeManifestDiagnostic
	}
	return ""
}
