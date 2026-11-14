package kpreport

import (
	"fmt"
	"sort"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const recommendationLookFirstLimit = 20

const (
	reasonNoDecisiveOutcome = "no validator produced a decisive outcome"
	reasonSafeReproDisabled = "safe reproduction disabled"
)

type reasonGroup struct {
	tool   string
	rule   string
	class  PathClass
	reason string
	count  int
}

func recommendationSection(receipt *kpreceipt.RunReceipt) string {
	if receipt == nil || receipt.CandidatesSummary == nil {
		return ""
	}
	var b strings.Builder
	b.WriteString("\n## Recommendation\n\n")
	b.WriteString("Candidate validation ran. Dismissed findings stay on the receipt and do not affect the verdict.\n\n")
	b.WriteString(recommendationCounts(receipt.Findings))
	b.WriteString(recommendationLookFirst(receipt.Findings))
	b.WriteString(recommendationGrouped("Inconclusive", receipt.Findings, kpreceipt.CandidateInconclusive))
	b.WriteString(recommendationGrouped("Dismissed", receipt.Findings, kpreceipt.CandidateDismissed))
	return b.String()
}

func recommendationCounts(findings []kpreceipt.Finding) string {
	type tally struct {
		suspected, validating, confirmed, dismissed, inconclusive int
	}
	byClass := map[PathClass]*tally{}
	for _, class := range []PathClass{PathClassProduction, PathClassScripts, PathClassDocs, PathClassTests, PathClassFixtures} {
		byClass[class] = &tally{}
	}
	for _, f := range findings {
		row := byClass[ClassifyPath(f.Location.Path)]
		switch f.CandidateState {
		case kpreceipt.CandidateSuspected:
			row.suspected++
		case kpreceipt.CandidateValidating:
			row.validating++
		case kpreceipt.CandidateConfirmed:
			row.confirmed++
		case kpreceipt.CandidateDismissed:
			row.dismissed++
		case kpreceipt.CandidateInconclusive:
			row.inconclusive++
		}
	}
	var b strings.Builder
	b.WriteString("### Counts\n\n")
	b.WriteString("| Class | suspected | validating | confirmed | dismissed | inconclusive |\n")
	b.WriteString("| --- | --- | --- | --- | --- | --- |\n")
	for _, class := range []PathClass{PathClassProduction, PathClassScripts, PathClassDocs, PathClassTests, PathClassFixtures} {
		row := byClass[class]
		b.WriteString(fmt.Sprintf("| %s | %d | %d | %d | %d | %d |\n",
			class, row.suspected, row.validating, row.confirmed, row.dismissed, row.inconclusive))
	}
	b.WriteString("\n")
	return b.String()
}

func recommendationLookFirst(findings []kpreceipt.Finding) string {
	var eyes []kpreceipt.Finding
	for _, f := range findings {
		if f.CandidateState != kpreceipt.CandidateInconclusive {
			continue
		}
		if ClassifyPath(f.Location.Path) != PathClassProduction {
			continue
		}
		eyes = append(eyes, f)
	}
	sort.SliceStable(eyes, func(i, j int) bool {
		return severityRank(eyes[i].ToolSeverity) < severityRank(eyes[j].ToolSeverity)
	})
	var b strings.Builder
	b.WriteString("### Look here first\n\n")
	if len(eyes) == 0 {
		b.WriteString("No inconclusive findings in production.\n\n")
		return b.String()
	}
	limit := recommendationLookFirstLimit
	if len(eyes) < limit {
		limit = len(eyes)
	}
	b.WriteString("Inconclusive findings in production, highest severity first.\n\n")
	for _, f := range eyes[:limit] {
		reason := f.CandidateReason
		if reason == "" {
			reason = "—"
		}
		b.WriteString(fmt.Sprintf("- %s %s %s %s — %s\n",
			mdCell(formatFindingLocation(f)), mdCell(f.Tool), mdCell(f.RuleID), mdCell(f.ToolSeverity), mdCell(reason)))
	}
	if rest := len(eyes) - limit; rest > 0 {
		b.WriteString(fmt.Sprintf("\n%d more production inconclusive findings are in the counts below.\n", rest))
	}
	b.WriteString("\n")
	return b.String()
}

func recommendationGrouped(title string, findings []kpreceipt.Finding, state kpreceipt.CandidateState) string {
	groups := map[string]*reasonGroup{}
	var order []string
	for _, f := range findings {
		if f.CandidateState != state {
			continue
		}
		key := f.Tool + "\x00" + f.RuleID + "\x00" + string(ClassifyPath(f.Location.Path)) + "\x00" + f.CandidateReason
		g, ok := groups[key]
		if !ok {
			g = &reasonGroup{
				tool:   f.Tool,
				rule:   f.RuleID,
				class:  ClassifyPath(f.Location.Path),
				reason: f.CandidateReason,
			}
			groups[key] = g
			order = append(order, key)
		}
		g.count++
	}
	var b strings.Builder
	b.WriteString("### " + title + "\n\n")
	if len(order) == 0 {
		b.WriteString("None.\n\n")
		return b.String()
	}
	sort.SliceStable(order, func(i, j int) bool {
		a, c := groups[order[i]], groups[order[j]]
		if pathClassRank(a.class) != pathClassRank(c.class) {
			return pathClassRank(a.class) < pathClassRank(c.class)
		}
		if a.count != c.count {
			return a.count > c.count
		}
		if a.tool != c.tool {
			return a.tool < c.tool
		}
		return a.rule < c.rule
	})
	b.WriteString("| Tool | Rule | Class | Reason | Count |\n")
	b.WriteString("| --- | --- | --- | --- | --- |\n")
	for _, key := range order {
		g := groups[key]
		reason := g.reason
		if reason == "" {
			reason = "—"
		}
		b.WriteString(fmt.Sprintf("| %s | %s | %s | %s | %d |\n",
			mdCell(g.tool), mdCell(g.rule), mdCell(string(g.class)), mdCell(reason), g.count))
	}
	b.WriteString("\n")
	return b.String()
}
