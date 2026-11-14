package kpconfigguard

import (
	"fmt"
	"strings"
)

func detectConfigFileChanges(in DiffInput) []Finding {
	head := strings.TrimSpace(in.HeadSHA)
	var out []Finding
	seen := make(map[string]struct{})
	for _, ch := range in.ChangedFiles {
		path := normalizeRepoPath(ch.Filename)
		if path == "" {
			continue
		}
		ok, row := MatchCatalog(path)
		if !ok {
			continue
		}
		if _, dup := seen[path]; dup {
			continue
		}
		seen[path] = struct{}{}
		status := strings.ToLower(strings.TrimSpace(ch.Status))
		msg := fmt.Sprintf("scanner config or silencing file changed (%s)", row.Scanner)
		if status == "removed" || status == "deleted" {
			msg = fmt.Sprintf("scanner config or silencing file removed (%s)", row.Scanner)
		}
		out = append(out, newFinding(
			ruleForCatalogPath(path),
			path,
			head,
			1,
			1,
			"warning",
			msg,
		))
	}
	return out
}
