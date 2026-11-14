package kpcodesecurity

import (
	"os"
	"strings"
	"testing"
)

// TestMain: these tests run git in temporary directories (git init, config, commit). When the tests are started
// by a git hook (pre-push runs check-all --fast), git exports GIT_DIR, GIT_INDEX_FILE and friends, and they
// override `git -C <dir>`: the commands then hit the REAL repository (stray "init" commits, core.bare and
// user.name written into its config). The tests never inherit any GIT_* variable.
func TestMain(m *testing.M) {
	for _, kv := range os.Environ() {
		if name, _, ok := strings.Cut(kv, "="); ok && strings.HasPrefix(name, "GIT_") {
			os.Unsetenv(name)
		}
	}
	os.Exit(m.Run())
}
