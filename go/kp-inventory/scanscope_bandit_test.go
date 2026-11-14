package kpinventory

import "testing"

// bandit only skips a tree when the -x pattern carries the "./" prefix that its own walk
// produces for the target "." (a bare ".venv" or an absolute path leaves the tree walked and
// the adapter times out). Regression for #295: the excludes must be emitted as "./<dir>".
func TestBanditExcludeArgUsesDotSlashPrefix(t *testing.T) {
	scope := ScanScope{IgnoredDirPrefixes: []string{".venv", "docs/private", "./already-prefixed"}}
	got := scope.BanditExcludeArg()
	want := "./.venv,./docs/private,./already-prefixed"
	if got != want {
		t.Fatalf("BanditExcludeArg() = %q, want %q", got, want)
	}
}

func TestBanditExcludeArgEmptyWhenNothingIgnored(t *testing.T) {
	if got := (ScanScope{}).BanditExcludeArg(); got != "" {
		t.Fatalf("BanditExcludeArg() = %q, want empty", got)
	}
}
