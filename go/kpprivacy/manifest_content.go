package kpprivacy

import (
	"github.com/DataBoar/keen-platypus/go/kpgit"
)

func filterSyntheticPathsUnchangedAtRef(repoRoot, ref string, paths []string) ([]string, error) {
	if len(paths) == 0 {
		return nil, nil
	}
	out := make([]string, 0, len(paths))
	for _, p := range paths {
		exists, err := kpgit.PathExistsAtRef(repoRoot, ref, p)
		if err != nil {
			return nil, err
		}
		if !exists {
			continue
		}
		unchanged, err := kpgit.PathUnchangedSinceRef(repoRoot, ref, p)
		if err != nil {
			return nil, err
		}
		if unchanged {
			out = append(out, p)
		}
	}
	if len(out) == 0 {
		return nil, nil
	}
	return out, nil
}
