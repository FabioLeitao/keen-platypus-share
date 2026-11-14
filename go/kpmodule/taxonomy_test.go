package kpmodule

import "testing"

func TestModuleForAdapter_known(t *testing.T) {
	got, err := ModuleForAdapter("gitleaks")
	if err != nil || got != Secrets {
		t.Fatalf("gitleaks: %v %q", err, got)
	}
	got, err = ModuleForAdapter("gosec")
	if err != nil || got != ID("lang.go") {
		t.Fatalf("gosec: %v %q", err, got)
	}
}

func TestModuleForAdapter_unknown(t *testing.T) {
	_, err := ModuleForAdapter("not-a-real-adapter")
	if err == nil {
		t.Fatal("expected error")
	}
}
