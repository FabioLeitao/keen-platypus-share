package kpadapter

import (
	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// Snapshot identifies the immutable run context written onto the receipt.
type Snapshot struct {
	Repo               string
	Mission            string
	BaseSHA            string
	HeadSHA            string
	Scope              string
	InstructionsDigest string
	Timings            kpreceipt.Timings
}

// toolRun is the normalized outcome for one plan row.
type toolRun struct {
	Record   kpreceipt.ToolRecord
	Findings []kpreceipt.Finding
}

func buildReceipt(inv kpinventory.Document, snap Snapshot, runs []toolRun) *kpreceipt.RunReceipt {
	findings := make([]kpreceipt.Finding, 0)
	tools := make([]kpreceipt.ToolRecord, 0, len(runs))
	for _, r := range runs {
		tools = append(tools, r.Record)
		if r.Record.Coverage == kpreceipt.CoverageCompleted {
			findings = append(findings, r.Findings...)
		}
	}
	receipt := &kpreceipt.RunReceipt{
		SchemaVersion:       "",
		Repo:                snap.Repo,
		Mission:             snap.Mission,
		BaseSHA:             snap.BaseSHA,
		HeadSHA:             snap.HeadSHA,
		Scope:               snap.Scope,
		InventoryDigest:     kpinventory.InventoryDigestForReceipt(inv),
		InventoryTruncated:  kpinventory.InventoryTruncatedForReceipt(inv),
		InventoryTruncation: inventoryTruncationForReceipt(inv),
		Tools:               tools,
		Egress: kpreceipt.EgressRecord{
			State: kpreceipt.EgressLocalOnly,
		},
		InstructionsDigest: snap.InstructionsDigest,
		Timings:            snap.Timings,
		Findings:           findings,
	}
	receipt.SchemaVersion = kpreceipt.SchemaVersionForContent(receipt)
	return receipt
}

func inventoryTruncationForReceipt(inv kpinventory.Document) *kpreceipt.InventoryTruncation {
	reasons, maxBytes, maxFiles, ok := kpinventory.InventoryTruncationForReceipt(inv)
	if !ok {
		return nil
	}
	return &kpreceipt.InventoryTruncation{
		Reasons:      reasons,
		MaxFileBytes: maxBytes,
		MaxFiles:     maxFiles,
	}
}
