package kpreport

import (
	"strings"
	"testing"
	"time"

	kpbaseline "github.com/DataBoar/keen-platypus/go/kp-baseline"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestMdCell_noBackslashExceptBeforePipe(t *testing.T) {
	cases := []string{
		"not_applicable",
		"boar/x:y",
		"@user #1 :+1:",
		"low | dismissed",
		"org/**repo`name",
		"1.0 | completed | x",
	}
	for _, in := range cases {
		out := mdCell(in)
		for i := 0; i < len(out); i++ {
			if out[i] != '\\' {
				continue
			}
			if i+1 >= len(out) || out[i+1] != '|' {
				t.Fatalf("unexpected backslash in mdCell(%q) -> %q at offset %d", in, out, i)
			}
		}
	}
	if !strings.Contains(mdCell("boar/x:y"), "boar/x:y") {
		t.Fatalf("colon must not be escaped: %q", mdCell("boar/x:y"))
	}
}

func TestMarkdown_findingsTableColumnCountStable(t *testing.T) {
	receipt := &kpreceipt.RunReceipt{
		SchemaVersion: "1.2",
		Repo:          "org/**repo`name",
		Mission:       "code-security",
		BaseSHA:       strings.Repeat("a", 40),
		HeadSHA:       strings.Repeat("b", 40),
		Scope:         "full",
		Tools: []kpreceipt.ToolRecord{{
			Name:     "semgrep",
			Coverage: kpreceipt.CoverageCompleted,
			Version:  "1.0 | completed | x",
		}},
		Egress:             kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		InstructionsDigest: strings.Repeat("c", 64),
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-26T12:00:00Z",
			FinishedAt: "2026-09-26T12:00:05Z",
		},
		Findings: []kpreceipt.Finding{
			{
				RuleID:         "@user #1 :+1:",
				Tool:           "semgrep",
				ToolSeverity:   "low | dismissed",
				CandidateState: kpreceipt.CandidateSuspected,
				Location: kpreceipt.Location{
					Path:        "ok.go | info | dismissed | — | —",
					StartLine:   1,
					EndLine:     1,
					SnapshotSHA: strings.Repeat("b", 40),
				},
			},
		},
	}
	md := RenderMarkdown(receipt, Options{})
	cols := tableHeaderColumnCount(md, "## Findings")
	if cols == 0 {
		t.Fatal("findings table not found")
	}
	for _, row := range tableDataRows(md, "## Findings") {
		if tableRowColumnCount(row) != cols {
			t.Fatalf("column mismatch: header %d row %d\nrow: %s", cols, tableRowColumnCount(row), row)
		}
	}
}

func TestMarkdown_toolCoverageTableColumnCountStable(t *testing.T) {
	receipt := loadReceipt(t, "receipt_clean.json")
	md := RenderMarkdown(receipt, Options{})
	cols := tableHeaderColumnCount(md, "## Tool coverage")
	for _, row := range tableDataRows(md, "## Tool coverage") {
		if tableRowColumnCount(row) != cols {
			t.Fatalf("coverage table column mismatch: %s", row)
		}
	}
}

func tableHeaderColumnCount(md, section string) int {
	lines := sectionLines(md, section)
	for i, line := range lines {
		if strings.HasPrefix(line, "|") && i+1 < len(lines) && strings.Contains(lines[i+1], "---") {
			return countTableColumns(line)
		}
	}
	return 0
}

func tableDataRows(md, section string) []string {
	var rows []string
	pastSep := false
	for _, line := range sectionLines(md, section) {
		if !strings.HasPrefix(line, "|") {
			continue
		}
		if strings.Contains(line, "---") {
			pastSep = true
			continue
		}
		if pastSep {
			rows = append(rows, line)
		}
	}
	return rows
}

func sectionLines(md, heading string) []string {
	idx := strings.Index(md, heading)
	if idx < 0 {
		return nil
	}
	rest := md[idx+len(heading):]
	rest = strings.TrimPrefix(rest, "\n")
	var lines []string
	for _, line := range strings.Split(rest, "\n") {
		if strings.HasPrefix(line, "## ") {
			break
		}
		lines = append(lines, line)
	}
	return lines
}

func countTableColumns(row string) int {
	n := 0
	for _, p := range splitMarkdownTableRow(row) {
		if strings.TrimSpace(p) != "" {
			n++
		}
	}
	return n
}

func tableRowColumnCount(row string) int {
	return countTableColumns(row)
}

// splitMarkdownTableRow splits on | only outside inline `code` spans (GFM table cells).
func splitMarkdownTableRow(row string) []string {
	row = strings.TrimSpace(row)
	if strings.HasPrefix(row, "|") {
		row = row[1:]
	}
	if strings.HasSuffix(row, "|") {
		row = row[:len(row)-1]
	}
	var cells []string
	var cell strings.Builder
	inCode := false
	for i := 0; i < len(row); i++ {
		c := row[i]
		if c == '`' {
			inCode = !inCode
			cell.WriteByte(c)
			continue
		}
		if !inCode && c == '|' {
			cells = append(cells, cell.String())
			cell.Reset()
			continue
		}
		cell.WriteByte(c)
	}
	cells = append(cells, cell.String())
	return cells
}

func TestMarkdown_classificationColumnsStable(t *testing.T) {
	receipt := loadReceipt(t, "receipt_with_findings.json")
	clock := kpbaseline.FixedClock{T: time.Date(2026, 9, 26, 12, 0, 0, 0, time.UTC)}
	class, err := kpbaseline.Classify(receipt.Findings, nil, nil, clock, kpbaseline.ClassifyConfig{})
	if err != nil {
		t.Fatal(err)
	}
	md := RenderMarkdown(receipt, Options{Classification: &class})
	cols := tableHeaderColumnCount(md, "## Findings")
	for _, row := range tableDataRows(md, "## Findings") {
		if tableRowColumnCount(row) != cols {
			t.Fatalf("row columns %d != %d: %s", tableRowColumnCount(row), cols, row)
		}
	}
}
