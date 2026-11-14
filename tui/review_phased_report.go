package main

import (
	"encoding/json"
	"fmt"
	"os"
	"sort"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreview"
)

// preparePhasedJSONOutPath returns a path that does not exist yet (for kp-review-phased --json-out O_EXCL).
func preparePhasedJSONOutPath() (string, error) {
	dir := os.TempDir()
	name := fmt.Sprintf("kp-tui-phased-report-%d-*.json", os.Getpid())
	f, err := os.CreateTemp(dir, name)
	if err != nil {
		return "", err
	}
	path := f.Name()
	_ = f.Close()
	if err := os.Remove(path); err != nil {
		return "", err
	}
	return path, nil
}

func appendPhasedJSONOutArg(args []string, jsonPath string) []string {
	out := append([]string(nil), args...)
	return append(out, "--json-out", jsonPath)
}

func loadPhasedReviewReport(path string) (*kpreview.PhasedReviewReport, error) {
	if strings.TrimSpace(path) == "" {
		return nil, fmt.Errorf("caminho do relatório vazio")
	}
	b, err := os.ReadFile(path) //#nosec G304 -- KP-derived state/output path (XDG_STATE_HOME or CLI --out); operator-private
	if err != nil {
		return nil, err
	}
	var r kpreview.PhasedReviewReport
	if err := json.Unmarshal(b, &r); err != nil {
		return nil, err
	}
	if err := kpreview.ValidatePhasedReviewReport(&r); err != nil {
		return nil, err
	}
	return &r, nil
}

type phasedBadgeKind string

const (
	phasedBadgeAchados     phasedBadgeKind = "achados"
	phasedBadgeLimpo       phasedBadgeKind = "limpo"
	phasedBadgeSemVeredito phasedBadgeKind = "sem_veredito"
	phasedBadgeErro        phasedBadgeKind = "erro"
)

func computePhasedBadge(report *kpreview.PhasedReviewReport, streamErr error, parseErr error) (phasedBadgeKind, string) {
	if report == nil || parseErr != nil {
		if streamErr != nil {
			return phasedBadgeSemVeredito, "SEM VEREDITO"
		}
		return phasedBadgeErro, "ERRO"
	}
	if report.Counters.Confirmed > 0 {
		return phasedBadgeAchados, fmt.Sprintf("ACHADOS %d", report.Counters.Confirmed)
	}
	switch report.Status {
	case "failed", "error", "external_not_authorized":
		return phasedBadgeSemVeredito, "SEM VEREDITO"
	}
	if report.Counters.Claims == 0 {
		return phasedBadgeLimpo, "LIMPO"
	}
	// Claims exist but none confirmed (all refuted/unverified) — still a completed verdict pass.
	if report.Counters.Confirmed == 0 && report.Counters.Unverified > 0 {
		return phasedBadgeSemVeredito, "SEM VEREDITO"
	}
	return phasedBadgeLimpo, "LIMPO"
}

type phasedListRow struct {
	claim   kpreview.PhasedReviewClaim
	visible bool
}

func severityRank(s string) int {
	switch strings.ToUpper(s) {
	case "HIGH":
		return 0
	case "MEDIUM":
		return 1
	default:
		return 2
	}
}

func buildPhasedListRows(report *kpreview.PhasedReviewReport, showRefuted bool) []phasedListRow {
	if report == nil {
		return nil
	}
	var confirmed, unverified, refuted []kpreview.PhasedReviewClaim
	for _, c := range report.Claims {
		switch c.Verdict {
		case "confirmed":
			confirmed = append(confirmed, c)
		case "refuted":
			refuted = append(refuted, c)
		default:
			unverified = append(unverified, c)
		}
	}
	sort.Slice(confirmed, func(i, j int) bool {
		ri, rj := severityRank(confirmed[i].Severity), severityRank(confirmed[j].Severity)
		if ri != rj {
			return ri < rj
		}
		return confirmed[i].File+confirmed[i].Line < confirmed[j].File+confirmed[j].Line
	})
	var out []phasedListRow
	for _, c := range confirmed {
		out = append(out, phasedListRow{claim: c, visible: true})
	}
	for _, c := range unverified {
		out = append(out, phasedListRow{claim: c, visible: true})
	}
	if showRefuted {
		for _, c := range refuted {
			out = append(out, phasedListRow{claim: c, visible: true})
		}
	}
	return out
}

func severityChipPT(sev string, noColor bool) string {
	label := "BAIXA"
	switch strings.ToUpper(sev) {
	case "HIGH":
		label = "ALTA"
	case "MEDIUM":
		label = "MÉDIA"
	}
	if noColor {
		return "[" + label + "]"
	}
	return label
}

func diffTagPT(inDiff bool) string {
	if inDiff {
		return ""
	}
	return "fora do diff (pré-existente)"
}

func oneLineClaim(s string, max int) string {
	s = strings.Join(strings.Fields(s), " ")
	if max > 0 && len(s) > max {
		return s[:max-1] + "…"
	}
	return s
}

func phasedCountersLine(report *kpreview.PhasedReviewReport, elapsed string) string {
	if report == nil {
		return ""
	}
	return fmt.Sprintf(
		"arquivos %d · alegações %d · confirmadas %d · refutadas %d · sem veredito %d · cap %d · %s",
		report.Counters.FilesReviewed,
		report.Counters.Claims,
		report.Counters.Confirmed,
		report.Counters.Refuted,
		report.Counters.Unverified,
		report.Counters.SkippedByCap,
		elapsed,
	)
}

func formatPhasedDetailBody(c kpreview.PhasedReviewClaim) string {
	var b strings.Builder
	b.WriteString("Alegação:\n")
	b.WriteString(c.Claim)
	b.WriteString("\n\nEvidência:\n")
	b.WriteString(c.Evidence)
	b.WriteString("\n\nRefutação:\n")
	b.WriteString(c.Refutation)
	b.WriteString(fmt.Sprintf("\n\nVeredito: %s · tier %s · perfil %s", c.Verdict, c.Tier, c.Profile))
	return b.String()
}
