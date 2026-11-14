package kpcodesecurity

import (
	"fmt"
	"os"
	"path/filepath"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// WriteReportsFromReceipt renders markdown and SARIF for an existing receipt file.
func WriteReportsFromReceipt(receiptPath, outDir string) (*kpreceipt.RunReceipt, error) {
	receiptPath = filepath.Clean(receiptPath)
	f, err := os.Open(receiptPath)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	receipt, err := kpreceipt.ParseRunReceipt(f)
	if err != nil {
		return nil, err
	}
	if err := kpreceipt.ValidateRunReceipt(receipt); err != nil {
		return nil, err
	}
	if outDir == "" {
		outDir = filepath.Dir(receiptPath)
	}
	if err := WriteRunOutputs(outDir, receipt, OutputOptions{DriverVersion: driverVersion}); err != nil {
		return nil, err
	}
	return receipt, nil
}

// ReportReceipt validates a receipt path and returns ExitReceiptInvalid on failure.
func ReportReceipt(receiptPath, outDir string) (int, error) {
	receipt, err := WriteReportsFromReceipt(receiptPath, outDir)
	if err != nil {
		if receipt == nil {
			return ExitReceiptInvalid, fmt.Errorf("kp-code-security: %w", err)
		}
		return ExitFindings, err
	}
	_ = receipt
	return ExitOK, nil
}
