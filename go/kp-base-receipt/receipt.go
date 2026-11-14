package main

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpinstructions"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const baseReceiptSchemaVersion = "1.2"

// missionCodeSecurity matches go/kp-inventory.MissionCodeSecurity.
const missionCodeSecurity = "code-security"

// baseToolOutcome is one row for tools[] on a --base phased receipt (#233).
type baseToolOutcome struct {
	Name           string
	Coverage       kpreceipt.CoverageState
	Path           string
	Version        string
	CoverageReason string
}

// baseReceiptInput is the immutable run context for buildBaseReceipt.
type baseReceiptInput struct {
	Repo               string
	BaseSHA            string
	HeadSHA            string
	Scope              string
	InstructionsDigest string
	StartedAt          string
	FinishedAt         string
	Egress             kpreceipt.EgressState
	Tools              []baseToolOutcome
	Findings           []kpreceipt.Finding
}

func phasedBaseInstructionsDigest(reviewRoot, repoDir, scope, egress string) (string, error) {
	policy, err := kppolicy.Load(repoDir)
	if err != nil {
		return "", err
	}
	bundle, err := kpinstructions.ForPhasedBaseReceipt(reviewRoot, repoDir, scope, egress, policy)
	if err != nil {
		return "", err
	}
	return bundle.Digest(), nil
}

func buildBaseReceipt(in baseReceiptInput) *kpreceipt.RunReceipt {
	scope := strings.TrimSpace(in.Scope)
	if scope == "" {
		scope = "diff"
	}
	tools := make([]kpreceipt.ToolRecord, 0, len(in.Tools))
	for _, t := range in.Tools {
		tools = append(tools, kpreceipt.ToolRecord{
			Name:           t.Name,
			Version:        t.Version,
			Path:           t.Path,
			Coverage:       t.Coverage,
			CoverageReason: t.CoverageReason,
		})
	}
	timings := kpreceipt.Timings{
		StartedAt:  in.StartedAt,
		FinishedAt: in.FinishedAt,
	}
	if ms, ok := durationMS(in.StartedAt, in.FinishedAt); ok {
		timings.DurationMS = &ms
	}
	return &kpreceipt.RunReceipt{
		SchemaVersion:      baseReceiptSchemaVersion,
		Repo:               in.Repo,
		Mission:            missionCodeSecurity,
		BaseSHA:            in.BaseSHA,
		HeadSHA:            in.HeadSHA,
		Scope:              scope,
		Tools:              tools,
		Egress:             kpreceipt.EgressRecord{State: in.Egress},
		InstructionsDigest: in.InstructionsDigest,
		Timings:            timings,
		Findings:           in.Findings,
	}
}

func writeBaseReceiptFile(path string, receipt *kpreceipt.RunReceipt) error {
	if receipt == nil {
		return fmt.Errorf("receipt is nil")
	}
	if err := kpreceipt.ValidateRunReceipt(receipt); err != nil {
		return err
	}
	data, err := json.MarshalIndent(receipt, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')
	return os.WriteFile(path, data, 0o600) //#nosec G703 -- KP-derived state/output path (XDG_STATE_HOME or CLI --out); operator-private
}

func durationMS(started, finished string) (int64, bool) {
	start, err1 := time.Parse(time.RFC3339, started)
	end, err2 := time.Parse(time.RFC3339, finished)
	if err1 != nil || err2 != nil {
		return 0, false
	}
	d := end.Sub(start)
	if d < 0 {
		return 0, false
	}
	return d.Milliseconds(), true
}
