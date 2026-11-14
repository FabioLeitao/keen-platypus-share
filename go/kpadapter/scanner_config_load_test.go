package kpadapter

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestBuildGosecArgsOmitConfig(t *testing.T) {
	joined := strings.Join(buildGosecArgs(), " ")
	for _, flag := range []string{"-conf", "-exclude", "-exclude-rules"} {
		if strings.Contains(" "+joined+" ", " "+flag+" ") || strings.HasPrefix(joined, flag) {
			t.Fatalf("gosec argv passes %s: %s", flag, joined)
		}
	}
}

func TestBuildGovulncheckArgsOmitConfig(t *testing.T) {
	got := strings.Join(buildGovulncheckArgs(), " ")
	if got != "-format=json ./..." {
		t.Fatalf("govulncheck argv: %s", got)
	}
}

func TestGosecSiblingConfigDoesNotSilence(t *testing.T) {
	bin := findGosec(t)
	dir := t.TempDir()
	writeGosecModule(t, dir, "\tmd5.New()\n")
	if err := os.WriteFile(filepath.Join(dir, "silence.json"), []byte(`{
  "exclude-rules": [{"path": ".*", "rules": ["G401", "G501"]}]
}`), 0o600); err != nil {
		t.Fatal(err)
	}
	rules := gosecRuleIDs(t, bin, dir)
	if !containsStr(rules, "G401") || !containsStr(rules, "G501") {
		t.Fatalf("sibling config silenced the scan: %v", rules)
	}
	controlled := gosecRuleIDs(t, bin, dir, "-conf", filepath.Join(dir, "silence.json"))
	if containsStr(controlled, "G401") || containsStr(controlled, "G501") {
		t.Fatalf("-conf did not change the result: %v", controlled)
	}
}

func TestGosecNosecDropsMatchingRule(t *testing.T) {
	bin := findGosec(t)
	dir := t.TempDir()
	writeGosecModule(t, dir, "\tmd5.New() // #nosec G401\n")
	rules := gosecRuleIDs(t, bin, dir)
	if containsStr(rules, "G401") {
		t.Fatalf("#nosec left G401: %v", rules)
	}
	if !containsStr(rules, "G501") {
		t.Fatalf("#nosec dropped a rule it does not name: %v", rules)
	}
}

func TestGovulncheckHelpHasNoConfigFileFlag(t *testing.T) {
	bin := findGovulncheck(t)
	cmd := exec.Command(bin, "-help")
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("govulncheck -help: %v\n%s", err, out)
	}
	text := string(out)
	for _, flag := range []string{"-conf", "--config", "config file"} {
		if strings.Contains(text, flag) {
			t.Fatalf("help lists %q", flag)
		}
	}
}

func writeGosecModule(t *testing.T, dir, body string) {
	t.Helper()
	cmd := exec.Command("go", "mod", "init", "example.com/gosecprobe")
	cmd.Dir = dir
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("go mod init: %v\n%s", err, out)
	}
	src := "package main\n\nimport \"crypto/md5\"\n\nfunc main() {\n" + body + "}\n"
	if err := os.WriteFile(filepath.Join(dir, "main.go"), []byte(src), 0o600); err != nil {
		t.Fatal(err)
	}
}

func gosecRuleIDs(t *testing.T, bin, dir string, extra ...string) []string {
	t.Helper()
	args := append([]string{"-fmt=json", "-stdout", "-quiet"}, extra...)
	args = append(args, "./...")
	cmd := exec.Command(bin, args...)
	cmd.Dir = dir
	out, err := cmd.Output()
	if err != nil {
		if ee, ok := err.(*exec.ExitError); ok && ee.ExitCode() == 1 {
			// gosec uses exit 1 when it reports issues
		} else {
			t.Fatalf("gosec: %v\n%s", err, out)
		}
	}
	if len(strings.TrimSpace(string(out))) == 0 {
		return nil
	}
	var doc struct {
		Issues []struct {
			RuleID string `json:"rule_id"`
		} `json:"Issues"`
	}
	if err := json.Unmarshal(out, &doc); err != nil {
		t.Fatalf("gosec json: %v\n%s", err, out)
	}
	ids := make([]string, 0, len(doc.Issues))
	for _, iss := range doc.Issues {
		ids = append(ids, iss.RuleID)
	}
	return ids
}

func containsStr(list []string, want string) bool {
	for _, item := range list {
		if item == want {
			return true
		}
	}
	return false
}

func findGosec(t *testing.T) string {
	t.Helper()
	return findScanner(t, "gosec", filepath.Join(os.Getenv("HOME"), "go", "bin", "gosec"), "KP_REQUIRE_GOSEC")
}

func findGovulncheck(t *testing.T) string {
	t.Helper()
	return findScanner(t, "govulncheck", filepath.Join(os.Getenv("HOME"), "go", "bin", "govulncheck"), "KP_REQUIRE_GOVULNCHECK")
}

func findScanner(t *testing.T, name, fallback, requireEnv string) string {
	t.Helper()
	if p, err := exec.LookPath(name); err == nil {
		return p
	}
	if st, err := os.Stat(fallback); err == nil && !st.IsDir() {
		return fallback
	}
	// CI images do not ship these binaries on PATH. check-all runs them via
	// go run @pin. The argv tests above always run. The live probe runs when
	// the binary is installed, and fails closed when the require env is set.
	if os.Getenv(requireEnv) == "1" {
		t.Fatalf("%s is required but was not found", name)
	}
	t.Skip(name + " not installed")
	return ""
}

func TestScannerConfigLoad_everyAdapterHasARow(t *testing.T) {
	root := repoRoot(t)
	for _, path := range []string{
		filepath.Join(root, "docs", "SCANNER_CONFIG_LOAD.md"),
		filepath.Join(root, "docs", "SCANNER_CONFIG_LOAD.pt_BR.md"),
	} {
		rows := scannerConfigRows(t, path)
		for _, id := range BuiltinAdapterIDs() {
			row, ok := rows[id]
			if !ok {
				t.Errorf("%s has no table row in %s", id, path)
				continue
			}
			lower := strings.ToLower(row)
			unmeasured := strings.Contains(lower, "not measured") ||
				strings.Contains(lower, "não medido") ||
				strings.Contains(lower, "not probed") ||
				strings.Contains(lower, "não sondado")
			if unmeasured {
				t.Errorf("%s still says it was not measured in %s: %s", id, path, row)
			}
		}
	}
}

func scannerConfigRows(t *testing.T, path string) map[string]string {
	t.Helper()
	text, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	rows := map[string]string{}
	for _, line := range strings.Split(string(text), "\n") {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "|") {
			continue
		}
		cells := strings.Split(line, "|")
		if len(cells) < 3 {
			continue
		}
		name := strings.TrimSpace(cells[1])
		if name == "" || name == "Adapter" || name == "Adaptador" || strings.Contains(name, "---") {
			continue
		}
		rows[name] = line
	}
	return rows
}
