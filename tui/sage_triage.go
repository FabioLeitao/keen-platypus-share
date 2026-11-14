package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"regexp"
	"strings"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
)

const sageTriageTimeout = 5 * time.Second

var cveIDRE = regexp.MustCompile(`CVE-\d{4}-\d+`)

type sageTriageResult struct {
	Source    string // unavailable, sage-real, embedded
	Recommend bool
	Summary   string
	Label     string
}

type sageTriageDoneMsg struct {
	result sageTriageResult
	err    error
}

type sageTriageJSON struct {
	TriageSource      string `json:"triage_source"`
	TriageLabel       string `json:"triage_label"`
	RecommendDeepTest bool   `json:"recommend_deep_test"`
	Summary           string `json:"summary"`
}

func sageEnvConfigured() bool {
	endpoint := strings.TrimSpace(os.Getenv("KP_SAGE_ENDPOINT"))
	license := strings.TrimSpace(os.Getenv("KP_SAGE_LICENSE_JWT_FILE"))
	if endpoint == "" || license == "" {
		return false
	}
	if _, err := os.Stat(license); err != nil { //#nosec G703 -- operator-configured license path (SAGE_LICENSE_STUDIO); Stat before use
		return false
	}
	return true
}

func extractCVEIDs(text string) []string {
	seen := map[string]struct{}{}
	var out []string
	for _, m := range cveIDRE.FindAllString(text, -1) {
		if _, ok := seen[m]; ok {
			continue
		}
		seen[m] = struct{}{}
		out = append(out, m)
	}
	return out
}

func (m model) buildSageFindingJSON() []byte {
	lines := make([]string, 0, len(m.findings))
	for _, f := range m.findings {
		lines = append(lines, f.port)
	}
	cves := extractCVEIDs(m.cveLookupOutput)
	level := "warning"
	if len(cves) > 0 {
		level = "error"
	}
	evidence := ""
	if m.activeFind >= 0 && m.activeFind < len(m.findings) {
		evidence = m.findings[m.activeFind].port
	}
	payload := map[string]any{
		"target":            m.target,
		"level":             level,
		"message":           fmt.Sprintf("%d achado(s) recon; evidência Stages 1–3 disponível", len(m.findings)),
		"findings":          lines,
		"cves":              cves,
		"evidence_verbatim": evidence,
	}
	if len(cves) > 0 {
		payload["cve_id"] = cves[0]
	}
	b, _ := json.Marshal(payload)
	return b
}

func parseSageTriageOutput(stdout string) (sageTriageResult, error) {
	stdout = strings.TrimSpace(stdout)
	if stdout == "" {
		return sageTriageResult{}, fmt.Errorf("stdout vazio")
	}
	var parsed sageTriageJSON
	if err := json.Unmarshal([]byte(stdout), &parsed); err != nil {
		return sageTriageResult{}, err
	}
	source := strings.TrimSpace(parsed.TriageSource)
	if source != "sage-real" && source != "embedded" {
		return sageTriageResult{}, fmt.Errorf("triage_source inválido: %q", source)
	}
	return sageTriageResult{
		Source:    source,
		Recommend: parsed.RecommendDeepTest,
		Summary:   strings.TrimSpace(parsed.Summary),
		Label:     strings.TrimSpace(parsed.TriageLabel),
	}, nil
}

func formatSageRecommendationLine(res sageTriageResult) string {
	if res.Source == "" || res.Source == "unavailable" {
		return "sem recomendação disponível"
	}
	src := "Sage (bestiário)"
	style := lipgloss.NewStyle().Foreground(colPrimary)
	if res.Source == "embedded" {
		src = "Embarcado (Sage indisponível — não é triagem Sage real)"
		style = lipgloss.NewStyle().Foreground(colWarn)
	}
	action := "não recomenda escalar"
	if res.Recommend {
		action = "recomenda escalar"
	}
	summary := res.Summary
	if summary == "" {
		summary = "(sem summary)"
	}
	return style.Render(fmt.Sprintf("%s: %s — %s", src, action, summary))
}

func runSageTriage(findingJSON []byte) tea.Cmd {
	return func() tea.Msg {
		ctx, cancel := context.WithTimeout(context.Background(), sageTriageTimeout)
		defer cancel()

		cmd, cmdErr := resolveKpToolContext(ctx, "kp-sage-triage")
		if cmdErr != nil {
			return sageTriageDoneMsg{
				result: sageTriageResult{Source: "unavailable"},
				err:    cmdErr,
			}
		}
		cmd.Stdin = bytes.NewReader(findingJSON)
		var stdout bytes.Buffer
		cmd.Stdout = &stdout
		err := cmd.Run()
		if err != nil {
			return sageTriageDoneMsg{
				result: sageTriageResult{Source: "unavailable"},
				err:    fmt.Errorf("kp-sage-triage: %w", err),
			}
		}
		parsed, parseErr := parseSageTriageOutput(stdout.String())
		if parseErr != nil {
			return sageTriageDoneMsg{
				result: sageTriageResult{Source: "unavailable"},
				err:    parseErr,
			}
		}
		return sageTriageDoneMsg{result: parsed}
	}
}

func (m model) enterDeepTestPhase() (model, tea.Cmd) {
	m = m.focusDeepTestField(m.deepTestFocus)
	if (m.sageTriageStarted && m.lynxQueryStarted) || m.deepTestLoading || m.deepTestDone {
		return m, nil
	}
	var cmds []tea.Cmd

	if !m.sageTriageStarted {
		m.sageTriageStarted = true
		if !sageEnvConfigured() {
			m.sageTriageDisplay = formatSageRecommendationLine(sageTriageResult{Source: "unavailable"})
		} else {
			m.sageTriageLoading = true
			cmds = append(cmds, runSageTriage(m.buildSageFindingJSON()))
		}
	}

	if !m.lynxQueryStarted {
		m.lynxQueryStarted = true
		m.lynxQueryLoading = true
		cmds = append(cmds, runLynxQuery(m.buildLynxQueryText()))
	}

	switch len(cmds) {
	case 0:
		return m, nil
	case 1:
		return m, cmds[0]
	default:
		return m, tea.Batch(cmds...)
	}
}
