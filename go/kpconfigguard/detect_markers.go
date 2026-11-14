package kpconfigguard

import (
	"fmt"
	"regexp"
	"strings"
)

type markerSpec struct {
	name string
	re   *regexp.Regexp
}

var suppressionMarkers = []markerSpec{
	{name: "nosemgrep", re: regexp.MustCompile(`(?i)nosemgrep`)},
	{name: "// #nosec", re: regexp.MustCompile(`//\s*#\s*nosec\b`)},
	{name: "# nosec", re: regexp.MustCompile(`#\s+nosec\b`)},
	{name: "#nosec", re: regexp.MustCompile(`#nosec\b`)},
	{name: "# noqa", re: regexp.MustCompile(`#\s*noqa\b`)},
	{name: "gitleaks:allow", re: regexp.MustCompile(`(?i)gitleaks:allow`)},
	{name: "//nolint", re: regexp.MustCompile(`//\s*nolint\b`)},
	{name: "# shellcheck disable", re: regexp.MustCompile(`#\s*shellcheck\s+disable\b`)},
	{name: "# hadolint ignore", re: regexp.MustCompile(`#\s*hadolint\s+ignore\b`)},
	{name: "NOSONAR", re: regexp.MustCompile(`NOSONAR`)},
	{name: "# pragma: allowlist secret", re: regexp.MustCompile(`(?i)#\s*pragma:\s*allowlist\s+secret`)},
	{name: "# kics-scan disable", re: regexp.MustCompile(`#\s*kics-scan\s+disable\b`)},
}

func detectSuppressionMarkers(in DiffInput) []Finding {
	head := strings.TrimSpace(in.HeadSHA)
	var out []Finding
	for _, line := range in.AddedLines {
		text := line.Text
		for _, spec := range suppressionMarkers {
			if !spec.re.MatchString(text) {
				continue
			}
			path := normalizeRepoPath(line.Path)
			if path == "" || line.Line <= 0 {
				continue
			}
			sev := "warning"
			if strings.HasSuffix(strings.ToLower(path), ".md") {
				sev = "info"
			}
			msg := fmt.Sprintf("suppression marker added: %s", spec.name)
			out = append(out, newFinding(
				SuppressionMarkerAddedRule,
				path,
				head,
				line.Line,
				line.Line,
				sev,
				msg,
			))
			break
		}
	}
	return out
}

// SuppressionMarkerNames lists detector marker ids (for docs and regression tests).
func SuppressionMarkerNames() []string {
	names := make([]string, 0, len(suppressionMarkers))
	for _, spec := range suppressionMarkers {
		names = append(names, spec.name)
	}
	return names
}
