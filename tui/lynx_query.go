package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"strconv"
	"strings"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
)

const (
	lynxQueryTimeout = 5 * time.Second
	lynxQueryTopK    = 3
)

type lynxHit struct {
	Path     string
	Distance float64
}

type lynxQueryResult struct {
	Available bool
	Hits      []lynxHit
}

type lynxQueryDoneMsg struct {
	result lynxQueryResult
	err    error
}

type lynxQueryJSON struct {
	Available bool `json:"available"`
	Hits      []struct {
		Path     string  `json:"path"`
		Distance float64 `json:"distance"`
	} `json:"hits"`
}

// buildLynxQueryText monta texto de consulta a partir de CVEs (Stage 3) e
// produto+versão inequívocos (Stage 1) — nunca inventa versão ambígua.
func (m model) buildLynxQueryText() string {
	var parts []string
	seen := map[string]struct{}{}
	add := func(s string) {
		s = strings.TrimSpace(s)
		if s == "" {
			return
		}
		if _, ok := seen[s]; ok {
			return
		}
		seen[s] = struct{}{}
		parts = append(parts, s)
	}
	for _, cve := range extractCVEIDs(m.cveLookupOutput) {
		add(cve)
	}
	for _, f := range m.findings {
		ex := extractProductVersion(f.port)
		if ex.ok {
			add(fmt.Sprintf("%s %s", ex.product, ex.version))
		}
	}
	add(m.target)
	if len(parts) == 0 {
		return "Keen Platypus recon histórico"
	}
	return strings.Join(parts, " ")
}

func parseLynxQueryOutput(stdout string) (lynxQueryResult, error) {
	stdout = strings.TrimSpace(stdout)
	if stdout == "" {
		return lynxQueryResult{}, fmt.Errorf("stdout vazio")
	}
	var parsed lynxQueryJSON
	if err := json.Unmarshal([]byte(stdout), &parsed); err != nil {
		return lynxQueryResult{}, err
	}
	if !parsed.Available {
		return lynxQueryResult{Available: false}, nil
	}
	var hits []lynxHit
	for _, h := range parsed.Hits {
		path := strings.TrimSpace(h.Path)
		if path == "" {
			continue
		}
		hits = append(hits, lynxHit{Path: path, Distance: h.Distance})
	}
	return lynxQueryResult{Available: true, Hits: hits}, nil
}

func formatLynxRecommendationBlock(res lynxQueryResult) string {
	if !res.Available || len(res.Hits) == 0 {
		return ""
	}
	style := lipgloss.NewStyle().Foreground(colPrimary)
	var lines []string
	for _, h := range res.Hits {
		lines = append(lines, style.Render(fmt.Sprintf(
			"já vimos algo parecido antes (Lynx): %s (distância %.3f)",
			h.Path, h.Distance)))
	}
	return strings.Join(lines, "\n")
}

func runLynxQuery(query string) tea.Cmd {
	return func() tea.Msg {
		ctx, cancel := context.WithTimeout(context.Background(), lynxQueryTimeout)
		defer cancel()

		cmd, cmdErr := resolveKpToolContext(
			ctx,
			"kp-lynx-query",
			"--query", query,
			"--top-k", strconv.Itoa(lynxQueryTopK),
		)
		if cmdErr != nil {
			return lynxQueryDoneMsg{
				result: lynxQueryResult{Available: false},
				err:    cmdErr,
			}
		}
		var stdout bytes.Buffer
		cmd.Stdout = &stdout
		err := cmd.Run()
		if err != nil {
			return lynxQueryDoneMsg{
				result: lynxQueryResult{Available: false},
				err:    fmt.Errorf("kp-lynx-query: %w", err),
			}
		}
		parsed, parseErr := parseLynxQueryOutput(stdout.String())
		if parseErr != nil {
			return lynxQueryDoneMsg{
				result: lynxQueryResult{Available: false},
				err:    parseErr,
			}
		}
		return lynxQueryDoneMsg{result: parsed}
	}
}
