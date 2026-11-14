package kpcodesecurity

import (
	"context"

	"github.com/DataBoar/keen-platypus/go/kpcandidate"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func applyCandidateValidation(ctx context.Context, receipt *kpreceipt.RunReceipt, validators []kpcandidate.CandidateValidator, root string) error {
	if receipt == nil {
		return nil
	}
	if validators == nil {
		validators = kpcandidate.DefaultValidatorOrder(root)
	}
	runner := &kpcandidate.Runner{Validators: validators}
	processed, err := runner.ProcessAll(ctx, receipt.Findings)
	if err != nil {
		return err
	}
	receipt.Findings = processed
	sum := kpreceipt.SummarizeCandidates(receipt.Findings)
	receipt.CandidatesSummary = &sum
	receipt.SchemaVersion = kpreceipt.SchemaVersionForContent(receipt)
	return nil
}
