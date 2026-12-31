package kpinventory

import (
	"os"
	"sort"
	"strings"
)

// MissionCodeSecurity is the code-security mission id used by kp-inventory tool planning (#231).
const MissionCodeSecurity = "code-security"

// wholeTreeSignal is the planning reason for semgrep and gitleaks when the inventory has no signal. Like
// host.posture, it names a plan decision and is not an entry of Document.Signals.
const wholeTreeSignal = "tree.files"

// PlanCoverage mirrors receipt tools[].coverage vocabulary for planned adapters (#230 / #232).
type PlanCoverage string

const (
	PlanCoverageNotApplicable PlanCoverage = "not_applicable"
	PlanCoverageNotInstalled  PlanCoverage = "not_installed"
)

// ToolPlanEntry is one adapter row from PlanTools (pure; no subprocess).
type ToolPlanEntry struct {
	Adapter   string       `json:"adapter"`
	SignalIDs []string     `json:"signal_ids"`
	Coverage  PlanCoverage `json:"coverage"`
}

// PlanTools maps inventory signals (+ host availability) to per-adapter plan rows for a mission.
func PlanTools(doc Document, mission string) []ToolPlanEntry {
	if mission != MissionCodeSecurity {
		return nil
	}
	byID := map[string]Signal{}
	for _, s := range doc.Signals {
		byID[s.ID] = s
	}
	out := make([]ToolPlanEntry, 0, len(AllHostToolNames))
	for _, name := range AllHostToolNames {
		signalIDs := adapterSignalIDs(name, doc.Signals, byID)
		entry := ToolPlanEntry{Adapter: name, SignalIDs: signalIDs}
		if len(signalIDs) == 0 {
			entry.Coverage = PlanCoverageNotApplicable
		} else {
			// Runner maps host availability to not_installed vs completed/failed (#232).
			entry.Coverage = PlanCoverageNotInstalled
		}
		out = append(out, entry)
	}
	return out
}

func adapterSignalIDs(adapter string, signals []Signal, byID map[string]Signal) []string {
	var ids []string
	switch adapter {
	case "antq":
		if hasSignalPrefix(byID, "lang.clojure") {
			ids = append(ids, signalIDsWithPrefix(byID, "lang.clojure")...)
		}
	case "bandit", "ruff":
		if hasSignalPrefix(byID, "lang.python") {
			ids = append(ids, signalIDsWithPrefix(byID, "lang.python")...)
		}
	case "gosec", "govulncheck":
		if hasSignalPrefix(byID, "lang.go") {
			ids = append(ids, signalIDsWithPrefix(byID, "lang.go")...)
		}
	case "osv-scanner", "grype":
		ids = append(ids, signalIDsByCategory(signals, "lockfile")...)
		if len(ids) == 0 {
			ids = append(ids, manifestSignalsForOSV(byID)...)
		}
	case "oscap", "lynis":
		// Host audit of the machine running KP, not the target repo.
		// Off unless the operator sets KP_HOST_POSTURE=1.
		if os.Getenv("KP_HOST_POSTURE") == "1" {
			ids = append(ids, "host.posture")
		}
	case "semgrep", "gitleaks":
		// Source and secrets can sit in any file, and a secret stays in history after the file is gone.
		ids = allRepoSignalIDs(signals)
		if len(ids) == 0 {
			ids = []string{wholeTreeSignal}
		}
	case "hadolint":
		ids = append(ids, signalIDsWithPrefix(byID, "iac.dockerfile")...)
	case "kics", "trivy":
		ids = append(ids, signalIDsByCategory(signals, "iac")...)
	case "shellcheck":
		ids = append(ids, shellScriptSignals(byID)...)
	case "zizmor":
		if hasSignalPrefix(byID, "ci.github_actions") {
			ids = append(ids, signalIDsWithPrefix(byID, "ci.github_actions")...)
		}
	case "data-boar":
		ids = append(ids, signalIDsByCategory(signals, "data")...)
	default:
		ids = nil
	}
	ids = uniqueSorted(ids)
	return ids
}

func allRepoSignalIDs(signals []Signal) []string {
	if len(signals) == 0 {
		return nil
	}
	out := make([]string, 0, len(signals))
	for _, s := range signals {
		if s.Category == "boundary" {
			continue
		}
		out = append(out, s.ID)
	}
	return uniqueSorted(out)
}

func manifestSignalsForOSV(byID map[string]Signal) []string {
	var out []string
	for id := range byID {
		if strings.HasPrefix(id, "manifest.") {
			out = append(out, id)
		}
	}
	return uniqueSorted(out)
}

func shellScriptSignals(byID map[string]Signal) []string {
	return signalIDsWithPrefix(byID, "lang.shell")
}

func signalIDsByCategory(signals []Signal, category string) []string {
	var out []string
	for _, s := range signals {
		if s.Category == category {
			out = append(out, s.ID)
		}
	}
	return uniqueSorted(out)
}

func signalIDsWithPrefix(byID map[string]Signal, prefix string) []string {
	var out []string
	for id := range byID {
		if id == prefix || strings.HasPrefix(id, prefix+".") {
			out = append(out, id)
		}
	}
	return uniqueSorted(out)
}

func hasSignalPrefix(byID map[string]Signal, prefix string) bool {
	for id := range byID {
		if id == prefix || strings.HasPrefix(id, prefix+".") {
			return true
		}
	}
	return false
}

func uniqueSorted(in []string) []string {
	if len(in) == 0 {
		return nil
	}
	sort.Strings(in)
	out := make([]string, 0, len(in))
	for _, s := range in {
		if len(out) > 0 && out[len(out)-1] == s {
			continue
		}
		out = append(out, s)
	}
	return out
}
