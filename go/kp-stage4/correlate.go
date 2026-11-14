package main

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"regexp"
	"strings"
)

// stage4Finding is one object of schemas/kp-finding.v1.schema.json.
// A correlation hit is not a confirmed vulnerability. candidate_state
// stays inconclusive. The tool does not invent a CVE id.
type stage4Finding struct {
	RuleID          string         `json:"rule_id"`
	Tool            string         `json:"tool"`
	Module          string         `json:"module,omitempty"`
	Location        stage4Location `json:"location"`
	ToolSeverity    string         `json:"tool_severity"`
	CandidateState  string         `json:"candidate_state"`
	CandidateReason string         `json:"candidate_reason,omitempty"`
}

type stage4Location struct {
	Path        string `json:"path"`
	StartLine   int    `json:"start_line"`
	EndLine     int    `json:"end_line"`
	SnapshotSHA string `json:"snapshot_sha"`
}

const (
	stage4Tool     = "kp-stage4"
	notConfirmed   = "not-confirmed"
	inconclusive   = "inconclusive"
	ruleGrounded   = "stage4.cve-in-scan"
	ruleLookupOnly = "stage4.cve-lookup-only"
	ruleNoCVE      = "stage4.no-cve"
)

var cveID = regexp.MustCompile(`CVE-\d{4}-\d{4,7}`)

func snapshotOf(b []byte) string {
	sum := sha256.Sum256(b)
	return hex.EncodeToString(sum[:])
}

// correlate reads CVE ids that already appear in the lookup text. An id that
// also appears in the recon or vuln text is grounded. An id that does not is
// reported as lookup-only. Zero ids is the finding. Nothing here is confirmed.
func correlate(cveText, scanText, evidencePath, snapshot string) ([]stage4Finding, error) {
	if evidencePath == "" || snapshot == "" {
		return nil, fmt.Errorf("correlate: evidence path and snapshot are required")
	}
	ids := uniqueCVEs(cveText)
	if len(ids) == 0 {
		return []stage4Finding{one(ruleNoCVE, evidencePath, snapshot, 1, 1,
			"cve lookup contains no CVE id. Absence is the finding. Exploitability is not confirmed.")}, nil
	}
	var out []stage4Finding
	for _, id := range ids {
		line := lineOf(cveText, id)
		if strings.Contains(scanText, id) {
			out = append(out, one(ruleGrounded, evidencePath, snapshot, line, line,
				id+" appears in the lookup and in the scan text. Exploitability is not confirmed."))
			continue
		}
		out = append(out, one(ruleLookupOnly, evidencePath, snapshot, line, line,
			id+" appears only in the lookup. The scan text does not repeat it. Exploitability is not confirmed."))
	}
	return out, nil
}

func one(rule, path, snapshot string, start, end int, reason string) stage4Finding {
	return stage4Finding{
		RuleID: rule,
		Tool:   stage4Tool,
		Module: "correlation",
		Location: stage4Location{
			Path:        path,
			StartLine:   start,
			EndLine:     end,
			SnapshotSHA: snapshot,
		},
		ToolSeverity:    notConfirmed,
		CandidateState:  inconclusive,
		CandidateReason: reason,
	}
}

func uniqueCVEs(text string) []string {
	seen := map[string]bool{}
	var out []string
	for _, id := range cveID.FindAllString(text, -1) {
		if seen[id] {
			continue
		}
		seen[id] = true
		out = append(out, id)
	}
	return out
}

func lineOf(text, id string) int {
	for i, line := range strings.Split(text, "\n") {
		if strings.Contains(line, id) {
			return i + 1
		}
	}
	return 1
}

func hasGrounded(findings []stage4Finding) bool {
	for _, f := range findings {
		if f.RuleID == ruleGrounded {
			return true
		}
	}
	return false
}
