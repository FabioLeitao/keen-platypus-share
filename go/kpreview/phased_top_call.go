package kpreview

import (
	"fmt"
	"regexp"
	"strings"
)

// PhasedTopCall is the call that spent the most of the round budget (keen-platypus#553). It names the
// profile and the stage, never the file or the claim of the question.
type PhasedTopCall struct {
	Profile string `json:"profile"`
	Stage   string `json:"stage"`
	Call    int    `json:"call"`
	Calls   int    `json:"calls"`
	Secs    int    `json:"secs"`
	Outcome string `json:"outcome"`
}

var phasedTopCallStage = regexp.MustCompile(`^[A-Za-z0-9_-]{1,64}$`)

func (c *PhasedTopCall) validate() error {
	if c == nil {
		return nil
	}
	if strings.TrimSpace(c.Profile) == "" || !phasedTopCallStage.MatchString(c.Stage) {
		return fmt.Errorf("budget.top_call: profile or stage invalid")
	}
	if c.Call < 1 || c.Call > c.Calls || c.Secs < 0 {
		return fmt.Errorf("budget.top_call: counts out of range")
	}
	if c.Outcome != "ok" && !phasedEnumIn(c.Outcome, AllPhasedFailureClasses()) {
		return fmt.Errorf("budget.top_call.outcome: not allowed")
	}
	return nil
}
