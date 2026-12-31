package kpcodesecurity

import (
	"github.com/DataBoar/keen-platypus/go/kpadapter"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const clojureSCAReason = "no package read: only Clojure manifests and no lockfile"

// clojureManifestSignals plan the SCA adapters when the tree has no lockfile, but neither
// osv-scanner nor grype reads these files.
var clojureManifestSignals = map[string]bool{
	"manifest.deps.edn":        true,
	"manifest.project.clj":     true,
	"manifest.bb.edn":          true,
	"manifest.shadow.cljs.edn": true,
}

// denyVacuousClojureSCA turns a completed SCA row into not_run when only Clojure manifests
// planned it and it found nothing. grype exits 0 with no matches in that case, which would
// read as a clean dependency scan (#442). osv-scanner exits 128 and is already failed.
func denyVacuousClojureSCA(receipt *kpreceipt.RunReceipt) {
	for i := range receipt.Tools {
		tool := &receipt.Tools[i]
		if tool.Name != kpadapter.GrypeToolName && tool.Name != kpadapter.OSVScannerToolName {
			continue
		}
		if tool.Coverage != kpreceipt.CoverageCompleted || !onlyClojureManifests(tool.SignalIDs) || hasFindingFrom(receipt, tool.Name) {
			continue
		}
		tool.Coverage = kpreceipt.CoverageNotRun
		tool.CoverageReason = clojureSCAReason
	}
}

func onlyClojureManifests(signalIDs []string) bool {
	for _, id := range signalIDs {
		if !clojureManifestSignals[id] {
			return false
		}
	}
	return len(signalIDs) > 0
}

func hasFindingFrom(receipt *kpreceipt.RunReceipt, tool string) bool {
	for _, f := range receipt.Findings {
		if f.Tool == tool {
			return true
		}
	}
	return false
}
