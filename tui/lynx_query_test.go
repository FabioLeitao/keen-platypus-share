package main

import (
	"strings"
	"testing"
)

func TestParseLynxQueryOutputUnavailable(t *testing.T) {
	raw := `{"available":false,"reason":"pwsh não encontrado","hits":[]}`
	res, err := parseLynxQueryOutput(raw)
	if err != nil {
		t.Fatal(err)
	}
	if res.Available || len(res.Hits) > 0 {
		t.Fatalf("expected unavailable empty: %+v", res)
	}
	if formatLynxRecommendationBlock(res) != "" {
		t.Fatal("unavailable must not render block")
	}
}

func TestParseLynxQueryOutputWithHits(t *testing.T) {
	raw := `{"available":true,"hits":[{"path":"reports/old.md","distance":0.42}]}`
	res, err := parseLynxQueryOutput(raw)
	if err != nil {
		t.Fatal(err)
	}
	if !res.Available || len(res.Hits) != 1 {
		t.Fatalf("unexpected: %+v", res)
	}
	block := formatLynxRecommendationBlock(res)
	if !strings.Contains(block, "já vimos algo parecido antes (Lynx)") {
		t.Fatalf("missing lynx label: %q", block)
	}
	if !strings.Contains(block, "reports/old.md") {
		t.Fatalf("missing path: %q", block)
	}
	if !strings.Contains(block, "0.420") {
		t.Fatalf("missing distance: %q", block)
	}
}

func TestParseLynxQueryOutputAvailableEmptyHits(t *testing.T) {
	raw := `{"available":true,"hits":[]}`
	res, err := parseLynxQueryOutput(raw)
	if err != nil {
		t.Fatal(err)
	}
	if formatLynxRecommendationBlock(res) != "" {
		t.Fatal("empty hits must not render block")
	}
}

func TestBuildLynxQueryText(t *testing.T) {
	m := model{
		target: "lab.example.com",
		findings: []finding{
			{port: "22/tcp open ssh OpenSSH 9.2p1"},
		},
		cveLookupOutput: "CVE-2024-6387 score 9.8",
	}
	q := m.buildLynxQueryText()
	if !strings.Contains(q, "CVE-2024-6387") {
		t.Fatalf("missing cve: %q", q)
	}
	if !strings.Contains(q, "openssh 9.2p1") {
		t.Fatalf("missing product version: %q", q)
	}
	if !strings.Contains(q, "lab.example.com") {
		t.Fatalf("missing target: %q", q)
	}
}
