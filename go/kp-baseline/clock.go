package kpbaseline

import (
	"time"
)

// Clock supplies the current instant for suppression expiry checks (inject in tests).
type Clock interface {
	Now() time.Time
}

// FixedClock returns a constant UTC instant.
type FixedClock struct {
	T time.Time
}

func (c FixedClock) Now() time.Time {
	return c.T.UTC()
}

// SystemClock reads the real wall clock at the CLI boundary only.
type SystemClock struct{}

func (SystemClock) Now() time.Time {
	return time.Now().UTC()
}
