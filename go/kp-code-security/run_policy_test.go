package kpcodesecurity

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpinstructions"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
)

func TestRun_policyFileSetsInstructionsDigest(t *testing.T) {
	root := t.TempDir()
	out := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "main.go"), []byte("package main\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	policyDir := filepath.Join(root, ".kp", "code-security")
	if err := os.MkdirAll(policyDir, 0o755); err != nil {
		t.Fatal(err)
	}
	raw := []byte(`{
		"schema_version": "1",
		"mode": "advisory",
		"baseline_path": ".kp/code-security/baseline.json",
		"suppressions_path": ".kp/code-security/suppressions.json"
	}`)
	if err := os.WriteFile(filepath.Join(policyDir, "policy.json"), raw, 0o644); err != nil {
		t.Fatal(err)
	}
	loaded, err := kppolicy.Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	loaded.FromFile = true
	wantBundle, err := kpinstructions.ForCodeSecurityRun("", root, "", false, false, loaded)
	if err != nil {
		t.Fatal(err)
	}
	wantDigest := wantBundle.Digest()
	res, err := Run(context.Background(), RunOptions{
		Root:   root,
		OutDir: out,
		Deps:   stubDeps(t, false),
	})
	if err != nil {
		t.Fatal(err)
	}
	if !res.Policy.FromFile {
		t.Fatal("expected policy loaded from file")
	}
	if res.Policy.InstructionsDigest != wantDigest {
		t.Fatalf("digest %q want %q", res.Policy.InstructionsDigest, wantDigest)
	}
	if res.Receipt.InstructionsDigest != wantDigest {
		t.Fatalf("receipt digest %q want %q", res.Receipt.InstructionsDigest, wantDigest)
	}
}

func TestRun_noPolicyFileUsesDefaultDigest(t *testing.T) {
	root := t.TempDir()
	out := t.TempDir()
	def := kppolicy.Default()
	wantBundle, err := kpinstructions.ForCodeSecurityRun("", root, "", false, false, def)
	if err != nil {
		t.Fatal(err)
	}
	wantDigest := wantBundle.Digest()
	res, err := Run(context.Background(), RunOptions{
		Root:   root,
		OutDir: out,
		Deps:   stubDeps(t, false),
	})
	if err != nil {
		t.Fatal(err)
	}
	if res.Policy.FromFile {
		t.Fatal("expected default policy")
	}
	if res.Receipt.InstructionsDigest != wantDigest {
		t.Fatalf("digest %q want %q", res.Receipt.InstructionsDigest, wantDigest)
	}
}
