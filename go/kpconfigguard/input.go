package kpconfigguard

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
)

// ErrIncomplete means changed_files or added_lines was absent. An empty array
// is complete. An omitted key is not.
var ErrIncomplete = errors.New("kp-config-guard: diff input is incomplete")

// DiffInput is the JSON consumed by kp-config-guard (extends kp-diff-prep changed_files).
type DiffInput struct {
	BaseSHA      string        `json:"base_sha"`
	HeadSHA      string        `json:"head_sha"`
	ChangedFiles []ChangedFile `json:"changed_files"`
	AddedLines   []AddedLine   `json:"added_lines"`
}

// ChangedFile mirrors kp-diff-prep changed_files rows.
type ChangedFile struct {
	Status   string `json:"status"`
	Filename string `json:"filename"`
}

// AddedLine is one added line in the base..head diff (for suppression-marker detection).
type AddedLine struct {
	Path string `json:"path"`
	Line int    `json:"line"`
	Text string `json:"text"`
}

// Output is the JSON written by kp-config-guard.
type Output struct {
	Findings []Finding `json:"findings"`
}

// Finding is a receipt-compatible finding fragment.
type Finding struct {
	RuleID         string `json:"rule_id"`
	Tool           string `json:"tool"`
	ToolSeverity   string `json:"tool_severity"`
	CandidateState string `json:"candidate_state"`
	Location       struct {
		Path        string `json:"path"`
		StartLine   int    `json:"start_line"`
		EndLine     int    `json:"end_line"`
		SnapshotSHA string `json:"snapshot_sha"`
	} `json:"location"`
	Message string `json:"message,omitempty"`
}

type diffInputRaw struct {
	BaseSHA      string          `json:"base_sha"`
	HeadSHA      string          `json:"head_sha"`
	ChangedFiles json.RawMessage `json:"changed_files"`
	AddedLines   json.RawMessage `json:"added_lines"`
}

func ParseDiffInput(r io.Reader) (DiffInput, error) {
	var raw diffInputRaw
	if err := json.NewDecoder(r).Decode(&raw); err != nil {
		return DiffInput{}, fmt.Errorf("kp-config-guard: invalid diff json: %w", err)
	}
	if missingList(raw.ChangedFiles) || missingList(raw.AddedLines) {
		return DiffInput{}, fmt.Errorf("%w", ErrIncomplete)
	}
	in := DiffInput{BaseSHA: raw.BaseSHA, HeadSHA: raw.HeadSHA}
	if err := json.Unmarshal(raw.ChangedFiles, &in.ChangedFiles); err != nil {
		return DiffInput{}, fmt.Errorf("kp-config-guard: invalid diff json: %w", err)
	}
	if err := json.Unmarshal(raw.AddedLines, &in.AddedLines); err != nil {
		return DiffInput{}, fmt.Errorf("kp-config-guard: invalid diff json: %w", err)
	}
	if in.ChangedFiles == nil {
		in.ChangedFiles = []ChangedFile{}
	}
	if in.AddedLines == nil {
		in.AddedLines = []AddedLine{}
	}
	return in, nil
}

func missingList(raw json.RawMessage) bool {
	return len(raw) == 0 || string(raw) == "null"
}
