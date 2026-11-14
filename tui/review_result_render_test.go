package main

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreview"
)

func loadTestPhasedReport(t *testing.T, name string) *kpreview.PhasedReviewReport {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	path := filepath.Join(filepath.Dir(file), "testdata", name)
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var r kpreview.PhasedReviewReport
	if err := json.Unmarshal(b, &r); err != nil {
		t.Fatal(err)
	}
	if err := kpreview.ValidatePhasedReviewReport(&r); err != nil {
		t.Fatal(err)
	}
	return &r
}

func TestComputePhasedBadgeLimpoZeroClaims(t *testing.T) {
	r := loadTestPhasedReport(t, "phased_report_limpo.json")
	_, text := computePhasedBadge(r, nil, nil)
	if text != "LIMPO" {
		t.Fatalf("badge %q", text)
	}
}

func TestComputePhasedBadgeSemVereditoOnFailedStream(t *testing.T) {
	_, text := computePhasedBadge(nil, errors.New("boom"), errors.New("no json"))
	if text == "LIMPO" {
		t.Fatal("failed stream must not show LIMPO")
	}
	if text != "SEM VEREDITO" {
		t.Fatalf("badge %q", text)
	}
}

func TestRenderPhasedResultGoldenFromFixture(t *testing.T) {
	r := loadTestPhasedReport(t, "phased_report_strong_pr_2002.json")
	st := newPhasedResultState(r, "log line", nil, nil, "12m34s")
	out := renderPhasedResultView(st, 100, true)
	if !strings.Contains(out, "[[ ACHADOS 2 ]]") {
		t.Fatalf("missing achados badge:\n%s", out)
	}
	if !strings.Contains(out, "[ALTA]") {
		t.Fatalf("missing severity chip:\n%s", out)
	}
	if strings.Contains(out, "julgamento LLM") {
		t.Fatal("footer must not advertise j for phased result")
	}
}

func TestLocalCodeReviewFooterPointsAtPhased(t *testing.T) {
	m := model{
		reviewStarted: true,
		reviewDone:    true,
		reviewPath:    "bin/kp-health",
		width:         100,
	}
	out := m.renderCodeReviewMain(100)
	if strings.Contains(out, "julgamento LLM") {
		t.Fatal("local code-review must not advertise an on-demand LLM judgment")
	}
	if !strings.Contains(out, "não chama kp-review") {
		t.Fatal("footer must name the phased path")
	}
}

func TestComputePhasedBadgeAchados(t *testing.T) {
	r := loadTestPhasedReport(t, "phased_report_strong_pr_2002.json")
	_, text := computePhasedBadge(r, nil, nil)
	if text != "ACHADOS 2" {
		t.Fatalf("badge %q", text)
	}
}
