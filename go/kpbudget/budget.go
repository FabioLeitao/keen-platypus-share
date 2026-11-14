package kpbudget

import (
	"context"
	"errors"
	"time"
)

// ExhaustedReason is recorded on tools and candidates when the run budget elapses.
const ExhaustedReason = "budget exhausted"

// WithSeconds wraps parent with a deadline when seconds > 0. Zero means no budget (driver default).
func WithSeconds(parent context.Context, seconds int) (context.Context, context.CancelFunc) {
	if seconds <= 0 {
		return parent, func() {}
	}
	return context.WithTimeout(parent, time.Duration(seconds)*time.Second)
}

// WithSecondsAt is the injectable clock hook for hermetic tests.
func WithSecondsAt(parent context.Context, seconds int, now time.Time) (context.Context, context.CancelFunc) {
	if seconds <= 0 {
		return parent, func() {}
	}
	return context.WithDeadline(parent, now.Add(time.Duration(seconds)*time.Second))
}

// Exhausted reports whether err means the run budget fired (deadline or parent cancel).
func Exhausted(err error) bool {
	if err == nil {
		return false
	}
	return errors.Is(err, context.DeadlineExceeded) || errors.Is(err, context.Canceled)
}
