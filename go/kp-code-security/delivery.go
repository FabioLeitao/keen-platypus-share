package kpcodesecurity

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpfilesafe"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const deliveryFileName = "delivery.json"

// DeliveryState records notify outcome for a periodic run (#244).
type DeliveryState string

const (
	DeliveryNotAttempted DeliveryState = "not_attempted"
	DeliveryAttempted    DeliveryState = "attempted"
	DeliveryDelivered    DeliveryState = "delivered"
	DeliveryFailed       DeliveryState = "failed"
)

// DeliveryRecord is written to <out>/delivery.json when --notify is set.
type DeliveryRecord struct {
	SchemaVersion string        `json:"schema_version"`
	Channel       string        `json:"channel"`
	State         DeliveryState `json:"state"`
	Tool          string        `json:"tool,omitempty"`
	RecordedAt    string        `json:"recorded_at"`
	Summary       string        `json:"summary"`
}

// NotifyMode is webhook or signal.
type NotifyMode string

const (
	NotifyWebhook NotifyMode = "webhook"
	NotifySignal  NotifyMode = "signal"
)

// NotifyExec runs a notify binary (injectable for hermetic tests).
type NotifyExec func(ctx context.Context, binPath string, args []string) (exitCode int, err error)

func parseNotifyMode(raw string) (NotifyMode, error) {
	switch strings.TrimSpace(raw) {
	case "":
		return "", nil
	case string(NotifyWebhook):
		return NotifyWebhook, nil
	case string(NotifySignal):
		return NotifySignal, nil
	default:
		return "", fmt.Errorf("--notify must be webhook or signal")
	}
}

func recordDelivery(outDir string, mode NotifyMode, receipt *kpreceipt.RunReceipt, execFn NotifyExec) error {
	if mode == "" || receipt == nil {
		return nil
	}
	if execFn == nil {
		execFn = defaultNotifyExec
	}
	outDir = filepath.Clean(outDir)
	summary := notifySummaryForRun(receipt, outDir)
	tool, bin, ok := notifyBinary(mode)
	rec := DeliveryRecord{
		SchemaVersion: "1",
		Channel:       string(mode),
		Summary:       summary,
		RecordedAt:    time.Now().UTC().Format(time.RFC3339),
	}
	if !ok {
		rec.State = DeliveryNotAttempted
		return writeDelivery(outDir, rec)
	}
	if bin == "" {
		rec.Tool = tool
		rec.State = DeliveryFailed
		return writeDelivery(outDir, rec)
	}
	rec.Tool = tool
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	code, err := execFn(ctx, bin, []string{"--stage", "4", summary})
	if err != nil {
		rec.State = DeliveryFailed
		return writeDelivery(outDir, rec)
	}
	rec.State = mapNotifyExit(code)
	return writeDelivery(outDir, rec)
}

func mapNotifyExit(code int) DeliveryState {
	switch code {
	case 0:
		return DeliveryDelivered
	case 3:
		return DeliveryAttempted
	default:
		return DeliveryFailed
	}
}

func notifySummaryForRun(receipt *kpreceipt.RunReceipt, outDir string) string {
	active := len(receipt.ActiveFindings())
	propPath := proposalsRelativePath(outDir)
	count := 0
	if propPath != "" {
		count = countProposalsInDir(outDir)
	}
	return fmt.Sprintf("code-security periodic verdict=%s active=%d proposals=%d path=%s",
		receipt.Verdict(), active, count, propPath)
}

func countProposalsInDir(outDir string) int {
	raw, err := os.ReadFile(filepath.Join(outDir, proposalsFileName)) //#nosec G304 -- bin is a KP-resolved tool path; argv built by KP, not from untrusted input
	if err != nil {
		return 0
	}
	var doc proposalsDocument
	if err := json.Unmarshal(raw, &doc); err != nil {
		return 0
	}
	return len(doc.Proposals)
}

func notifyBinary(mode NotifyMode) (tool, bin string, configured bool) {
	switch mode {
	case NotifyWebhook:
		tool = "kp-notify-webhook"
		if !notifyWebhookConfigured() {
			return tool, "", false
		}
		if v := strings.TrimSpace(os.Getenv("KP_NOTIFY_WEBHOOK_BIN")); v != "" {
			return tool, v, true
		}
		path, err := exec.LookPath(tool)
		return tool, path, err == nil
	case NotifySignal:
		tool = "kp-notify-signal"
		if !notifySignalConfigured() {
			return tool, "", false
		}
		if v := strings.TrimSpace(os.Getenv("KP_NOTIFY_SIGNAL_BIN")); v != "" {
			return tool, v, true
		}
		path, err := exec.LookPath(tool)
		return tool, path, err == nil
	default:
		return "", "", false
	}
}

func notifyWebhookConfigured() bool {
	if strings.TrimSpace(os.Getenv("KP_WEBHOOK_URLS")) != "" {
		return true
	}
	if p := strings.TrimSpace(os.Getenv("KP_WEBHOOK_URLS_FILE")); p != "" {
		return true
	}
	return false
}

func notifySignalConfigured() bool {
	return strings.TrimSpace(os.Getenv("KP_SIGNAL_NUMBER")) != "" &&
		strings.TrimSpace(os.Getenv("KP_SIGNAL_RECIPIENTS")) != ""
}

func defaultNotifyExec(ctx context.Context, binPath string, args []string) (int, error) {
	cmd := exec.CommandContext(ctx, binPath, args...) //#nosec G204 -- bin is a KP-resolved tool path; argv built by KP, not from untrusted input
	cmd.Env = os.Environ()
	if err := cmd.Run(); err != nil {
		if ee, ok := err.(*exec.ExitError); ok {
			return ee.ExitCode(), nil
		}
		return 2, err
	}
	return 0, nil
}

func writeDelivery(outDir string, rec DeliveryRecord) error {
	data, err := json.MarshalIndent(rec, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')
	path := filepath.Join(outDir, deliveryFileName)
	return kpfilesafe.WriteAtomic(outDir, path, data)
}

func proposalsRelativePath(outDir string) string {
	p := filepath.Join(outDir, proposalsFileName)
	if _, err := os.Stat(p); err != nil {
		return ""
	}
	return proposalsFileName
}
