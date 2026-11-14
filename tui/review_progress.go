package main

import (
	"fmt"
	"regexp"
	"strings"
)

type phasedStageID int

const (
	stageNone phasedStageID = 0
	stage1    phasedStageID = 1
	stage15   phasedStageID = 15
	stage2    phasedStageID = 2
	stage3    phasedStageID = 3
	stage4    phasedStageID = 4
)

type phasedStageState int

const (
	stagePending phasedStageState = 0
	stageActive  phasedStageState = 1
	stageDone    phasedStageState = 2
	stageSkipped phasedStageState = 3
)

type phasedProgress struct {
	stages      map[phasedStageID]phasedStageState
	activeStage phasedStageID
	stage2Done  int
	stage2Total int
	stage3Done  int
	stage3Total int
	currentTask string
	callLines   []string
	noteCounts  map[string]int
}

func newPhasedProgress() phasedProgress {
	return phasedProgress{
		stages: map[phasedStageID]phasedStageState{
			stage1:  stagePending,
			stage15: stagePending,
			stage2:  stagePending,
			stage3:  stagePending,
			stage4:  stagePending,
		},
		noteCounts: map[string]int{},
	}
}

var (
	rePhasedStageHeader = regexp.MustCompile(`=== kp-review-phased: Estágio (\d+(?:\.\d+)?)`)
	rePhasedAsk         = regexp.MustCompile(`^\s*…\s+(.+)$`)
	reHarnessOK         = regexp.MustCompile(`^\s*-\s+(\S+)\s+([^:]+):\s+ok em (\d+)s`)
	reHarnessFail       = regexp.MustCompile(`^\s*-\s+(\S+)\s+([^:]+):\s+falhou`)
	reTier0Skip         = regexp.MustCompile(`tier-0|Estágio 1\.5|1\.5`)
	reForkNote          = regexp.MustCompile(`fork indisponível no ACP: sessão nova`)
)

func (p *phasedProgress) ingestLine(line string) {
	trim := strings.TrimSpace(line)
	if m := rePhasedStageHeader.FindStringSubmatch(trim); len(m) == 2 {
		id := parseStageNum(m[1])
		if id != stageNone {
			order := []phasedStageID{stage1, stage15, stage2, stage3, stage4}
			for _, k := range order {
				if k == id {
					break
				}
				if p.stages[k] == stageActive {
					p.stages[k] = stageDone
				}
			}
			p.activeStage = id
			if strings.Contains(trim, "omitido") || strings.Contains(trim, "pulado") {
				p.stages[id] = stageSkipped
			} else {
				p.stages[id] = stageActive
			}
		}
		return
	}
	if strings.Contains(trim, "estágio 1 omitido") || strings.Contains(trim, "--diff-only") {
		p.stages[stage1] = stageSkipped
	}
	if reTier0Skip.MatchString(trim) && (strings.Contains(trim, "pulado") || strings.Contains(trim, "indisponível") || strings.Contains(trim, "Remora não configurado")) {
		p.stages[stage15] = stageSkipped
	}
	if m := rePhasedAsk.FindStringSubmatch(trim); len(m) == 2 {
		p.currentTask = strings.TrimSpace(m[1])
		return
	}
	if reForkNote.MatchString(trim) {
		key := "fork indisponível no ACP: sessão nova"
		p.noteCounts[key]++
		return
	}
	if m := reHarnessOK.FindStringSubmatch(trim); len(m) == 4 {
		stageID := m[1]
		target := strings.TrimSpace(m[2])
		secs := m[3]
		prof := harnessProfileFromLine(trim)
		p.callLines = append(p.callLines, fmt.Sprintf("%s %s ✓ %ss · %s", stageID, shortFile(target), secs, prof))
		if len(p.callLines) > 40 {
			p.callLines = p.callLines[len(p.callLines)-40:]
		}
		if p.activeStage == stage2 {
			p.stage2Done++
		}
		if p.activeStage == stage3 {
			p.stage3Done++
		}
		return
	}
	if m := reHarnessFail.FindStringSubmatch(trim); len(m) == 3 {
		stageID := m[1]
		target := strings.TrimSpace(m[2])
		prof := harnessProfileFromLine(trim)
		p.callLines = append(p.callLines, fmt.Sprintf("%s %s ✗ · %s", stageID, shortFile(target), prof))
		if len(p.callLines) > 40 {
			p.callLines = p.callLines[len(p.callLines)-40:]
		}
	}
}

