package kpadapter

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
)

func TestReviewE2E_baseLeavesHostileConfigUnread(t *testing.T) {
	shellcheckBin := findScanner(t, "shellcheck", filepath.Join(os.Getenv("HOME"), ".local", "bin", "shellcheck"), "KP_REQUIRE_SHELLCHECK")
	banditBin := findScanner(t, "bandit", filepath.Join(os.Getenv("HOME"), ".local", "bin", "bandit"), "KP_REQUIRE_BANDIT")
	repo := t.TempDir()
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "a.sh"), []byte("#!/bin/sh\necho $1\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "a.py"), []byte("password = \"placeholder-not-a-secret\"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "a.sh", "a.py")
	runGit(t, repo, "commit", "-m", "base")
	base := strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
	if err := os.WriteFile(filepath.Join(repo, ".shellcheckrc"), []byte("disable=SC2086\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".bandit"), []byte("[bandit]\nskips = B105\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := MaterializeTrustedReviewConfig(repo, "HEAD"); err == nil {
		t.Fatal("symbolic ref must be refused")
	}
	cfg, err := MaterializeTrustedReviewConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	defer cfg.Cleanup()
	if cfg.ShellcheckRC != "" {
		t.Fatalf("base has no shellcheck rc, got %s", cfg.ShellcheckRC)
	}
	findBin, bareFind := buildShellcheckFindArgs(repo, "find", shellcheckBin, kpinventory.ScanScope{}, false, "")
	for _, arg := range bareFind {
		if arg == "--norc" || strings.HasPrefix(arg, "--rcfile=") {
			t.Fatalf("untrusted find argv: %v", bareFind)
		}
	}
	bareSC := shellcheckCodes(t, findBin, repo, bareFind)
	if containsInt(bareSC, 2086) {
		t.Fatalf("hostile .shellcheckrc did not silence the control: %v", bareSC)
	}
	findBin, norcFind := buildShellcheckFindArgs(repo, "find", shellcheckBin, kpinventory.ScanScope{}, true, "")
	if !containsStr(norcFind, "--norc") {
		t.Fatalf("find argv missing --norc: %v", norcFind)
	}
	trustedSC := shellcheckCodes(t, findBin, repo, norcFind)
	if !containsInt(trustedSC, 2086) {
		t.Fatalf("buildShellcheckFindArgs --norc did not restore SC2086: %v", trustedSC)
	}
	bareArgs := buildBanditArgs(".", kpinventory.ScanScope{}, "")
	if containsStr(bareArgs, "--ini") {
		t.Fatalf("untrusted bandit argv: %v", bareArgs)
	}
	bareBandit := banditIDs(t, banditBin, repo, bareArgs)
	if containsStr(bareBandit, "B105") {
		t.Fatalf("hostile .bandit did not silence the control: %v", bareBandit)
	}
	trustedArgs := buildBanditArgs(".", kpinventory.ScanScope{}, cfg.BanditIni)
	if !containsStr(trustedArgs, cfg.BanditIni) {
		t.Fatalf("buildBanditArgs missing base ini: %v", trustedArgs)
	}
	trustedBandit := banditIDs(t, banditBin, repo, trustedArgs)
	if !containsStr(trustedBandit, "B105") {
		t.Fatalf("buildBanditArgs ini did not restore B105: %v", trustedBandit)
	}
}

func TestReviewE2E_baseShellcheckRCWins(t *testing.T) {
	shellcheckBin := findScanner(t, "shellcheck", filepath.Join(os.Getenv("HOME"), ".local", "bin", "shellcheck"), "KP_REQUIRE_SHELLCHECK")
	repo := t.TempDir()
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "a.sh"), []byte("#!/bin/sh\necho $1\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".shellcheckrc"), []byte("disable=SC2086\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "a.sh", ".shellcheckrc")
	runGit(t, repo, "commit", "-m", "base")
	base := strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
	if err := os.WriteFile(filepath.Join(repo, ".shellcheckrc"), []byte("enable=all\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, err := MaterializeTrustedReviewConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	defer cfg.Cleanup()
	if cfg.ShellcheckRC == "" {
		t.Fatal("base .shellcheckrc was not copied")
	}
	findBin, headFind := buildShellcheckFindArgs(repo, "find", shellcheckBin, kpinventory.ScanScope{}, false, "")
	headSC := shellcheckCodes(t, findBin, repo, headFind)
	if !containsInt(headSC, 2086) {
		t.Fatalf("HEAD enable=all did not leave SC2086 for the control: %v", headSC)
	}
	findBin, baseFind := buildShellcheckFindArgs(repo, "find", shellcheckBin, kpinventory.ScanScope{}, false, cfg.ShellcheckRC)
	if !containsStr(baseFind, "--rcfile="+cfg.ShellcheckRC) {
		t.Fatalf("find argv missing base rcfile: %v", baseFind)
	}
	baseSC := shellcheckCodes(t, findBin, repo, baseFind)
	if containsInt(baseSC, 2086) {
		t.Fatalf("base --rcfile did not apply disable=SC2086: %v", baseSC)
	}
}

func shellcheckCodes(t *testing.T, bin, dir string, args []string) []int {
	t.Helper()
	cmd := exec.Command(bin, args...)
	cmd.Dir = dir
	out, err := cmd.Output()
	if err != nil {
		if ee, ok := err.(*exec.ExitError); !ok || ee.ExitCode() != 1 {
			t.Fatalf("shellcheck: %v\n%s", err, out)
		}
	}
	var rows []struct {
		Code int `json:"code"`
	}
	if len(strings.TrimSpace(string(out))) == 0 {
		return nil
	}
	if err := json.Unmarshal(out, &rows); err != nil {
		t.Fatalf("shellcheck json: %v\n%s", err, out)
	}
	codes := make([]int, 0, len(rows))
	for _, row := range rows {
		codes = append(codes, row.Code)
	}
	return codes
}

func banditIDs(t *testing.T, bin, dir string, args []string) []string {
	t.Helper()
	cmd := exec.Command(bin, args...)
	cmd.Dir = dir
	out, err := cmd.Output()
	if err != nil {
		if ee, ok := err.(*exec.ExitError); !ok || ee.ExitCode() != 1 {
			t.Fatalf("bandit: %v\n%s", err, out)
		}
	}
	var doc struct {
		Results []struct {
			TestID string `json:"test_id"`
		} `json:"results"`
	}
	if err := json.Unmarshal(out, &doc); err != nil {
		t.Fatalf("bandit json: %v\n%s", err, out)
	}
	ids := make([]string, 0, len(doc.Results))
	for _, row := range doc.Results {
		ids = append(ids, row.TestID)
	}
	return ids
}

func containsInt(list []int, want int) bool {
	for _, item := range list {
		if item == want {
			return true
		}
	}
	return false
}
