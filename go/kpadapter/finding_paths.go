package kpadapter

import (
	"fmt"
	"path/filepath"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const findingPathDroppedPrefix = "finding(s) dropped: invalid location path"

func findingPathsDroppedReason(dropped int) string {
	if dropped < 1 {
		return ""
	}
	reason := fmt.Sprintf("%d %s", dropped, findingPathDroppedPrefix)
	return kpreceipt.SanitizeIdentifierField(reason)
}

func normalizeAdapterFindings(root string, findings []kpreceipt.Finding) ([]kpreceipt.Finding, int) {
	if len(findings) == 0 {
		return nil, 0
	}
	kept := make([]kpreceipt.Finding, 0, len(findings))
	dropped := 0
	for _, f := range findings {
		path, ok := normalizeFindingLocationPath(root, f.Location.Path)
		if !ok {
			dropped++
			continue
		}
		f.Location.Path = path
		kept = append(kept, f)
	}
	if dropped > 0 {
		return nil, dropped
	}
	return kept, 0
}

func normalizeFindingLocationPath(root, path string) (string, bool) {
	path = strings.TrimSpace(path)
	if path == "" {
		return "", false
	}
	path = filepath.ToSlash(filepath.Clean(path))
	path = strings.TrimPrefix(path, "./")

	rootAbs, err := filepath.Abs(root)
	if err != nil {
		return "", false
	}
	var pathAbs string
	if filepath.IsAbs(path) {
		pathAbs = filepath.Clean(path)
	} else {
		pathAbs = filepath.Clean(filepath.Join(rootAbs, path))
	}
	rel, err := filepath.Rel(rootAbs, pathAbs)
	if err != nil {
		return "", false
	}
	rel = filepath.ToSlash(rel)
	if rel == ".." || strings.HasPrefix(rel, "../") {
		return "", false
	}
	if err := kpreceipt.ValidateRepoRelativeLocationPath(rel); err != nil {
		return "", false
	}
	return rel, true
}
