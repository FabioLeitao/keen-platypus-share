package main

import (
	"fmt"
	"regexp"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/DataBoar/keen-platypus/go/kpfinding"
)

// strikerFinding is one object of schemas/kp-finding.v1.schema.json.
// The JSON keys match go/kpreceipt.Finding. No extra key: that schema sets
// additionalProperties to false. A phase-1 hypothesis is not a confirmed
// vulnerability, so candidate_state stays inconclusive.
type strikerFinding struct {
	RuleID          string          `json:"rule_id"`
	Tool            string          `json:"tool"`
	Module          string          `json:"module,omitempty"`
	Location        strikerLocation `json:"location"`
	ToolSeverity    string          `json:"tool_severity"`
	CandidateState  string          `json:"candidate_state"`
	CandidateReason string          `json:"candidate_reason,omitempty"`
}

type strikerLocation struct {
	Path        string `json:"path"`
	StartLine   int    `json:"start_line"`
	EndLine     int    `json:"end_line"`
	SnapshotSHA string `json:"snapshot_sha"`
}

const (
	strikerTool             = "kp-striker"
	hypothesisHeading       = "## Threat hypotheses, not confirmed findings"
	notConfirmedSeverity    = "not-confirmed"
	inconclusiveState       = "inconclusive"
	candidateReasonMaxRunes = 256
)

var hypothesisLine = regexp.MustCompile(`^(\d+)\. \*\*(.+):\*\*\s*(.*)$`)

// NormalizeStrikerPhase1 turns a phase-1 threat model into kp-finding.v1
// records. The section "Threat hypotheses, not confirmed findings" is the
// contract: each numbered hypothesis is inconclusive, including one whose
// text says the evidence is insufficient. Nothing in that section is confirmed.
//
// NormalizeSarif (fpc/common/kpdeeptest.pas) is not called. It rewrites a
// Strix run directory (run.json + findings.sarif) into SARIF 2.1.0. kp-striker
// phase 1 stores a harness JSONL final, which is prose, not that SARIF.
func NormalizeStrikerPhase1(report, evidencePath, snapshotSHA string) ([]strikerFinding, error) {
	if evidencePath == "" || snapshotSHA == "" {
		return nil, fmt.Errorf("normalize: evidence path and snapshot_sha are required")
	}
	lines := strings.Split(report, "\n")
	start := -1
	for i, line := range lines {
		if strings.TrimSpace(line) == hypothesisHeading {
			start = i
			break
		}
	}
	if start < 0 {
		return nil, fmt.Errorf("normalize: section %q not in the phase-1 report", hypothesisHeading)
	}
	var out []strikerFinding
	for i := start + 1; i < len(lines); i++ {
		line := lines[i]
		if strings.HasPrefix(line, "## ") {
			break
		}
		m := hypothesisLine.FindStringSubmatch(line)
		if m == nil {
			continue
		}
		title := strings.TrimSpace(m[2])
		body := strings.TrimSpace(m[3])
		end := i
		for j := i + 1; j < len(lines); j++ {
			next := lines[j]
			if strings.HasPrefix(next, "## ") || hypothesisLine.MatchString(next) {
				break
			}
			if strings.TrimSpace(next) == "" {
				continue
			}
			body = strings.TrimSpace(body + " " + strings.TrimSpace(next))
			end = j
		}
		reason := asciiReason(body)
		if reason == "" {
			reason = "not confirmed"
		}
		out = append(out, strikerFinding{
			RuleID: "striker.hypothesis." + slug(title),
			Tool:   strikerTool,
			Module: "phase1",
			Location: strikerLocation{
				Path:        evidencePath,
				StartLine:   i + 1,
				EndLine:     end + 1,
				SnapshotSHA: snapshotSHA,
			},
			ToolSeverity:    notConfirmedSeverity,
			CandidateState:  inconclusiveState,
			CandidateReason: reason,
		})
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("normalize: no hypotheses under %q", hypothesisHeading)
	}
	return out, nil
}

func slug(title string) string {
	var b strings.Builder
	prevDash := false
	for _, r := range strings.ToLower(title) {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
			prevDash = false
			continue
		}
		if !prevDash && b.Len() > 0 {
			b.WriteByte('-')
			prevDash = true
		}
	}
	return strings.Trim(b.String(), "-")
}

func asciiReason(s string) string {
	var b strings.Builder
	for _, r := range s {
		switch r {
		case '\u2014', '\u2013':
			r = '-'
		case '\u2018', '\u2019':
			r = '\''
		case '\u201c', '\u201d':
			r = '"'
		}
		if r > unicode.MaxASCII {
			continue
		}
		if utf8.RuneCountInString(b.String()) >= candidateReasonMaxRunes {
			break
		}
		b.WriteRune(r)
	}
	return strings.TrimSpace(b.String())
}

// validateFindingSchema checks one finding JSON document against
// schemas/kp-finding.v1.schema.json. The walker lives in go/kpfinding
// so kp-stage4 uses the same function.
func validateFindingSchema(doc []byte, schemaPath string) error {
	return kpfinding.Validate(doc, schemaPath)
}
