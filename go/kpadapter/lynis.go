package kpadapter

import (
	"context"
	"fmt"
	"os"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// LynisToolName is the adapter id for a host hardening audit.
const LynisToolName = "lynis"

const lynisReportMissingReason = "lynis report missing hardening_index"

// LynisAdapter runs lynis audit system --quick. Tests inject ToolExec.
// A stdout without hardening_index= is failed, not a clean audit.
type LynisAdapter struct {
	HeadSHA   string
	Exec      ToolExec
	Enabled   bool
	ScanScope kpinventory.ScanScope
}

func (a *LynisAdapter) Name() string { return LynisToolName }

func (a *LynisAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (res Result, err error) {
	if len(entry.SignalIDs) == 0 || !a.hostPostureEnabled() {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	// Lynis 3.1.4 searches "." for default.prf and custom.prf. root is the
	// PR tree, so the audit runs in a private empty directory instead.
	work, mkErr := makeLynisWorkDir()
	if mkErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, mkErr
	}
	defer func() {
		if rmErr := os.RemoveAll(work); rmErr != nil && err == nil && res.Coverage == kpreceipt.CoverageCompleted {
			res = Result{Coverage: kpreceipt.CoverageFailed}
			err = rmErr
		}
	}()
	args := []string{"audit", "system", "--quick"}
	execFn := toolExecOrDefault(a.Exec, nil)
	stdout, _, code, runErr := execFn(ctx, binPath, args, work)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeLynisFindings(stdout, adapterHeadSHA(a.HeadSHA))
	if err != nil {
		return Result{Coverage: kpreceipt.CoverageFailed, CoverageReason: lynisReportMissingReason}, err
	}
	version := toolVersion(ctx, binPath, []string{"--version"}, execFn, nil)
	return Result{Coverage: kpreceipt.CoverageCompleted, Findings: findings, Version: version}, nil
}

func (a *LynisAdapter) hostPostureEnabled() bool {
	return a.Enabled || os.Getenv("KP_HOST_POSTURE") == "1"
}

// makeLynisWorkDir returns an empty directory. Lynis uses it as cwd so a
// default.prf or custom.prf in the PR tree is not on the search path.
func makeLynisWorkDir() (string, error) {
	return os.MkdirTemp("", "kp-lynis-")
}

func decodeLynisFindings(stdout []byte, snapshotSHA string) ([]kpreceipt.Finding, error) {
	sawIndex := false
	var findings []kpreceipt.Finding
	for _, line := range strings.Split(string(stdout), "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "hardening_index=") {
			sawIndex = true
			continue
		}
		if !strings.HasPrefix(line, "warning[]=") {
			continue
		}
		body := strings.TrimPrefix(line, "warning[]=")
		id, _, _ := strings.Cut(body, "|")
		id = strings.TrimSpace(id)
		if id == "" {
			continue
		}
		findings = append(findings, kpreceipt.Finding{
			RuleID:         id,
			Tool:           LynisToolName,
			Location:       kpreceipt.Location{Path: "lynis-report", StartLine: 1, EndLine: 1, SnapshotSHA: snapshotSHA},
			ToolSeverity:   "medium",
			CandidateState: kpreceipt.CandidateSuspected,
		})
	}
	if !sawIndex {
		return nil, fmt.Errorf("kp-adapter: %s", lynisReportMissingReason)
	}
	return findings, nil
}
