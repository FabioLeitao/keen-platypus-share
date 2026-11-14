package kpbuildstamp

import "testing"

func TestLine(t *testing.T) {
	oldC, oldD := Commit, Dirty
	t.Cleanup(func() {
		Commit, Dirty = oldC, oldD
	})
	Commit, Dirty = "abc123", "false"
	if got := Line(); got != "kp-build abc123 dirty=false" {
		t.Fatalf("got %q", got)
	}
	Commit, Dirty = "abc123", "true"
	if got := Line(); got != "kp-build abc123 dirty=true" {
		t.Fatalf("got %q", got)
	}
	Commit, Dirty = "", "nope"
	if got := Line(); got != "kp-build unknown dirty=unknown" {
		t.Fatalf("got %q", got)
	}
	Commit, Dirty = "unknown", "false"
	if got := Line(); got != "kp-build unknown dirty=unknown" {
		t.Fatalf("got %q", got)
	}
}

func TestWantsStampBareOnly(t *testing.T) {
	if !WantsStamp([]string{"--version"}) {
		t.Fatal("bare --version")
	}
	if !WantsStamp([]string{"--product", "OpenSSH", "--version"}) {
		t.Fatal("flag with no operand")
	}
	if WantsStamp([]string{"--product", "OpenSSH", "--version", "9.6p1"}) {
		t.Fatal("product version must not be the build stamp")
	}
	if WantsStamp(nil) {
		t.Fatal("nil")
	}
}
