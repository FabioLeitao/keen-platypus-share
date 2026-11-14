package kpprivacy

import (
	"errors"
	"os"
)

// ManifestSource loads validated synthetic-path declarations for the privacy adapter.
type ManifestSource interface {
	LoadSyntheticGlobs() ([]string, error)
}

// WorkingTreeManifestSource reads .kp-synthetic-data from the checkout (scheduled scans of your default branch).
type WorkingTreeManifestSource struct {
	RepoRoot string
}

func (s WorkingTreeManifestSource) LoadSyntheticGlobs() ([]string, error) {
	return loadSyntheticGlobs(s.RepoRoot)
}

// GitRefManifestSource reads .kp-synthetic-data only from a trusted git ref (trust model B, #271).
type GitRefManifestSource struct {
	RepoRoot   string
	TrustedRef string
}

func (s GitRefManifestSource) LoadSyntheticGlobs() ([]string, error) {
	data, err := ReadFileAtRef(s.RepoRoot, s.TrustedRef, syntheticManifestName)
	if err != nil {
		if isErrNotExist(err) {
			return nil, nil
		}
		return nil, err
	}
	return parseSyntheticManifest(data)
}

func manifestSourceFor(repoRoot, trustedRef string, allowWorkingTree bool) ManifestSource {
	return manifestLoaderFor(repoRoot, trustedRef, allowWorkingTree)
}

func isErrNotExist(err error) bool {
	return errors.Is(err, os.ErrNotExist)
}
