package main

import (
	"os"
	"strings"
	"testing"
)

func TestAllowlistExcludesKpReview(t *testing.T) {
	if _, ok := kpToolAllowlist["kp-review"]; ok {
		t.Fatal("kp-review must not be allowlisted in the TUI")
	}
}

func TestTUISourceNeverResolvesKpReview(t *testing.T) {
	for _, file := range []string{"main.go", "kp_tool.go", "review_phased_argv.go", "review_stream.go"} {
		b, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		s := string(b)
		if strings.Contains(s, `runKPAnswer("kp-review"`) || strings.Contains(s, `resolveKpTool("kp-review"`) {
			t.Fatalf("%s must not exec kp-review", file)
		}
	}
}
