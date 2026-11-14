package kpcodesecurity

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRecordDelivery_notAttemptedWithoutConfig(t *testing.T) {
	out := t.TempDir()
	receipt := minimalDeliveryReceipt()
	t.Setenv("KP_WEBHOOK_URLS", "")
	t.Setenv("KP_WEBHOOK_URLS_FILE", "")
	if err := recordDelivery(out, NotifyWebhook, receipt, stubNotifyExec(0)); err != nil {
		t.Fatal(err)
	}
	rec := readDelivery(t, out)
	if rec.State != DeliveryNotAttempted {
		t.Fatalf("state %q", rec.State)
	}
}

func TestRecordDelivery_deliveredOnExitZero(t *testing.T) {
	out := t.TempDir()
	receipt := minimalDeliveryReceipt()
	t.Setenv("KP_WEBHOOK_URLS", "https://example.invalid/hook")
	t.Setenv("KP_NOTIFY_WEBHOOK_BIN", stubScript(t, 0))
	if err := recordDelivery(out, NotifyWebhook, receipt, stubNotifyExec(0)); err != nil {
		t.Fatal(err)
	}
	rec := readDelivery(t, out)
	if rec.State != DeliveryDelivered {
		t.Fatalf("state %q", rec.State)
	}
	if rec.Summary == "" || containsFindingText(rec.Summary) {
		t.Fatalf("summary leaked or empty: %q", rec.Summary)
	}
}

func TestRecordDelivery_failedOnNonZeroExit(t *testing.T) {
	out := t.TempDir()
	receipt := minimalDeliveryReceipt()
	t.Setenv("KP_WEBHOOK_URLS", "https://example.invalid/hook")
	t.Setenv("KP_NOTIFY_WEBHOOK_BIN", stubScript(t, 1))
	if err := recordDelivery(out, NotifyWebhook, receipt, stubNotifyExec(1)); err != nil {
		t.Fatal(err)
	}
	if readDelivery(t, out).State != DeliveryFailed {
		t.Fatal("expected failed")
	}
}

func TestRecordDelivery_attemptedOnExitThree(t *testing.T) {
	out := t.TempDir()
	receipt := minimalDeliveryReceipt()
	t.Setenv("KP_WEBHOOK_URLS", "https://example.invalid/hook")
	t.Setenv("KP_NOTIFY_WEBHOOK_BIN", stubScript(t, 3))
	if err := recordDelivery(out, NotifyWebhook, receipt, stubNotifyExec(3)); err != nil {
		t.Fatal(err)
	}
	if readDelivery(t, out).State != DeliveryAttempted {
		t.Fatal("expected attempted")
	}
}

func TestRun_notifyFailurePreservesExitCode(t *testing.T) {
	root := t.TempDir()
	out := t.TempDir()
	res, err := Run(context.Background(), RunOptions{
		Root:   root,
		OutDir: out,
		Policy: kppolicy.Default(),
		Deps:   stubDeps(t, false),
	})
	if err != nil {
		t.Fatal(err)
	}
	want := ExitCode(res.Receipt, res.Policy)
	t.Setenv("KP_WEBHOOK_URLS", "https://example.invalid/hook")
	t.Setenv("KP_WEBHOOK_URLS_FILE", "")
	t.Setenv("KP_NOTIFY_WEBHOOK_BIN", "/nonexistent/kp-notify-webhook-stub")
	if err := recordDelivery(out, NotifyWebhook, res.Receipt, stubNotifyExec(1)); err != nil {
		t.Fatal(err)
	}
	if ExitCode(res.Receipt, res.Policy) != want {
		t.Fatal("notify must not change exit mapping inputs")
	}
	rec := readDelivery(t, out)
	if rec.State != DeliveryFailed {
		raw, _ := os.ReadFile(filepath.Join(out, deliveryFileName))
		t.Fatalf("state %q want failed, delivery=%s", rec.State, raw)
	}
}

func stubNotifyExec(code int) NotifyExec {
	return func(context.Context, string, []string) (int, error) {
		return code, nil
	}
}

func stubScript(t *testing.T, exitCode int) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "stub-notify.sh")
	content := "#!/bin/sh\nexit " + itoa(exitCode) + "\n"
	if err := os.WriteFile(path, []byte(content), 0o755); err != nil {
		t.Fatal(err)
	}
	return path
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var b []byte
	for n > 0 {
		b = append([]byte{byte('0' + n%10)}, b...)
		n /= 10
	}
	return string(b)
}

func minimalDeliveryReceipt() *kpreceipt.RunReceipt {
	return &kpreceipt.RunReceipt{
		SchemaVersion:      "1.4",
		Repo:               "org/repo",
		Mission:            "code-security",
		BaseSHA:            testHeadSHA,
		HeadSHA:            testHeadSHA,
		Scope:              "full",
		Tools:              []kpreceipt.ToolRecord{{Name: "semgrep", Coverage: kpreceipt.CoverageCompleted, Version: "1"}},
		Egress:             kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		InstructionsDigest: testInstrDigest,
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-28T12:00:00Z",
			FinishedAt: "2026-09-28T12:00:05Z",
		},
		Findings: []kpreceipt.Finding{{
			RuleID: "SECRET", Tool: "semgrep", ToolSeverity: "high",
			CandidateState: kpreceipt.CandidateSuspected,
			Location:       kpreceipt.Location{Path: "main.go", StartLine: 1, EndLine: 1, SnapshotSHA: testHeadSHA},
		}},
	}
}

func containsFindingText(summary string) bool {
	return strings.Contains(summary, "SECRET")
}

func readDelivery(t *testing.T, outDir string) DeliveryRecord {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join(outDir, deliveryFileName))
	if err != nil {
		t.Fatal(err)
	}
	var rec DeliveryRecord
	if err := json.Unmarshal(raw, &rec); err != nil {
		t.Fatal(err)
	}
	return rec
}
