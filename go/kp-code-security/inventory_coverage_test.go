package kpcodesecurity

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kp-inventory/baseimage"
	"github.com/DataBoar/keen-platypus/go/kpadapter"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// runCoverage runs the driver on a synthetic tree with the real inventory and one stub scanner
// that completes with zero findings, so only the coverage rows can keep the run from clean.
func runCoverage(t *testing.T, files map[string]string) (*kpreceipt.RunReceipt, string) {
	t.Helper()
	root, out := t.TempDir(), t.TempDir()
	for rel, body := range files {
		p := filepath.Join(root, filepath.FromSlash(rel))
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	kpinventory.SetHostProbe(kpinventory.HermeticHostProbe())
	t.Cleanup(kpinventory.ResetHostProbe)
	deps := stubDeps(t, false)
	deps.Inventory = kpinventory.Inventory
	deps.Runner.Adapters = map[string]kpadapter.Adapter{"semgrep": &stubAdapter{coverage: kpreceipt.CoverageCompleted}}
	res, err := Run(context.Background(), RunOptions{Root: root, OutDir: out, Policy: kppolicy.Default(), Deps: deps})
	if err != nil {
		t.Fatal(err)
	}
	return res.Receipt, out
}

func toolRow(r *kpreceipt.RunReceipt, name string) *kpreceipt.ToolRecord {
	for i := range r.Tools {
		if r.Tools[i].Name == name {
			return &r.Tools[i]
		}
	}
	return nil
}

func readOut(t *testing.T, dir, name string) string {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(dir, name))
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func TestRun_eolBaseImageIsNeverClean(t *testing.T) {
	receipt, out := runCoverage(t, map[string]string{"Dockerfile": "FROM debian:buster-slim\n"})
	row := toolRow(receipt, kpreceipt.ToolBaseImageEOL)
	if row == nil {
		t.Fatal("missing base image row")
	}
	if row.Coverage != kpreceipt.CoverageNotRun || row.Version != baseimage.TableVerifiedAt() {
		t.Fatalf("row %+v", row)
	}
	for _, want := range []string{"advisory data may be incomplete: base image EOL", "Dockerfile:1", "debian:buster-slim", "2024-06-30"} {
		if !strings.Contains(row.CoverageReason, want) {
			t.Fatalf("reason %q misses %q", row.CoverageReason, want)
		}
	}
	if v := receipt.Verdict(); v != kpreceipt.VerdictIncomplete {
		t.Fatalf("verdict %q", v)
	}
	if code := ExitCode(receipt, kppolicy.Default()); code != ExitIncomplete {
		t.Fatalf("exit %d", code)
	}
	for _, name := range []string{reportMDName, reportSARIFName, receiptFileName, "modules/iac.json"} {
		if !strings.Contains(readOut(t, out, name), "debian:buster-slim") {
			t.Fatalf("%s does not carry the notice", name)
		}
	}
}

func TestRun_supportedBaseImageStaysClean(t *testing.T) {
	receipt, out := runCoverage(t, map[string]string{"Dockerfile": "FROM debian:stable-slim\n"})
	if row := toolRow(receipt, kpreceipt.ToolBaseImageEOL); row != nil {
		t.Fatalf("negative control produced %+v", row)
	}
	if v := receipt.Verdict(); v != kpreceipt.VerdictClean {
		t.Fatalf("verdict %q", v)
	}
	if strings.Contains(readOut(t, out, reportMDName), "EOL") {
		t.Fatal("report mentions EOL without an EOL image")
	}
}

func TestRun_unjudgedBaseImageIsDeclared(t *testing.T) {
	receipt, _ := runCoverage(t, map[string]string{"Dockerfile": "ARG TAG\nFROM debian:$TAG\n"})
	row := toolRow(receipt, kpreceipt.ToolBaseImageEOL)
	if row == nil || row.Coverage != kpreceipt.CoverageNotApplicable || !strings.Contains(row.CoverageReason, "not judged") {
		t.Fatalf("row %+v", row)
	}
	if v := receipt.Verdict(); v != kpreceipt.VerdictClean {
		t.Fatalf("an unjudged image must not claim EOL, verdict %q", v)
	}
}

func TestRun_suffixedDockerfileIsRead(t *testing.T) {
	receipt, _ := runCoverage(t, map[string]string{
		"docker/Dockerfile.prod":         "FROM scratch\n",
		"docker/Dockerfile.dev":          "FROM ubuntu:18.04\n",
		"docker/Dockerfile.dockerignore": "FROM debian:buster\n",
	})
	row := toolRow(receipt, kpreceipt.ToolBaseImageEOL)
	if row == nil || !strings.Contains(row.CoverageReason, "docker/Dockerfile.dev:1") || strings.Contains(row.CoverageReason, "buster") {
		t.Fatalf("row %+v", row)
	}
}

// Repository text reaches coverage_reason, which only accepts bounded printable ASCII.
func TestRun_hostileDockerfileKeepsReceiptValid(t *testing.T) {
	files := map[string]string{}
	for _, n := range []string{"a", "b", "c", "d", "e", "f", "g", "h"} {
		files["caf\u00e9-"+n+strings.Repeat("x", 60)+"/Dockerfile"] = "FROM debian:buster-\u202e|`<img>\n"
	}
	receipt, _ := runCoverage(t, files)
	row := toolRow(receipt, kpreceipt.ToolBaseImageEOL)
	if row == nil || len(row.CoverageReason) > kpreceipt.MaxLenCoverageReason {
		t.Fatalf("row %+v", row)
	}
	if !strings.Contains(row.CoverageReason, "more") {
		t.Fatalf("reason hides that items were left out: %q", row.CoverageReason)
	}
}

func TestRun_undetectedLanguagesReachReport(t *testing.T) {
	receipt, out := runCoverage(t, map[string]string{"App.swift": "import UIKit\n", "ui/main.dart": "void main() {}\n"})
	row := toolRow(receipt, kpreceipt.ToolLanguageCoverage)
	if row == nil || row.Coverage != kpreceipt.CoverageNotApplicable || !strings.HasSuffix(row.CoverageReason, "dart, swift") {
		t.Fatalf("row %+v", row)
	}
	if len(row.SignalIDs) != 0 {
		t.Fatalf("invented signals %v", row.SignalIDs)
	}
	if md := readOut(t, out, reportMDName); !strings.Contains(md, "dart, swift") {
		t.Fatalf("report misses the languages:\n%s", md)
	}
}

func TestBaseImageRow_staleTableIsSaid(t *testing.T) {
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "Dockerfile"), []byte("FROM debian:stable\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	doc, err := kpinventory.Inventory(root)
	if err != nil {
		t.Fatal(err)
	}
	verified, err := time.Parse(time.DateOnly, baseimage.TableVerifiedAt())
	if err != nil {
		t.Fatal(err)
	}
	if row := baseImageRow(root, doc, verified); row != nil {
		t.Fatalf("fresh table: %+v", row)
	}
	row := baseImageRow(root, doc, verified.AddDate(0, 0, baseimage.MaxTableAgeDays+1))
	if row == nil || row.Coverage != kpreceipt.CoverageNotApplicable || !strings.Contains(row.CoverageReason, "older than 180 days") {
		t.Fatalf("stale table: %+v", row)
	}
}
