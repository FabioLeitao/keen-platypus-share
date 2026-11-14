package main

import (
	"strings"
	"testing"
)

func TestBuildReviewPhasedPRArgvLadderAndExternal(t *testing.T) {
	args, err := BuildReviewPhasedPRArgv("DataBoar/keen-platypus", "251", false)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Join(args, " ") != "--repo DataBoar/keen-platypus --pr 251 --provider ladder" {
		t.Fatalf("args %v", args)
	}
	args, err = BuildReviewPhasedPRArgv("DataBoar/keen-platypus", "251", true)
	if err != nil {
		t.Fatal(err)
	}
	if !containsAll(args, "--allow-external-tier", "--provider", "ladder") {
		t.Fatalf("args %v", args)
	}
}

func TestBuildReviewPhasedBaseArgv(t *testing.T) {
	args, err := BuildReviewPhasedBaseArgv("origin/main", true)
	if err != nil {
		t.Fatal(err)
	}
	if !containsAll(args, "--base", "origin/main", "--provider", "ladder", "--allow-external-tier") {
		t.Fatalf("args %v", args)
	}
	for _, bad := range []string{"", "-main", "a..b", "a b", "a\x01b"} {
		if _, err := BuildReviewPhasedBaseArgv(bad, false); err == nil {
			t.Fatalf("ref %q must be refused", bad)
		}
	}
}

func TestBuildReviewPhasedPRArgvRejectsBadSlug(t *testing.T) {
	if _, err := BuildReviewPhasedPRArgv("DataBoar", "1", false); err == nil {
		t.Fatal("expected slug error")
	}
}

func containsAll(args []string, need ...string) bool {
	joined := strings.Join(args, "\x00")
	for _, n := range need {
		if !strings.Contains(joined, n) {
			return false
		}
	}
	return true
}
