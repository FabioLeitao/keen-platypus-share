package kpadapter

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestBootstrapPinsMatchScript(t *testing.T) {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	script := filepath.Join(filepath.Dir(file), "..", "..", "scripts", "lib", "kp-tool-bootstrap.sh")
	body, err := os.ReadFile(script)
	if err != nil {
		t.Fatal(err)
	}
	text := string(body)
	for _, needle := range []string{
		"semgrep==" + BootstrapPinSemgrep,
		"zizmor==" + BootstrapPinZizmor,
	} {
		if !strings.Contains(text, needle) {
			t.Fatalf("bootstrap script missing %q", needle)
		}
	}
}

func TestRunner_semgrepOlderThanPinWarnsAndStaysCompleted(t *testing.T) {
	var warn bytes.Buffer
	out := runPinnedVersion(t, SemgrepToolName, "1.148.0", &warn)
	if out.Tools[0].Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
	want := "semgrep 1.148.0 esta abaixo do pin 1.178.0 do bootstrap"
	if out.Tools[0].CoverageReason != want {
		t.Fatalf("reason %q", out.Tools[0].CoverageReason)
	}
	if !strings.Contains(warn.String(), "kp-code-security: "+want) {
		t.Fatalf("stderr %q", warn.String())
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
}

func TestRunner_semgrepAtOrAbovePinIsSilent(t *testing.T) {
	for _, version := range []string{"1.178.0", "1.180.0"} {
		t.Run(version, func(t *testing.T) {
			var warn bytes.Buffer
			out := runPinnedVersion(t, SemgrepToolName, version, &warn)
			if out.Tools[0].Coverage != kpreceipt.CoverageCompleted {
				t.Fatalf("coverage %q", out.Tools[0].Coverage)
			}
			if out.Tools[0].CoverageReason != "" {
				t.Fatalf("reason %q", out.Tools[0].CoverageReason)
			}
			if warn.Len() != 0 {
				t.Fatalf("stderr %q", warn.String())
			}
		})
	}
}

func TestRunner_semgrepUnparsedVersionDoesNotFail(t *testing.T) {
	var warn bytes.Buffer
	out := runPinnedVersion(t, SemgrepToolName, "not-a-version", &warn)
	if out.Tools[0].Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
	if out.Tools[0].CoverageReason != "" {
		t.Fatalf("reason %q", out.Tools[0].CoverageReason)
	}
	if !strings.Contains(warn.String(), "nao pode ser comparada") {
		t.Fatalf("stderr %q", warn.String())
	}
}

func runPinnedVersion(t *testing.T, name, version string, warn *bytes.Buffer) *kpreceipt.RunReceipt {
	t.Helper()
	runner := Runner{
		Warn: warn,
		Adapters: map[string]Adapter{
			name: &fakeAdapter{
				name: name,
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					return Result{Coverage: kpreceipt.CoverageCompleted, Version: version}, nil
				},
			},
		},
		Resolve: mapResolver{name: "/opt/bin/" + name},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      ".",
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{{Adapter: name, SignalIDs: []string{"sig"}}},
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	return out
}
