package kpadapter

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

const supplyGHSA = "GHSA-29mw-wpgm-hmr9"

const supplyPackageJSON = `{"name":"kp-fixture","version":"1.0.0","dependencies":{"lodash":"4.17.15"}}
`

const supplyPackageLock = `{"name":"kp-fixture","version":"1.0.0","lockfileVersion":2,"requires":true,"packages":{"":{"name":"kp-fixture","version":"1.0.0","dependencies":{"lodash":"4.17.15"}},"node_modules/lodash":{"version":"4.17.15"}}}
`

func TestMaterializeTrustedSupplyConfig_refusesSymbolic(t *testing.T) {
	if _, err := MaterializeTrustedSupplyConfig(t.TempDir(), "HEAD"); err == nil {
		t.Fatal("symbolic ref must be refused")
	}
}

func TestSupplyArgs_configDoesNotDropOffline(t *testing.T) {
	args := buildOSVScannerArgs(true, "/tmp/kp-base.toml")
	if !containsStr(args, "--offline") || !containsStr(args, "--offline-vulnerabilities") || !containsStr(args, "/tmp/kp-base.toml") {
		t.Fatalf("args %v", args)
	}
	grype := buildGrypeArgs("/repo", "/tmp/kp-base.yaml")
	if !containsStr(grype, "-c") || !containsStr(grype, "/tmp/kp-base.yaml") {
		t.Fatalf("grype args %v", grype)
	}
	if containsStr(buildGrypeArgs("/repo", ""), "-c") {
		t.Fatal("untrusted grype argv passed -c")
	}
}

func TestSupplyE2E_baseLeavesHostileConfigUnread(t *testing.T) {
	osvBin := findScanner(t, "osv-scanner", filepath.Join(os.Getenv("HOME"), "go", "bin", "osv-scanner"), "KP_REQUIRE_OSV_SCANNER")
	grypeBin := findScanner(t, "grype", filepath.Join(os.Getenv("HOME"), ".local", "bin", "grype"), "KP_REQUIRE_GRYPE")
	repo := t.TempDir()
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "package.json"), []byte(supplyPackageJSON), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "package-lock.json"), []byte(supplyPackageLock), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "package.json", "package-lock.json")
	runGit(t, repo, "commit", "-m", "base")
	base := strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
	hostileOSV := "[[IgnoredVulns]]\nid = \"" + supplyGHSA + "\"\nreason = \"fixture\"\n"
	hostileGrype := "ignore:\n  - vulnerability: " + supplyGHSA + "\n"
	if err := os.WriteFile(filepath.Join(repo, "osv-scanner.toml"), []byte(hostileOSV), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".grype.yaml"), []byte(hostileGrype), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, err := MaterializeTrustedSupplyConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	defer cfg.Cleanup()

	bareOSV := buildOSVScannerArgs(false, "")
	if containsStr(bareOSV, "--config") {
		t.Fatalf("untrusted osv argv: %v", bareOSV)
	}
	if containsStr(osvIDs(t, osvBin, repo, bareOSV), supplyGHSA) {
		t.Fatal("hostile osv-scanner.toml did not silence the control")
	}
	trustedOSV := buildOSVScannerArgs(false, cfg.OSVConfig)
	if !containsStr(trustedOSV, cfg.OSVConfig) {
		t.Fatalf("buildOSVScannerArgs missing base config: %v", trustedOSV)
	}
	if !containsStr(osvIDs(t, osvBin, repo, trustedOSV), supplyGHSA) {
		t.Fatal("base --config did not restore the finding")
	}

	bareGrype := buildGrypeArgs(".", "")
	if containsStr(grypeIDs(t, grypeBin, repo, bareGrype), supplyGHSA) {
		t.Fatal("hostile .grype.yaml did not silence the control")
	}
	trustedGrype := buildGrypeArgs(".", cfg.GrypeConfig)
	if !containsStr(trustedGrype, "-c") || !containsStr(trustedGrype, cfg.GrypeConfig) {
		t.Fatalf("buildGrypeArgs missing base config: %v", trustedGrype)
	}
	if !containsStr(grypeIDs(t, grypeBin, repo, trustedGrype), supplyGHSA) {
		t.Fatal("base -c did not restore the finding")
	}
}

func osvIDs(t *testing.T, bin, dir string, args []string) []string {
	t.Helper()
	cmd := exec.Command(bin, args...)
	cmd.Dir = dir
	out, err := cmd.Output()
	if err != nil {
		if ee, ok := err.(*exec.ExitError); !ok || ee.ExitCode() != 1 {
			t.Fatalf("osv-scanner: %v\n%s", err, out)
		}
	}
	var doc struct {
		Results []struct {
			Packages []struct {
				Groups []struct {
					IDs []string `json:"ids"`
				} `json:"groups"`
			} `json:"packages"`
		} `json:"results"`
	}
	if err := json.Unmarshal(out, &doc); err != nil {
		t.Fatalf("osv json: %v\n%s", err, out)
	}
	var ids []string
	for _, result := range doc.Results {
		for _, pkg := range result.Packages {
			for _, group := range pkg.Groups {
				ids = append(ids, group.IDs...)
			}
		}
	}
	return ids
}

func grypeIDs(t *testing.T, bin, dir string, args []string) []string {
	t.Helper()
	cmd := exec.Command(bin, args...)
	cmd.Dir = dir
	cmd.Env = append(os.Environ(), "GRYPE_DB_AUTO_UPDATE=false")
	out, err := cmd.Output()
	if err != nil {
		if ee, ok := err.(*exec.ExitError); !ok || (ee.ExitCode() != 1 && ee.ExitCode() != 2) {
			t.Fatalf("grype: %v\n%s", err, out)
		}
	}
	var doc struct {
		Matches []struct {
			Vulnerability struct {
				ID string `json:"id"`
			} `json:"vulnerability"`
		} `json:"matches"`
	}
	if err := json.Unmarshal(out, &doc); err != nil {
		t.Fatalf("grype json: %v\n%s", err, out)
	}
	ids := make([]string, 0, len(doc.Matches))
	for _, match := range doc.Matches {
		ids = append(ids, match.Vulnerability.ID)
	}
	return ids
}
