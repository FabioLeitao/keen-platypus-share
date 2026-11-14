package main

import (
	"strings"
	"testing"
)

func TestPhasedProgressDedupeForkNote(t *testing.T) {
	p := newPhasedProgress()
	p.ingestLine("fork indisponível no ACP: sessão nova")
	p.ingestLine("fork indisponível no ACP: sessão nova")
	p.ingestLine("fork indisponível no ACP: sessão nova")
	out := p.renderNoteDedupe()
	if !strings.Contains(out, "×3") {
		t.Fatalf("expected deduped note, got %q", out)
	}
}

func TestPhasedProgressHarnessCondensedLine(t *testing.T) {
	p := newPhasedProgress()
	p.activeStage = stage2
	p.ingestLine("  - candidates guard.py: ok em 11s [acp sess; egress=openrouter]")
	if len(p.callLines) != 1 {
		t.Fatalf("calls %v", p.callLines)
	}
	if !strings.Contains(p.callLines[0], "guard.py") || !strings.Contains(p.callLines[0], "11s") {
		t.Fatalf("line %q", p.callLines[0])
	}
}

func TestPhasedProgressStageStrip(t *testing.T) {
	p := newPhasedProgress()
	p.ingestLine("=== kp-review-phased: Estágio 1 (kp-code-review determinístico, por arquivo alterado) ===")
	p.ingestLine("=== kp-review-phased: Estágio 1.5 (tier-0 CLJ Remora externo) ===")
	p.ingestLine("=== kp-review-phased: Estágio 2 — perguntas por arquivo (matriz: pr.json) ===")
	p.ingestLine("tier-0 pulado: Remora não configurado")
	strip := p.renderStageStrip()
	if !strings.Contains(strip, "1 ✓") || !strings.Contains(strip, "1.5 pulado") {
		t.Fatalf("strip %q", strip)
	}
}
