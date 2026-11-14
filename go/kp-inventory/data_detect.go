package kpinventory

import (
	"path/filepath"
	"strings"
)

// dataCandidateExtensions are scanned when the path is under a declared data directory.
var dataCandidateExtensions = map[string]bool{
	".csv":  true,
	".json": true,
	".sql":  true,
	".log":  true,
	".txt":  true,
}

// repoWideDataExtensions are scanned anywhere in the repository (issue #235).
var repoWideDataExtensions = map[string]bool{
	".csv": true,
	".sql": true,
}

// isDataCandidatePath reports whether rel should emit a data.candidate inventory signal.
func isDataCandidatePath(rel string) bool {
	return dataCandidateKind(rel) != ""
}

func dataCandidateKind(rel string) string {
	rel = filepath.ToSlash(rel)
	lower := strings.ToLower(rel)
	ext := filepath.Ext(lower)
	if ext == "" {
		return ""
	}
	if repoWideDataExtensions[ext] {
		return strings.TrimPrefix(ext, ".")
	}
	if !dataCandidateExtensions[ext] {
		return ""
	}
	if pathUnderDataDir(rel) {
		return "fixture." + strings.TrimPrefix(ext, ".")
	}
	return ""
}

func pathUnderDataDir(rel string) bool {
	parts := strings.Split(filepath.ToSlash(rel), "/")
	for _, p := range parts {
		switch p {
		case "fixtures", "fixture", "testdata", "seeds":
			return true
		}
	}
	return false
}
