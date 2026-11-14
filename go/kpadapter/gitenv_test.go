package kpadapter

import (
	"os"
	"strings"
	"testing"
)

// TestMain: these tests run git in temporary directories. A git hook exports
// GIT_DIR and GIT_INDEX_FILE, and those override git -C. Drop every GIT_*
// variable so the tests cannot write the real repository.
func TestMain(m *testing.M) {
	// The exec helper re-runs this binary to read the scrubbed environment.
	// Unsetting GIT_* in that child hides GIT_CONFIG_GLOBAL=/dev/null.
	if os.Getenv(execTestWantHelper) != "1" {
		for _, kv := range os.Environ() {
			if name, _, ok := strings.Cut(kv, "="); ok && strings.HasPrefix(name, "GIT_") {
				os.Unsetenv(name)
			}
		}
	}
	os.Exit(m.Run())
}