func parseStageNum(s string) phasedStageID {
	switch s {
	case "1":
		return stage1
	case "1.5":
		return stage15
	case "2":
		return stage2
	case "3":
		return stage3
	case "4":
		return stage4
	default:
		return stageNone
	}
}

func harnessProfileFromLine(line string) string {
	// Prefer tier label inside brackets: "... [acp ...; egress=external, redigido]"
	if i := strings.Index(line, "["); i >= 0 {
		rest := line[i+1:]
		if j := strings.Index(rest, "]"); j > 0 {
			inside := rest[:j]
			if k := strings.Index(inside, "egress="); k >= 0 {
				eg := strings.TrimSpace(inside[k+len("egress="):])
				if eg != "" {
					return strings.Split(eg, ";")[0]
				}
			}
			parts := strings.Fields(inside)
			if len(parts) > 0 {
				return parts[0]
			}
		}
	}
	return "harness"
}

func shortFile(path string) string {
	path = strings.TrimSpace(path)
	if i := strings.LastIndex(path, "/"); i >= 0 {
		return path[i+1:]
	}
	return path
}

func (p phasedProgress) renderStageStrip() string {
	var parts []string
	parts = append(parts, p.renderOneStage(stage1, "1"))
	parts = append(parts, p.renderOneStage(stage15, "1.5"))
	parts = append(parts, p.renderOneStage(stage2, "2"))
	parts = append(parts, p.renderOneStage(stage3, "3"))
	parts = append(parts, p.renderOneStage(stage4, "4"))
	return "Estágio " + strings.Join(parts, " · ")
}

func (p phasedProgress) renderOneStage(id phasedStageID, label string) string {
	st := p.stages[id]
	suffix := ""
	switch st {
	case stageDone:
		suffix = " ✓"
	case stageSkipped:
		if id == stage15 {
			suffix = " pulado (Remora não configurado)"
		} else {
			suffix = " pulado"
		}
	case stageActive:
		suffix = " ▸"
		if id == stage2 && p.stage2Total > 0 {
			suffix += fmt.Sprintf(" %d/%d", p.stage2Done, p.stage2Total)
		}
		if id == stage3 && p.stage3Total > 0 {
			suffix += fmt.Sprintf(" %d/%d", p.stage3Done, p.stage3Total)
		}
	default:
		suffix = ""
	}
	return label + suffix
}

func (p phasedProgress) renderNoteDedupe() string {
	if len(p.noteCounts) == 0 {
		return ""
	}
	var b strings.Builder
	for note, n := range p.noteCounts {
		if n <= 1 {
			b.WriteString(note)
		} else {
			b.WriteString(fmt.Sprintf("%s (×%d)", note, n))
		}
		b.WriteString("\n")
	}
	return strings.TrimRight(b.String(), "\n")
}

func (p phasedProgress) renderCallTail(n int) string {
	if len(p.callLines) == 0 {
		return ""
	}
	start := 0
	if len(p.callLines) > n {
		start = len(p.callLines) - n
	}
	return strings.Join(p.callLines[start:], " · ")
}

func renderLiveProgressPanel(p phasedProgress, elapsed string, logPath string, scroll int, height int) string {
	var b strings.Builder
	b.WriteString(fmt.Sprintf("tempo: %s\n", elapsed))
	if logPath != "" {
		b.WriteString("log: " + logPath + "\n\n")
	}
	b.WriteString(p.renderStageStrip())
	b.WriteString("\n")
	if p.currentTask != "" {
		b.WriteString("agora: " + p.currentTask + "\n")
	}
	if tail := p.renderCallTail(6); tail != "" {
		b.WriteString(tail + "\n")
	}
	if notes := p.renderNoteDedupe(); notes != "" {
		b.WriteString(notes + "\n")
	}
	return b.String()
}
