package kpbudget

import (
	"context"
	"testing"
	"time"
)

func TestWithSeconds_zeroIsNoOp(t *testing.T) {
	ctx, cancel := WithSeconds(context.Background(), 0)
	defer cancel()
	if _, ok := ctx.Deadline(); ok {
		t.Fatal("expected no deadline")
	}
}

func TestWithSecondsAt_deadlineFires(t *testing.T) {
	start := time.Unix(1_700_000_000, 0)
	ctx, cancel := WithSecondsAt(context.Background(), 1, start)
	defer cancel()
	deadline, ok := ctx.Deadline()
	if !ok || !deadline.Equal(start.Add(time.Second)) {
		t.Fatalf("deadline %v ok=%v", deadline, ok)
	}
}

func TestExhausted(t *testing.T) {
	if Exhausted(nil) {
		t.Fatal("nil")
	}
	if !Exhausted(context.DeadlineExceeded) {
		t.Fatal("deadline")
	}
}
