package kpreview

import (
	"github.com/DataBoar/keen-platypus/go/kpconfigguard"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// TrustConfigGuardFindings runs kp-config-guard on a base diff prep result (#271-B).
func TrustConfigGuardFindings(prep BaseDiffPrep) []kpreceipt.Finding {
	if !prep.OK {
		return nil
	}
	var changed []kpconfigguard.ChangedFile
	for _, f := range prep.ChangedFiles {
		changed = append(changed, kpconfigguard.ChangedFile{
			Status:   f.Status,
			Filename: f.Filename,
		})
	}
	out := kpconfigguard.Analyze(kpconfigguard.DiffInput{
		BaseSHA:      prep.BaseSHA,
		HeadSHA:      prep.HeadSHA,
		ChangedFiles: changed,
		AddedLines:   prep.AddedLines,
	})
	return kpconfigguard.ToReceiptFindings(out.Findings)
}
