package kpreview

import "errors"

// The tier-0 of a phased run (docs/desenho/5.28.md, contract 5, keen-platypus#504): optional, with a state
// of its own in outcome.tier0 and in the scanner signals, never a reason of a not conclusive run.

// PhasedTier0State is the state of the tier-0 (Remora) in a run.
type PhasedTier0State string

const (
	PhasedTier0Resolved   PhasedTier0State = "resolved"
	PhasedTier0Escalated  PhasedTier0State = "escalated"
	PhasedTier0Skipped    PhasedTier0State = "skipped"
	PhasedTier0Absent     PhasedTier0State = "absent"
	PhasedTier0Unlicensed PhasedTier0State = "unlicensed"
	PhasedTier0Failed     PhasedTier0State = "failed"
)

// PhasedTier0Cause is why the tier-0 is absent, unlicensed or failed.
type PhasedTier0Cause string

// PhasedTier0Effect says whether the tier-0 changed the path of the run.
type PhasedTier0Effect string

const (
	PhasedTier0ClosedWithoutLLM PhasedTier0Effect = "closed_without_llm"
	PhasedTier0NoEffect         PhasedTier0Effect = "none"
)

// PhasedOutcomeTier0 is outcome.tier0.
type PhasedOutcomeTier0 struct {
	State  string  `json:"state"`
	Cause  *string `json:"cause,omitempty"`
	Effect string  `json:"effect"`
}

// phasedTier0CausesOf: the causes each state may have (none for resolved, escalated and skipped).
var phasedTier0CausesOf = map[PhasedTier0State][]PhasedTier0Cause{
	PhasedTier0Absent:     {"remora_not_installed", "clojure_missing"},
	PhasedTier0Unlicensed: {"license_missing", "license_invalid", "trust_anchor_missing"},
	PhasedTier0Failed:     {"timeout", "process_exit", "no_decision", "invalid_response"},
}

func AllPhasedTier0States() []PhasedTier0State {
	return []PhasedTier0State{PhasedTier0Resolved, PhasedTier0Escalated, PhasedTier0Skipped, PhasedTier0Absent,
		PhasedTier0Unlicensed, PhasedTier0Failed}
}

func AllPhasedTier0Causes() []PhasedTier0Cause {
	out := []PhasedTier0Cause{}
	for _, s := range []PhasedTier0State{PhasedTier0Absent, PhasedTier0Unlicensed, PhasedTier0Failed} {
		out = append(out, phasedTier0CausesOf[s]...)
	}
	return out
}

func AllPhasedTier0Effects() []PhasedTier0Effect {
	return []PhasedTier0Effect{PhasedTier0ClosedWithoutLLM, PhasedTier0NoEffect}
}

// validatePhasedTier0StateCause: cause present exactly with absent, unlicensed and failed, and one of the
// causes of that state. Cause nil = absent from the JSON.
func validatePhasedTier0StateCause(state string, cause *string) error {
	if !phasedEnumIn(state, AllPhasedTier0States()) {
		return errors.New("tier0.state: fora do enum")
	}
	allowed, needs := phasedTier0CausesOf[PhasedTier0State(state)]
	if needs != (cause != nil) {
		return errors.New("tier0.cause: só com absent, unlicensed e failed")
	}
	if cause != nil && !phasedEnumIn(*cause, allowed) {
		return errors.New("tier0.cause: não é uma causa deste estado")
	}
	return nil
}

// validatePhasedTier0 checks outcome.tier0 and signals[].tier0: the invariants of the contract 5.
func validatePhasedTier0(r *PhasedReviewReport) error {
	var state string
	if r.Outcome != nil && r.Outcome.Tier0 != nil {
		t := r.Outcome.Tier0
		if err := validatePhasedTier0StateCause(t.State, t.Cause); err != nil {
			return errors.New("outcome." + err.Error())
		}
		resolved := t.State == string(PhasedTier0Resolved)
		if (t.Effect == string(PhasedTier0ClosedWithoutLLM)) != resolved || !phasedEnumIn(t.Effect, AllPhasedTier0Effects()) {
			return errors.New("outcome.tier0.effect: closed_without_llm exatamente com resolved")
		}
		if resolved != (r.Status == string(PhasedStatusTier0Only)) {
			return errors.New("outcome.tier0.state: resolved exatamente com status tier0_only")
		}
		state = t.State
	}
	for _, g := range r.Signals {
		if g.Tier0 == nil {
			continue
		}
		if g.Source != string(PhasedSignalScanner) || !phasedEnumIn(*g.Tier0, AllPhasedTier0States()) {
			return errors.New("signals[].tier0: só nos sinais de scanner, com um estado do enum")
		}
		if state != "" && *g.Tier0 != state {
			return errors.New("signals[].tier0: o mesmo estado de outcome.tier0")
		}
	}
	return nil
}
