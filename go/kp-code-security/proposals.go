package kpcodesecurity

import (
	"encoding/json"
	"fmt"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"

	kpbaseline "github.com/DataBoar/keen-platypus/go/kp-baseline"
	"github.com/DataBoar/keen-platypus/go/kpgit"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const (
	proposalsFileName    = "proposals.json"
	crossRunDedupNone    = "none"
	crossRunDedupHistory = "history"
)

// IssueProposal is a human-opened issue suggestion (#244); never auto-filed.
type IssueProposal struct {
	Fingerprint    string             `json:"fingerprint"`
	RuleID         string             `json:"rule_id"`
	Location       kpreceipt.Location `json:"location"`
	Severity       string             `json:"severity"`
	SuggestedTitle string             `json:"suggested_title"`
}

// AlreadyProposedEntry is a finding still eligible for proposal but deduped across runs.
type AlreadyProposedEntry struct {
	Fingerprint        string             `json:"fingerprint"`
	FirstProposedRunID string             `json:"first_proposed_run_id"`
	RuleID             string             `json:"rule_id"`
	Location           kpreceipt.Location `json:"location"`
	Severity           string             `json:"severity"`
	SuggestedTitle     string             `json:"suggested_title"`
}

type proposalsDocument struct {
	CrossRunDedup   string                 `json:"cross_run_dedup"`
	Proposals       []IssueProposal        `json:"proposals"`
	AlreadyProposed []AlreadyProposedEntry `json:"already_proposed,omitempty"`
}

type proposalWriteOptions struct {
	PriorProposed map[string]string
}

func classifyPeriodicFindings(repoRoot string, headSHA string, policy kppolicy.Policy, findings []kpreceipt.Finding) (kpbaseline.Classification, error) {
	trustedRef := periodicBaselineTrustedRef(repoRoot, headSHA)
	baseline, suppressions, err := loadBaselineAndSuppressions(repoRoot, policy, trustedRef)
	if err != nil {
		return kpbaseline.Classification{}, err
	}
	return kpbaseline.Classify(findings, baseline, suppressions, kpbaseline.SystemClock{}, kpbaseline.ClassifyConfig{
		MaxSuppressionDays: policy.MaxSuppressionDays,
	})
}

// writeProposals writes proposals.json for periodic runs. Returns fingerprints newly proposed.
func writeProposals(outDir string, class kpbaseline.Classification, opts proposalWriteOptions) ([]string, error) {
	candidates := proposalsFromClassification(class)
	useHistory := opts.PriorProposed != nil
	doc := proposalsDocument{CrossRunDedup: crossRunDedupNone}
	if useHistory {
		doc.CrossRunDedup = crossRunDedupHistory
	}
	var newFPs []string
	for _, p := range candidates {
		if useHistory {
			if runID, ok := opts.PriorProposed[p.Fingerprint]; ok {
				doc.AlreadyProposed = append(doc.AlreadyProposed, alreadyProposedFromProposal(p, runID))
				continue
			}
		}
		doc.Proposals = append(doc.Proposals, p)
		newFPs = append(newFPs, p.Fingerprint)
	}
	sortAlreadyProposed(doc.AlreadyProposed)
	if !useHistory && len(doc.Proposals) == 0 {
		return nil, nil
	}
	if useHistory && len(doc.Proposals) == 0 && len(doc.AlreadyProposed) == 0 {
		return nil, nil
	}
	data, err := json.MarshalIndent(doc, "", "  ")
	if err != nil {
		return nil, err
	}
	data = append(data, '\n')
	path := filepath.Join(outDir, proposalsFileName)
	if err := writeFileAtomic(path, outDir, data); err != nil {
		return nil, err
	}
	return newFPs, nil
}

func alreadyProposedFromProposal(p IssueProposal, firstRunID string) AlreadyProposedEntry {
	return AlreadyProposedEntry{
		Fingerprint:        p.Fingerprint,
		FirstProposedRunID: firstRunID,
		RuleID:             p.RuleID,
		Location:           p.Location,
		Severity:           p.Severity,
		SuggestedTitle:     p.SuggestedTitle,
	}
}

func sortAlreadyProposed(in []AlreadyProposedEntry) {
	sort.Slice(in, func(i, j int) bool {
		return in[i].Fingerprint < in[j].Fingerprint
	})
}

func proposalsFromClassification(class kpbaseline.Classification) []IssueProposal {
	var out []IssueProposal
	for _, cf := range class.Findings {
		if cf.BaselineStatus != kpbaseline.BaselineStatusNew {
			continue
		}
		if cf.SuppressionStatus == kpbaseline.SuppressionStatusActive {
			continue
		}
		out = append(out, IssueProposal{
			Fingerprint:    cf.Fingerprint,
			RuleID:         cf.Finding.RuleID,
			Location:       cf.Finding.Location,
			Severity:       cf.Finding.ToolSeverity,
			SuggestedTitle: suggestedIssueTitle(cf.Finding),
		})
	}
	return out
}

func suggestedIssueTitle(f kpreceipt.Finding) string {
	return fmt.Sprintf("[%s] %s at %s:%d", f.ToolSeverity, f.RuleID, f.Location.Path, f.Location.StartLine)
}

func periodicBaselineTrustedRef(repoRoot, headSHA string) string {
	headSHA = strings.TrimSpace(headSHA)
	if headSHA == "" {
		return ""
	}
	bin, err := kpgit.TrustedTool(repoRoot, "git")
	if err != nil {
		return ""
	}
	if err := exec.Command(bin, "-C", repoRoot, "cat-file", "-e", headSHA+"^{commit}").Run(); err != nil { //#nosec G204 -- path is TrustedTool, outside the target
		return ""
	}
	return headSHA
}
