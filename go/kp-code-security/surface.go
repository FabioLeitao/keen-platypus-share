package kpcodesecurity

import (
	"fmt"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func validateRunSurfaceFlags(surface kpreceipt.RunSurface, baseRef string) error {
	if surface == kpreceipt.SurfacePeriodic && baseRef != "" {
		return fmt.Errorf("--surface periodic cannot be used with --base")
	}
	return nil
}

func applyPeriodicReceipt(receipt *kpreceipt.RunReceipt, surface kpreceipt.RunSurface) {
	if receipt == nil || surface != kpreceipt.SurfacePeriodic {
		return
	}
	receipt.Surface = string(kpreceipt.SurfacePeriodic)
	ensureSchemaMinorAtLeast(receipt, 4)
}

func ensureRunIDForContent(receipt *kpreceipt.RunReceipt) {
	if receipt == nil || receipt.RunID != "" {
		return
	}
	ver := kpreceipt.SchemaVersionForContent(receipt)
	_, minor, err := kpreceipt.ParseSchemaVersion(ver)
	if err != nil || minor < 5 {
		return
	}
	receipt.RunID = kpreceipt.DeriveRunID(receipt)
}

func ensureSchemaMinorAtLeast(receipt *kpreceipt.RunReceipt, wantMinor int) {
	if receipt == nil {
		return
	}
	_, minor, err := kpreceipt.ParseSchemaVersion(receipt.SchemaVersion)
	if err != nil || minor >= wantMinor {
		return
	}
	receipt.SchemaVersion = fmt.Sprintf("1.%d", wantMinor)
}
