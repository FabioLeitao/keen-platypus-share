package kpperiodic

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"syscall"

	"github.com/DataBoar/keen-platypus/go/kpfilesafe"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const (
	indexFileName    = "index.jsonl"
	receiptsSubdir   = "receipts"
	historyRelPrefix = "receipts/"
)

// RunCounts summarizes a recorded run for history indexing (#244).
type RunCounts struct {
	Findings       int `json:"findings"`
	ActiveFindings int `json:"active_findings"`
	Tools          int `json:"tools"`
}

// IndexRow is one append-only history entry.
type IndexRow struct {
	RunID                string    `json:"run_id"`
	Time                 string    `json:"time"`
	HeadSHA              string    `json:"head_sha"`
	InventoryDigest      string    `json:"inventory_digest"`
	Verdict              string    `json:"verdict"`
	Counts               RunCounts `json:"counts"`
	Receipt              string    `json:"receipt"`
	ProposedFingerprints []string  `json:"proposed_fingerprints,omitempty"`
}

// LoadProposedFingerprints returns fingerprints already proposed in earlier runs
// recorded under historyDir (first run_id wins). Malformed index fails closed.
func LoadProposedFingerprints(historyDir string) (map[string]string, error) {
	historyDir = filepath.Clean(historyDir)
	if err := validateHistoryDir(historyDir); err != nil {
		return nil, err
	}
	indexPath := filepath.Join(historyDir, indexFileName)
	data, err := os.ReadFile(indexPath)
	if os.IsNotExist(err) {
		return map[string]string{}, nil
	}
	if err != nil {
		return nil, err
	}
	out := map[string]string{}
	for i, line := range bytes.Split(bytes.TrimSuffix(data, []byte{'\n'}), []byte{'\n'}) {
		if len(bytes.TrimSpace(line)) == 0 {
			continue
		}
		var row IndexRow
		if err := json.Unmarshal(line, &row); err != nil {
			return nil, fmt.Errorf("kpperiodic: malformed index.jsonl line %d: %w", i+1, err)
		}
		if strings.TrimSpace(row.RunID) == "" {
			return nil, fmt.Errorf("kpperiodic: malformed index.jsonl line %d: missing run_id", i+1)
		}
		for _, fp := range row.ProposedFingerprints {
			fp = strings.TrimSpace(fp)
			if fp == "" {
				continue
			}
			if _, ok := out[fp]; !ok {
				out[fp] = row.RunID
			}
		}
	}
	return out, nil
}

// AppendRun copies receiptJSON into historyDir and appends one index row.
// proposedFingerprints records issue proposals newly written for this run (#244).
func AppendRun(historyDir string, receipt *kpreceipt.RunReceipt, receiptJSON []byte, proposedFingerprints []string) error {
	if receipt == nil {
		return fmt.Errorf("kpperiodic: nil receipt")
	}
	historyDir = filepath.Clean(historyDir)
	if err := validateHistoryDir(historyDir); err != nil {
		return err
	}
	if err := kpfilesafe.PrepareDirectory(historyDir); err != nil {
		return err
	}
	indexPath := filepath.Join(historyDir, indexFileName)
	if err := validateExistingIndex(indexPath); err != nil {
		return err
	}
	runID := kpreceipt.DeriveRunID(receipt)
	receiptRel := historyRelPrefix + runID + ".json"
	receiptPath := filepath.Join(historyDir, receiptsSubdir)
	if err := os.MkdirAll(receiptPath, 0o700); err != nil {
		return err
	}
	dest := filepath.Join(historyDir, filepath.FromSlash(receiptRel))
	if err := kpfilesafe.WriteAtomic(historyDir, dest, receiptJSON); err != nil {
		return err
	}
	row := IndexRow{
		RunID:           runID,
		Time:            receipt.Timings.FinishedAt,
		HeadSHA:         receipt.HeadSHA,
		InventoryDigest: receipt.InventoryDigest,
		Verdict:         string(receipt.Verdict()),
		Counts: RunCounts{
			Findings:       len(receipt.Findings),
			ActiveFindings: len(receipt.ActiveFindings()),
			Tools:          len(receipt.Tools),
		},
		Receipt:              receiptRel,
		ProposedFingerprints: dedupeStrings(proposedFingerprints),
	}
	line, err := json.Marshal(row)
	if err != nil {
		return err
	}
	line = append(line, '\n')
	f, err := os.OpenFile(indexPath, os.O_WRONLY|os.O_CREATE|os.O_APPEND, 0o600)
	if err != nil {
		return err
	}
	defer f.Close()
	if _, err := f.Write(line); err != nil {
		return err
	}
	return nil
}

func dedupeStrings(in []string) []string {
	if len(in) == 0 {
		return nil
	}
	seen := map[string]struct{}{}
	var out []string
	for _, s := range in {
		s = strings.TrimSpace(s)
		if s == "" {
			continue
		}
		if _, ok := seen[s]; ok {
			continue
		}
		seen[s] = struct{}{}
		out = append(out, s)
	}
	if len(out) == 0 {
		return nil
	}
	return out
}

func validateHistoryDir(dir string) error {
	fi, err := os.Lstat(dir)
	if err != nil {
		if os.IsNotExist(err) {
			return nil
		}
		return err
	}
	if fi.Mode()&os.ModeSymlink != 0 {
		return fmt.Errorf("kpperiodic: --history-dir must not be a symlink")
	}
	if !fi.IsDir() {
		return fmt.Errorf("kpperiodic: --history-dir is not a directory")
	}
	return refuseNotOwnedByUser(fi)
}

func refuseNotOwnedByUser(fi os.FileInfo) error {
	st, ok := fi.Sys().(*syscall.Stat_t)
	if !ok {
		return nil
	}
	if int(st.Uid) != os.Getuid() {
		return fmt.Errorf("kpperiodic: --history-dir must be owned by the current user")
	}
	return nil
}

func validateExistingIndex(path string) error {
	data, err := os.ReadFile(path) //#nosec G304 -- KP-derived state/output path (XDG_STATE_HOME or CLI --out); operator-private
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	for i, line := range bytes.Split(bytes.TrimSuffix(data, []byte{'\n'}), []byte{'\n'}) {
		if len(bytes.TrimSpace(line)) == 0 {
			continue
		}
		var row IndexRow
		if err := json.Unmarshal(line, &row); err != nil {
			return fmt.Errorf("kpperiodic: malformed index.jsonl line %d: %w", i+1, err)
		}
		if strings.TrimSpace(row.RunID) == "" {
			return fmt.Errorf("kpperiodic: malformed index.jsonl line %d: missing run_id", i+1)
		}
	}
	return nil
}
