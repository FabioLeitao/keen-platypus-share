package kpcandidate

import (
	"context"
	"sync/atomic"
	"testing"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

type fakeDismiss struct {
	tool string
}

func (f *fakeDismiss) Kind() ValidatorKind { return ValidatorRuleRecheck }
func (f *fakeDismiss) Tool() string {
	if f.tool != "" {
		return f.tool
	}
	return "rule-check"
}
func (f *fakeDismiss) Validate(context.Context, kpreceipt.Finding) (ValidateResult, error) {
	return ValidateResult{Decision: DecisionDismissed, Reason: "contradicted"}, nil
}

type fakeUndecided struct{}

func (f *fakeUndecided) Kind() ValidatorKind { return ValidatorTargetedTest }
func (f *fakeUndecided) Tool() string        { return "targeted-test" }
func (f *fakeUndecided) Validate(context.Context, kpreceipt.Finding) (ValidateResult, error) {
	return ValidateResult{Decision: DecisionUndecided}, nil
}

type fakeConfirm struct{}

func (f *fakeConfirm) Kind() ValidatorKind { return ValidatorCallSiteCheck }
func (f *fakeConfirm) Tool() string        { return "call-site" }
func (f *fakeConfirm) Validate(context.Context, kpreceipt.Finding) (ValidateResult, error) {
	return ValidateResult{
		Decision: DecisionConfirmed,
		Reason:   "proved",
		Confirmation: kpreceipt.Confirmation{
			Source:   kpreceipt.ConfirmationDeterministic,
			Tool:     "call-site",
			Evidence: "fixture match",
		},
	}, nil
}

type blockingValidator struct {
	release chan struct{}
}

func (b *blockingValidator) Kind() ValidatorKind { return ValidatorRuleRecheck }
func (b *blockingValidator) Tool() string        { return "blocking" }
func (b *blockingValidator) Validate(ctx context.Context, f kpreceipt.Finding) (ValidateResult, error) {
	if f.RuleID == "block-me" {
		select {
		case <-ctx.Done():
			return ValidateResult{Decision: DecisionUndecided}, ctx.Err()
		case <-b.release:
			return ValidateResult{Decision: DecisionUndecided}, nil
		}
	}
	return ValidateResult{Decision: DecisionUndecided}, nil
}

func suspectedFinding(rule string) kpreceipt.Finding {
	return kpreceipt.Finding{
		RuleID:         rule,
		Tool:           "semgrep",
		ToolSeverity:   "high",
		CandidateState: kpreceipt.CandidateSuspected,
		Location: kpreceipt.Location{
			Path:        "main.go",
			StartLine:   1,
			EndLine:     1,
			SnapshotSHA: stringsRepeat64("a"),
		},
	}
}

func stringsRepeat64(ch string) string {
	b := make([]byte, 64)
	for i := range b {
		b[i] = ch[0]
	}
	return string(b)
}

func TestRunner_dismissesViaValidator(t *testing.T) {
	r := &Runner{Validators: []CandidateValidator{&fakeDismiss{}}}
	f, err := r.ProcessFinding(context.Background(), suspectedFinding("R1"))
	if err != nil {
		t.Fatal(err)
	}
	if f.CandidateState != kpreceipt.CandidateDismissed {
		t.Fatalf("state %q", f.CandidateState)
	}
	if f.CandidateReason != "contradicted" {
		t.Fatalf("reason %q", f.CandidateReason)
	}
}

func TestRunner_inconclusiveWhenUndecided(t *testing.T) {
	r := &Runner{Validators: []CandidateValidator{&fakeUndecided{}}}
	f, err := r.ProcessFinding(context.Background(), suspectedFinding("R2"))
	if err != nil {
		t.Fatal(err)
	}
	if f.CandidateState != kpreceipt.CandidateInconclusive {
		t.Fatalf("state %q", f.CandidateState)
	}
}

func TestRunner_confirmedRequiresDeterministicConfirmation(t *testing.T) {
	r := &Runner{Validators: []CandidateValidator{&fakeConfirm{}}}
	f, err := r.ProcessFinding(context.Background(), suspectedFinding("R3"))
	if err != nil {
		t.Fatal(err)
	}
	if f.CandidateState != kpreceipt.CandidateConfirmed {
		t.Fatalf("state %q", f.CandidateState)
	}
	if len(f.Confirmations) != 1 || f.Confirmations[0].Source != kpreceipt.ConfirmationDeterministic {
		t.Fatalf("confirmations %+v", f.Confirmations)
	}
}

func TestRunner_safeReproStubInconclusive(t *testing.T) {
	r := &Runner{Validators: DefaultValidatorOrder("")}
	f, err := r.ProcessFinding(context.Background(), suspectedFinding("R4"))
	if err != nil {
		t.Fatal(err)
	}
	if f.CandidateState != kpreceipt.CandidateInconclusive {
		t.Fatalf("state %q", f.CandidateState)
	}
}

func TestRunner_attemptBudgetRefusesFourth(t *testing.T) {
	var attempts atomic.Int32
	v := &countingUndecided{tool: "budget-tool", count: &attempts}
	r := &Runner{Validators: []CandidateValidator{v}}
	_, err := r.ProcessFinding(context.Background(), suspectedFinding("R5"))
	if err != nil {
		t.Fatal(err)
	}
	if got := int(attempts.Load()); got != MaxAttemptsPerPrescribedTool {
		t.Fatalf("attempts %d want %d", got, MaxAttemptsPerPrescribedTool)
	}
}

type countingUndecided struct {
	tool  string
	count *atomic.Int32
}

func (c *countingUndecided) Kind() ValidatorKind { return ValidatorTargetedTest }
func (c *countingUndecided) Tool() string        { return c.tool }
func (c *countingUndecided) Validate(context.Context, kpreceipt.Finding) (ValidateResult, error) {
	c.count.Add(1)
	return ValidateResult{Decision: DecisionUndecided}, nil
}

func TestRunner_parallelCandidatesDoNotBlock(t *testing.T) {
	release := make(chan struct{})
	block := &blockingValidator{release: release}
	dismiss := &fakeDismiss{tool: "dismiss-tool"}
	r := &Runner{Validators: []CandidateValidator{block, dismiss}}
	findings := []kpreceipt.Finding{
		suspectedFinding("block-me"),
		suspectedFinding("other-fp"),
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()

	done := make(chan struct{})
	var out []kpreceipt.Finding
	var runErr error
	go func() {
		out, runErr = r.ProcessAll(ctx, findings)
		close(done)
	}()

	deadline := time.After(500 * time.Millisecond)
	select {
	case <-done:
		t.Fatal("ProcessAll finished before blocked finding was released")
	case <-deadline:
	}
	if out != nil {
		t.Fatal("expected no result yet")
	}
	close(release)
	<-done
	if runErr != nil {
		t.Fatal(runErr)
	}
	if out[1].CandidateState != kpreceipt.CandidateDismissed {
		t.Fatalf("unblocked finding state %q", out[1].CandidateState)
	}
}

func TestRunner_processAllIndependentBudgets(t *testing.T) {
	var attempts atomic.Int32
	v := &countingUndecided{tool: "shared-tool", count: &attempts}
	r := &Runner{Validators: []CandidateValidator{v}}
	findings := []kpreceipt.Finding{suspectedFinding("a"), suspectedFinding("b")}
	_, err := r.ProcessAll(context.Background(), findings)
	if err != nil {
		t.Fatal(err)
	}
	want := MaxAttemptsPerPrescribedTool * 2
	if got := int(attempts.Load()); got != want {
		t.Fatalf("attempts %d want %d", got, want)
	}
}
