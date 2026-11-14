package main

import (
	"strings"
	"testing"
)

func TestExtractCVEIDs(t *testing.T) {
	text := "CVE-2024-6387 regopenssh\nCVE-2024-6387 dup\nCVE-2023-1234 other"
	got := extractCVEIDs(text)
	if len(got) != 2 {
		t.Fatalf("expected 2 unique CVEs, got %v", got)
	}
	if got[0] != "CVE-2024-6387" || got[1] != "CVE-2023-1234" {
		t.Fatalf("unexpected order/content: %v", got)
	}
}

func TestParseSageTriageOutputSageReal(t *testing.T) {
	raw := `{
  "triage_source": "sage-real",
  "triage_label": "triagem Sage (bestiário)",
  "recommend_deep_test": true,
  "summary": "Sage stub: escalar deep-test"
}`
	res, err := parseSageTriageOutput(raw)
	if err != nil {
		t.Fatal(err)
	}
	if res.Source != "sage-real" || !res.Recommend {
		t.Fatalf("unexpected result: %+v", res)
	}
	line := formatSageRecommendationLine(res)
	if !strings.Contains(line, "Sage (bestiário)") {
		t.Fatalf("missing sage label: %q", line)
	}
	if !strings.Contains(line, "recomenda escalar") {
		t.Fatalf("missing recommend action: %q", line)
	}
}

func TestParseSageTriageOutputEmbedded(t *testing.T) {
	raw := `{
  "triage_source": "embedded",
  "triage_label": "julgamento embarcado (Sage indisponível)",
  "recommend_deep_test": false,
  "summary": "monitorar"
}`
	res, err := parseSageTriageOutput(raw)
	if err != nil {
		t.Fatal(err)
	}
	line := formatSageRecommendationLine(res)
	if !strings.Contains(line, "Embarcado") {
		t.Fatalf("expected embedded label: %q", line)
	}
	if strings.Contains(line, "bestiário") {
		t.Fatalf("must not look like sage-real: %q", line)
	}
}

func TestBuildSageFindingJSON(t *testing.T) {
	m := model{
		target: "lab.example.com",
		findings: []finding{
			{port: "22/tcp open ssh OpenSSH 9.2"},
		},
		activeFind:      0,
		cveLookupOutput: "CVE-2024-6387 score 9.8",
	}
	b := m.buildSageFindingJSON()
	if !strings.Contains(string(b), "lab.example.com") {
		t.Fatalf("missing target: %s", b)
	}
	if !strings.Contains(string(b), "CVE-2024-6387") {
		t.Fatalf("missing cve: %s", b)
	}
}
