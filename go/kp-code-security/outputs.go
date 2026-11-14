package kpcodesecurity

import (
	"encoding/json"
	"fmt"
	"path/filepath"
	"strings"

	kpbaseline "github.com/DataBoar/keen-platypus/go/kp-baseline"
	"github.com/DataBoar/keen-platypus/go/kpfilesafe"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
	"github.com/DataBoar/keen-platypus/go/kpreport"
)

const (
	receiptFileName = "receipt.json"
	reportMDName    = "report.md"
	reportSARIFName = "report.sarif"
)

// OutputOptions configures optional report overlays (#244).
type OutputOptions struct {
	DriverVersion  string
	Classification *kpbaseline.Classification
	// ScanScopeSummary is injected into report.md only (not receipt or delivery).
	ScanScopeSummary string
}

// WriteRunOutputs writes receipt.json, report.md, and report.sarif under outDir only (#236).
func WriteRunOutputs(outDir string, receipt *kpreceipt.RunReceipt, opts OutputOptions) error {
	driverVersion := opts.DriverVersion
	if receipt == nil {
		return fmt.Errorf("kp-code-security: nil receipt")
	}
	if err := kpreceipt.ValidateRunReceipt(receipt); err != nil {
		return err
	}
	outDir = filepath.Clean(outDir)
	if err := prepareOutputDirectory(outDir); err != nil {
		return err
	}
	reportOpts := kpreport.Options{DriverVersion: driverVersion, Classification: opts.Classification}
	if err := writeReceipt(filepath.Join(outDir, receiptFileName), outDir, receipt); err != nil {
		return err
	}
	if err := writeModuleReceipts(outDir, receipt); err != nil {
		return err
	}
	md := kpreport.RenderMarkdown(receipt, reportOpts)
	md = appendNotConfiguredGuidance(md, receipt)
	if s := strings.TrimSpace(opts.ScanScopeSummary); s != "" {
		md = injectScanScopeIntoReportMD(md, s)
	}
	if err := writeFileAtomic(filepath.Join(outDir, reportMDName), outDir, []byte(md)); err != nil {
		return err
	}
	sarif, err := kpreport.RenderSARIF(receipt, reportOpts)
	if err != nil {
		return err
	}
	if err := writeFileAtomic(filepath.Join(outDir, reportSARIFName), outDir, sarif); err != nil {
		return err
	}
	return nil
}

func writeReceipt(path, outDir string, receipt *kpreceipt.RunReceipt) error {
	data, err := json.MarshalIndent(receipt, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')
	return writeFileAtomic(path, outDir, data)
}

func prepareOutputDirectory(outDir string) error {
	err := kpfilesafe.PrepareDirectory(outDir)
	if err == nil {
		return nil
	}
	switch err.Error() {
	case "kpfilesafe: base must not be a symlink":
		return fmt.Errorf("kp-code-security: --out must not be a symlink")
	case "kpfilesafe: base exists and is not a directory":
		return fmt.Errorf("kp-code-security: --out exists and is not a directory")
	default:
		return err
	}
}

func writeFileAtomic(path, outDir string, data []byte) error {
	return kpfilesafe.WriteAtomic(outDir, path, data)
}

const notConfiguredGuidance = "Semgrep coverage is not_configured. Complete it with kp-code-security --offline-bundle (operator bundle; MANIFEST.sha256 is verified). Rules in the target repository are not an equivalent path: trust them only when you trust that repository. A hostile repository can ship empty rules and look complete."

func appendNotConfiguredGuidance(md string, receipt *kpreceipt.RunReceipt) string {
	if receipt == nil {
		return md
	}
	for _, tool := range receipt.Tools {
		if tool.Coverage == kpreceipt.CoverageNotConfigured {
			return md + "\n" + notConfiguredGuidance + "\n"
		}
	}
	return md
}

func injectScanScopeIntoReportMD(md, summary string) string {
	const beforeHead = "**Head:**"
	if !strings.Contains(md, beforeHead) {
		return md + "\n**File scan scope:** " + summary + "\n"
	}
	line := fmt.Sprintf("**File scan scope:** %s\n", summary)
	return strings.Replace(md, beforeHead, line+beforeHead, 1)
}
