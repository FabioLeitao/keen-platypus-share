package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestPublishGHRefusesBinaryInCwd(t *testing.T) {
	dir := t.TempDir()
	ran := filepath.Join(dir, "ran")
	script := "#!/bin/sh\n: > " + ran + "\nexit 0\n"
	if err := os.WriteFile(filepath.Join(dir, "gh"), []byte(script), 0o700); err != nil { //#nosec G306 -- the case is an executable named gh
		t.Fatal(err)
	}
	body := filepath.Join(dir, "body.md")
	const secret = "comment-body-must-not-leak"
	if err := os.WriteFile(body, []byte(secret+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Chdir(dir)
	t.Setenv("PATH", dir)
	t.Setenv("KP_PUBLISH_REPO_ALLOWLIST", "DataBoar/keen-platypus")
	err := postGHComment(dir, "DataBoar/keen-platypus", "pr", "1", body)
	if err == nil {
		t.Fatal("gh inside cwd was accepted")
	}
	if strings.Contains(err.Error(), secret) {
		t.Fatal("refusal leaked the comment body")
	}
	if _, statErr := os.Stat(ran); statErr == nil {
		t.Fatal("fake gh ran")
	}
}

func TestPublishRepoAllowlistRefuses(t *testing.T) {
	t.Setenv("KP_PUBLISH_REPO_ALLOWLIST", "DataBoar/keen-platypus")
	if err := publishRepoAllowed("Other/repo"); err == nil {
		t.Fatal("repo outside the allowlist was accepted")
	}
	if err := publishRepoAllowed("DataBoar/keen-platypus"); err != nil {
		t.Fatal(err)
	}
	t.Setenv("KP_PUBLISH_REPO_ALLOWLIST", "")
	if err := publishRepoAllowed("DataBoar/keen-platypus"); err == nil {
		t.Fatal("empty allowlist was accepted")
	}
}
