package kpreport

import (
	"fmt"
	"strings"

	kpbaseline "github.com/DataBoar/keen-platypus/go/kp-baseline"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// RenderMarkdown formats a run receipt for developers (#236). Never implies security when verdict is incomplete.
func RenderMarkdown(receipt *kpreceipt.RunReceipt, opts Options) string {
	if receipt == nil {
		return ""
	}
	var b strings.Builder
	b.WriteString("# Code security report\n\n")
	b.WriteString(fmt.Sprintf("**Repository:** %s\n", mdCell(receipt.Repo)))
	b.WriteString(fmt.Sprintf("**Mission:** %s\n", mdCell(receipt.Mission)))
	b.WriteString(fmt.Sprintf("**Scope:** %s\n", mdCell(receipt.Scope)))
	b.WriteString(fmt.Sprintf("**Head:** %s\n\n", mdCodeSpan(receipt.HeadSHA)))

	verdict := receipt.Verdict()
	b.WriteString(fmt.Sprintf("**Verdict:** %s\n", mdCodeSpan(string(verdict))))
	b.WriteString(fmt.Sprintf("**Run complete:** %t\n", receipt.Complete()))
	b.WriteString(fmt.Sprintf("**Active findings:** %d\n\n", len(receipt.ActiveFindings())))

	if verdict == kpreceipt.VerdictIncomplete {
		b.WriteString("> **Coverage did not fully complete.** Zero findings in this report does **not** mean the repository is secure.\n\n")
	} else if verdict == kpreceipt.VerdictClean {
		b.WriteString("> Findings are empty for tools that **completed** successfully. This is not a guarantee of overall security.\n\n")
	}

	b.WriteString("## Tool coverage\n\n")
	toolRows := make([][]string, 0, len(receipt.Tools))
	for _, tool := range receipt.Tools {
		ver := tool.Version
		if ver == "" {
			ver = "—"
		}
		toolRows = append(toolRows, []string{
			mdCell(tool.Name), mdCell(ver), mdCell(string(tool.Coverage)),
		})
	}
	b.WriteString(mdTable([]string{"Tool", "Version", "Coverage"}, toolRows))
	b.WriteString("\n")
	b.WriteString(coverageNoticeSection(receipt))

	classByRule := classificationIndex(opts.Classification)
	b.WriteString("## Findings\n\n")
	active := receipt.ActiveFindings()
	if len(active) == 0 {
		b.WriteString("No active findings in tools that completed successfully.\n")
	} else {
		sortFindingsByPathClass(active)
		b.WriteString("| Tool | Rule | Location | Class | Severity | State")
		if opts.Classification != nil {
			b.WriteString(" | Baseline | Suppression")
		}
		b.WriteString(" |\n")
		b.WriteString("| --- | --- | --- | --- | --- | ---")
		if opts.Classification != nil {
			b.WriteString(" | --- | ---")
		}
		b.WriteString(" |\n")
		for _, f := range active {
			loc := formatFindingLocation(f)
			row := fmt.Sprintf("| %s | %s | %s | %s | %s | %s",
				mdCell(f.Tool), mdCell(f.RuleID), mdCell(loc), mdCell(string(ClassifyPath(f.Location.Path))), mdCell(f.ToolSeverity), mdCell(string(f.CandidateState)))
			if opts.Classification != nil {
				cf := classByRule[findingKey(f)]
				base, sup := "—", "—"
				if cf != nil {
					base = string(cf.BaselineStatus)
					sup = string(cf.SuppressionStatus)
				}
				row += fmt.Sprintf(" | %s | %s", mdCell(base), mdCell(sup))
			}
			b.WriteString(row + " |\n")
		}
		b.WriteString("\n")
	}
	b.WriteString(historyOnlyWarning(receipt))
	b.WriteString(recommendationSection(receipt))
	return b.String()
}

func formatFindingLocation(f kpreceipt.Finding) string {
	loc := fmt.Sprintf("%s:%d", f.Location.Path, f.Location.StartLine)
	if f.Commit == "" {
		return loc
	}
	short := f.Commit
	if len(short) > 12 {
		short = short[:12]
	}
	loc = fmt.Sprintf("%s @ %s (%s)", loc, f.Commit, short)
	if f.ExistsAtHead != nil && !*f.ExistsAtHead {
		loc += " history only"
	}
	return loc
}

func historyOnlyWarning(receipt *kpreceipt.RunReceipt) string {
	if receipt == nil {
		return ""
	}
	for _, f := range receipt.Findings {
		if f.ExistsAtHead != nil && !*f.ExistsAtHead {
			return "\n**history only** means the path is absent from the scanned HEAD. It does not mean the secret is safe: a secret removed from HEAD stays in git history and must be rotated. `exists_at_head` only records whether that path exists at HEAD.\n"
		}
	}
	return ""
}

func classificationIndex(c *kpbaseline.Classification) map[string]*kpbaseline.ClassifiedFinding {
	out := map[string]*kpbaseline.ClassifiedFinding{}
	if c == nil {
		return out
	}
	for i := range c.Findings {
		cf := &c.Findings[i]
		out[findingKey(cf.Finding)] = cf
	}
	return out
}

func findingKey(f kpreceipt.Finding) string {
	return f.Tool + "\x00" + f.RuleID + "\x00" + f.Location.Path + "\x00" + fmt.Sprintf("%d", f.Location.StartLine)
}

// mdTable renders a Markdown table with columns padded to the widest cell,
// including the header, so the source stays readable. Cells are assumed to be
// already escaped by mdCell/mdCodeSpan and must not contain raw '|' characters.
func mdTable(header []string, rows [][]string) string {
	cols := len(header)
	widths := make([]int, cols)
	for i, cell := range header {
		widths[i] = len(cell)
	}
	for _, row := range rows {
		for i, cell := range row {
			if i < cols && len(cell) > widths[i] {
				widths[i] = len(cell)
			}
		}
	}
	for i := range widths {
		widths[i] = max(3, widths[i])
	}
	var b strings.Builder
	writeRow := func(cells []string) {
		b.WriteString("|")
		for i, cell := range cells {
			fmt.Fprintf(&b, " %-*s |", widths[i], cell)
		}
		b.WriteString("\n")
	}
	writeRow(header)
	b.WriteString("|")
	for _, w := range widths {
		fmt.Fprintf(&b, " %-*s |", w, "---")
	}
	b.WriteString("\n")
	for _, row := range rows {
		writeRow(row)
	}
	return b.String()
}
