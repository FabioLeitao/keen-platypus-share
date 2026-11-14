package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"

	"github.com/DataBoar/keen-platypus/go/kpconfigguard"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
	"github.com/DataBoar/keen-platypus/go/kpreview"
)

type diffPrepJSON struct {
	OK           bool            `json:"ok"`
	BaseSHA      string          `json:"base_sha"`
	HeadSHA      string          `json:"head_sha"`
	ChangedFiles json.RawMessage `json:"changed_files"`
	AddedLines   json.RawMessage `json:"added_lines"`
}

func trustFindingsFromDiffJSON(path string) ([]kpreceipt.Finding, int, int, error) {
	if path == "" {
		return nil, 0, 0, nil
	}
	data, err := os.ReadFile(path) //#nosec G304,G703 -- operator-supplied CLI path or KP-derived path; not from untrusted input
	if err != nil {
		return nil, 0, 0, err
	}
	var doc diffPrepJSON
	if err := json.Unmarshal(data, &doc); err != nil {
		return nil, 0, 0, fmt.Errorf("diff json: %w", err)
	}
	if !doc.OK {
		return nil, 0, 0, fmt.Errorf("diff json não está ok")
	}
	parsed, err := kpconfigguard.ParseDiffInput(bytes.NewReader(data))
	if err != nil {
		return nil, 0, 0, err
	}
	var changed []kpreview.ChangedFile
	for _, row := range parsed.ChangedFiles {
		changed = append(changed, kpreview.ChangedFile{Status: row.Status, Filename: row.Filename})
	}
	prep := kpreview.BaseDiffPrep{
		OK:           true,
		BaseSHA:      doc.BaseSHA,
		HeadSHA:      doc.HeadSHA,
		ChangedFiles: changed,
		AddedLines:   parsed.AddedLines,
	}
	findings := kpreview.TrustConfigGuardFindings(prep)
	return findings, len(parsed.ChangedFiles), len(parsed.AddedLines), nil
}

func appendTrustConfigGuardTool(tools []baseToolOutcome, files, lines int) []baseToolOutcome {
	for _, t := range tools {
		if t.Name == kpconfigguard.ToolName {
			return tools
		}
	}
	return append(tools, baseToolOutcome{
		Name:     kpconfigguard.ToolName,
		Coverage: kpreceipt.CoverageCompleted,
		Version:  fmt.Sprintf("files-%d-lines-%d", files, lines),
	})
}
