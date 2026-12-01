package kpreview

import "errors"

// 5.36 (keen-platypus#515), contract 0: stage 1 is a result of its own. outcome.stage1 says how far the
// deterministic stage got and outcome.llm how far the LLM enrichment got. Both are optional (a report of
// before 5.36, or of a mode without them) and come together.

// PhasedStage1State is outcome.stage1.state.
type PhasedStage1State string

const (
	PhasedStage1Complete PhasedStage1State = "complete"
	PhasedStage1Partial  PhasedStage1State = "partial"
	PhasedStage1NotRun   PhasedStage1State = "not_run"
)

func AllPhasedStage1States() []PhasedStage1State {
	return []PhasedStage1State{PhasedStage1Complete, PhasedStage1Partial, PhasedStage1NotRun}
}

// PhasedLLMState is outcome.llm.state; in_progress only in the provisional report.
type PhasedLLMState string

const (
	PhasedLLMComplete   PhasedLLMState = "complete"
	PhasedLLMPartial    PhasedLLMState = "partial"
	PhasedLLMNotRun     PhasedLLMState = "not_run"
	PhasedLLMInProgress PhasedLLMState = "in_progress"
)

func AllPhasedLLMStates() []PhasedLLMState {
	return []PhasedLLMState{PhasedLLMComplete, PhasedLLMPartial, PhasedLLMNotRun, PhasedLLMInProgress}
}

// PhasedOutcomeStage1 is outcome.stage1.
type PhasedOutcomeStage1 struct {
	State        string `json:"state"`
	FilesScanned int    `json:"files_scanned"`
	FilesTotal   int    `json:"files_total"`
	Findings     int    `json:"findings"`
}

// PhasedOutcomeLLM is outcome.llm; reason is the first reason of outcome.reasons that is the LLM's.
type PhasedOutcomeLLM struct {
	State  string  `json:"state"`
	Reason *string `json:"reason,omitempty"`
}

func validatePhasedStages(r *PhasedReviewReport) error {
	o := r.Outcome
	if o == nil || (o.Stage1 == nil && o.LLM == nil) {
		return nil
	}
	if o.Stage1 == nil {
		return errors.New("outcome.stage1: required with outcome.llm")
	}
	if o.LLM == nil {
		return errors.New("outcome.llm: required with outcome.stage1")
	}
	s := o.Stage1
	if !phasedEnumIn(s.State, AllPhasedStage1States()) {
		return errors.New("outcome.stage1.state: not allowed")
	}
	if s.FilesScanned < 0 || s.FilesTotal < 0 || s.Findings < 0 || s.FilesScanned > s.FilesTotal {
		return errors.New("outcome.stage1: invalid counts")
	}
	if s.State == string(PhasedStage1Complete) && s.FilesScanned != s.FilesTotal {
		return errors.New("outcome.stage1: complete needs every file scanned")
	}
	if !phasedEnumIn(o.LLM.State, AllPhasedLLMStates()) {
		return errors.New("outcome.llm.state: not allowed")
	}
	if !optEnum(o.LLM.Reason, AllPhasedOutcomeReasons()) {
		return errors.New("outcome.llm.reason: not allowed")
	}
	return nil
}
