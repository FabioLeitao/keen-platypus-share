package kpreport

import (
	"path"
	"sort"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// PathClass is a report-only grouping of a finding path. It does not dismiss a finding.
type PathClass string

const (
	PathClassProduction PathClass = "production"
	PathClassScripts    PathClass = "scripts"
	PathClassDocs       PathClass = "docs"
	PathClassTests      PathClass = "tests"
	PathClassFixtures   PathClass = "fixtures"
)

// ClassifyPath maps a repo-relative path to a report class.
// The first match wins: fixtures, tests, docs, scripts, then production.
func ClassifyPath(repoPath string) PathClass {
	p := path.Clean("/" + strings.TrimPrefix(path.Clean(strings.TrimSpace(repoPath)), "/"))
	p = strings.TrimPrefix(p, "/")
	base := path.Base(p)
	switch {
	case hasDir(p, "tests/data") || hasDir(p, "testdata") || hasDir(p, "fixtures"):
		return PathClassFixtures
	case hasDir(p, "tests") || hasDir(p, "test") || strings.HasSuffix(base, "_test.go") || (strings.HasPrefix(base, "test_") && strings.HasSuffix(base, ".py")):
		return PathClassTests
	case hasDir(p, "docs") || strings.HasSuffix(base, ".md"):
		return PathClassDocs
	case hasDir(p, "scripts") || hasDir(p, "bin"):
		return PathClassScripts
	default:
		return PathClassProduction
	}
}

func hasDir(p, dir string) bool {
	return p == dir || strings.HasPrefix(p, dir+"/") || strings.Contains(p, "/"+dir+"/")
}

func pathClassRank(c PathClass) int {
	switch c {
	case PathClassProduction:
		return 0
	case PathClassScripts:
		return 1
	case PathClassDocs:
		return 2
	case PathClassTests:
		return 3
	case PathClassFixtures:
		return 4
	default:
		return 5
	}
}

func severityRank(severity string) int {
	switch strings.ToLower(strings.TrimSpace(severity)) {
	case "critical":
		return 0
	case "high":
		return 1
	case "medium":
		return 2
	case "low":
		return 3
	default:
		return 4
	}
}

func sortFindingsByPathClass(findings []kpreceipt.Finding) {
	sort.SliceStable(findings, func(i, j int) bool {
		ci := pathClassRank(ClassifyPath(findings[i].Location.Path))
		cj := pathClassRank(ClassifyPath(findings[j].Location.Path))
		if ci != cj {
			return ci < cj
		}
		return severityRank(findings[i].ToolSeverity) < severityRank(findings[j].ToolSeverity)
	})
}
