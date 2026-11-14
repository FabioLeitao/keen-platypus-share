package main

import (
	kpbaseline "github.com/DataBoar/keen-platypus/go/kp-baseline"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

type classifiedFindingOut struct {
	Fingerprint       string            `json:"fingerprint"`
	BaselineStatus    string            `json:"baseline_status"`
	SuppressionStatus string            `json:"suppression_status"`
	Finding           kpreceipt.Finding `json:"finding"`
}

type beyondHorizonOut struct {
	Fingerprint string `json:"fingerprint"`
	ExpiresAt   string `json:"expires_at"`
	DaysOverCap int    `json:"days_over_cap"`
	Reason      string `json:"reason"`
	Owner       string `json:"owner"`
}

type classifyOut struct {
	New                 int                    `json:"new"`
	Existing            int                    `json:"existing"`
	Suppressed          int                    `json:"suppressed"`
	ExpiredSuppressions int                    `json:"expired_suppressions"`
	BeyondHorizonCount  int                    `json:"beyond_horizon_suppression_count"`
	BeyondHorizon       []beyondHorizonOut     `json:"beyond_horizon_suppressions"`
	Findings            []classifiedFindingOut `json:"findings"`
}

func classifyJSON(c kpbaseline.Classification) classifyOut {
	out := classifyOut{Findings: make([]classifiedFindingOut, len(c.Findings))}
	for i, cf := range c.Findings {
		out.Findings[i] = classifiedFindingOut{
			Fingerprint:       cf.Fingerprint,
			BaselineStatus:    string(cf.BaselineStatus),
			SuppressionStatus: string(cf.SuppressionStatus),
			Finding:           cf.Finding,
		}
		switch cf.BaselineStatus {
		case kpbaseline.BaselineStatusNew:
			out.New++
		case kpbaseline.BaselineStatusExisting:
			out.Existing++
		}
		if cf.SuppressionStatus == kpbaseline.SuppressionStatusActive {
			out.Suppressed++
		}
	}
	out.ExpiredSuppressions = len(c.ExpiredSuppressions)
	out.BeyondHorizonCount = len(c.BeyondHorizonSuppressions)
	out.BeyondHorizon = make([]beyondHorizonOut, len(c.BeyondHorizonSuppressions))
	for i, b := range c.BeyondHorizonSuppressions {
		out.BeyondHorizon[i] = beyondHorizonOut{
			Fingerprint: b.Entry.Fingerprint,
			ExpiresAt:   b.Entry.ExpiresAt,
			DaysOverCap: b.DaysOverCap,
			Reason:      b.Entry.Reason,
			Owner:       b.Entry.Owner,
		}
	}
	return out
}
