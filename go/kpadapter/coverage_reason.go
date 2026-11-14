package kpadapter

import (
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const versionProbeFailedReason = "version probe failed"

const defaultFailedCoverageReason = "tool reported failure; no diagnostic captured"

const govulncheckNoGoModReason = "no go.mod at repo root"

const govulncheckNoRootGoModReason = "no go.mod at repo root; multi-module layout not scanned"

func finalizeFailedCoverageReason(reason string) string {
	if strings.TrimSpace(reason) != "" {
		return kpreceipt.SanitizeIdentifierField(reason)
	}
	return kpreceipt.SanitizeIdentifierField(defaultFailedCoverageReason)
}

func adapterFailureReason(adapterName string, err error) string {
	if err == nil {
		return ""
	}
	msg := strings.TrimSpace(err.Error())
	if msg == "" {
		return ""
	}
	return kpreceipt.SanitizeIdentifierField(msg)
}
