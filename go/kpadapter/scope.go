package kpadapter

import (
	"path/filepath"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
)

func findWithPrune(root string, scope kpinventory.ScanScope, namePredicates []string, execTail []string) []string {
	args := []string{filepath.Clean(root)}
	prunes := scope.FindPrunePaths(root)
	if len(prunes) > 0 {
		args = append(args, "(")
		for i, p := range prunes {
			if i > 0 {
				args = append(args, "-o")
			}
			args = append(args, "-path", p)
		}
		args = append(args, ")", "-prune", "-o", "(")
	} else {
		args = append(args, "(")
	}
	args = append(args, namePredicates...)
	args = append(args, ")")
	args = append(args, execTail...)
	return args
}

func trivySkipDirArgs(scope kpinventory.ScanScope) []string {
	var out []string
	for _, d := range scope.IgnoredDirPrefixes {
		out = append(out, "--skip-dirs", d)
	}
	return out
}

func commaJoinNonEmpty(parts ...string) string {
	var kept []string
	for _, p := range parts {
		p = strings.TrimSpace(p)
		if p != "" {
			kept = append(kept, p)
		}
	}
	return strings.Join(kept, ",")
}
