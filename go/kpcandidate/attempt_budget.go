package kpcandidate

import "fmt"

// MaxAttemptsPerPrescribedTool is the recorded-attempt cap while validating (#239).
const MaxAttemptsPerPrescribedTool = 3

// AttemptBudget counts validation attempts per prescribed tool name.
type AttemptBudget struct {
	counts map[string]int
}

// NewAttemptBudget returns an empty attempt budget.
func NewAttemptBudget() *AttemptBudget {
	return &AttemptBudget{counts: make(map[string]int)}
}

// RecordAttempt records one attempt for tool. The fourth attempt for the same tool is refused.
func (b *AttemptBudget) RecordAttempt(tool string) error {
	if b == nil {
		return fmt.Errorf("attempt budget: nil budget")
	}
	if tool == "" {
		return fmt.Errorf("attempt budget: tool name required")
	}
	n := b.counts[tool]
	if n >= MaxAttemptsPerPrescribedTool {
		return fmt.Errorf("attempt budget: tool %q exceeded max %d attempts", tool, MaxAttemptsPerPrescribedTool)
	}
	b.counts[tool] = n + 1
	return nil
}

// Attempts returns how many attempts were recorded for tool.
func (b *AttemptBudget) Attempts(tool string) int {
	if b == nil {
		return 0
	}
	return b.counts[tool]
}
