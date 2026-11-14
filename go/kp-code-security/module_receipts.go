package kpcodesecurity

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpfilesafe"
	"github.com/DataBoar/keen-platypus/go/kpmodule"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const modulesSubdirName = "modules"

func writeModuleReceipts(outDir string, aggregate *kpreceipt.RunReceipt) error {
	if aggregate == nil {
		return fmt.Errorf("kp-code-security: nil receipt")
	}
	moduleIDs := collectModuleIDs(aggregate.Tools)
	if len(moduleIDs) == 0 {
		return nil
	}
	runID := kpreceipt.DeriveRunID(aggregate)
	modulesDir := filepath.Join(outDir, modulesSubdirName)
	if err := os.MkdirAll(modulesDir, 0o700); err != nil {
		return err
	}
	if err := kpfilesafe.PrepareDirectory(modulesDir); err != nil {
		return err
	}
	for _, modID := range moduleIDs {
		modReceipt := buildModuleReceipt(aggregate, modID, runID)
		if err := kpreceipt.ValidateRunReceipt(modReceipt); err != nil {
			return fmt.Errorf("kp-code-security: module %q receipt: %w", modID, err)
		}
		name, err := moduleReceiptFileName(modID)
		if err != nil {
			return err
		}
		path := filepath.Join(modulesDir, name)
		data, err := json.MarshalIndent(modReceipt, "", "  ")
		if err != nil {
			return err
		}
		data = append(data, '\n')
		if err := writeFileAtomic(path, outDir, data); err != nil {
			return err
		}
	}
	return nil
}

func collectModuleIDs(tools []kpreceipt.ToolRecord) []string {
	seen := make(map[string]struct{})
	for _, tool := range tools {
		mod := toolModuleID(tool)
		if mod == "" {
			continue
		}
		seen[mod] = struct{}{}
	}
	out := make([]string, 0, len(seen))
	for id := range seen {
		out = append(out, id)
	}
	sort.Strings(out)
	return out
}

func toolModuleID(tool kpreceipt.ToolRecord) string {
	if tool.Module != "" {
		return tool.Module
	}
	mod, err := kpmodule.ModuleForAdapter(tool.Name)
	if err != nil {
		return ""
	}
	return string(mod)
}

func buildModuleReceipt(aggregate *kpreceipt.RunReceipt, moduleID string, runID string) *kpreceipt.RunReceipt {
	tools := filterToolsByModule(aggregate.Tools, moduleID)
	findings := filterFindingsByModule(aggregate.Findings, moduleID, aggregate.Tools)
	mod := &kpreceipt.RunReceipt{
		SchemaVersion:       "",
		RunID:               runID,
		Repo:                aggregate.Repo,
		Mission:             aggregate.Mission,
		BaseSHA:             aggregate.BaseSHA,
		HeadSHA:             aggregate.HeadSHA,
		Scope:               aggregate.Scope,
		InventoryDigest:     aggregate.InventoryDigest,
		InventoryTruncated:  aggregate.InventoryTruncated,
		InventoryTruncation: aggregate.InventoryTruncation,
		Tools:               tools,
		Egress:              aggregate.Egress,
		InstructionsDigest:  aggregate.InstructionsDigest,
		Timings:             aggregate.Timings,
		Findings:            findings,
		Model:               aggregate.Model,
		Usage:               aggregate.Usage,
		Harness:             aggregate.Harness,
	}
	mod.SchemaVersion = kpreceipt.SchemaVersionForContent(mod)
	return mod
}

func filterToolsByModule(tools []kpreceipt.ToolRecord, moduleID string) []kpreceipt.ToolRecord {
	var out []kpreceipt.ToolRecord
	for _, tool := range tools {
		if toolModuleID(tool) == moduleID {
			out = append(out, tool)
		}
	}
	return out
}

func filterFindingsByModule(findings []kpreceipt.Finding, moduleID string, tools []kpreceipt.ToolRecord) []kpreceipt.Finding {
	toolModule := make(map[string]string)
	for _, tool := range tools {
		toolModule[tool.Name] = toolModuleID(tool)
	}
	var out []kpreceipt.Finding
	for _, f := range findings {
		mod := f.Module
		if mod == "" {
			mod = toolModule[f.Tool]
		}
		if mod == moduleID {
			out = append(out, f)
		}
	}
	return out
}

func moduleReceiptFileName(moduleID string) (string, error) {
	if moduleID == "" {
		return "", fmt.Errorf("kp-code-security: empty module id")
	}
	if strings.Contains(moduleID, "/") || strings.Contains(moduleID, "\\") || strings.Contains(moduleID, "..") {
		return "", fmt.Errorf("kp-code-security: unsafe module id %q", moduleID)
	}
	return moduleID + ".json", nil
}
