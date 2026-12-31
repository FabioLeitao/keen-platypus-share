package kpadapter

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"time"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpgit"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

var gitleaksCommitRE = regexp.MustCompile(`^([0-9a-f]{40}|[0-9a-f]{64})$`)

func defaultPathExistsAtHead(root, sha, path string) (bool, error) {
	return kpgit.PathExistsAtRef(root, sha, path)
}

// pathExistsAtHead is kpgit.PathExistsAtRef. Tests replace it.
var pathExistsAtHead = defaultPathExistsAtHead

// GitleaksToolName is the adapter id for secrets scanning.
const GitleaksToolName = "gitleaks"

// GitleaksAdapter runs gitleaks with check-all argv patterns (#232).
type GitleaksAdapter struct {
	HeadSHA   string
	Exec      ToolExec
	ScanScope kpinventory.ScanScope
	// ConfigPath and IgnorePath are copies from the base commit. Both empty
	// means the scan reads whatever the worktree has. When ConfigPath is set,
	// the git scan runs in a bare clone so the worktree .gitleaksignore is
	// not opened (gitleaks 8.30.1 opens that file even when -i names another).
	ConfigPath string
	IgnorePath string
}

func (a *GitleaksAdapter) Name() string { return GitleaksToolName }

func (a *GitleaksAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	execFn := toolExecOrDefault(a.Exec, nil)
	if gitleaksTooOld(ctx, binPath, root, execFn) {
		return Result{Coverage: kpreceipt.CoverageNotRun, CoverageReason: gitleaksTooOldReason}, nil
	}
	scanRoot := root
	args := buildGitleaksArgs()
	if a.ConfigPath != "" {
		bare, cleanup, cloneErr := cloneBareRepo(ctx, root)
		if cloneErr != nil {
			return Result{Coverage: kpreceipt.CoverageFailed, CoverageReason: "gitleaks bare clone failed"}, cloneErr
		}
		defer cleanup()
		scanRoot = bare
		args = append(args, "-c", a.ConfigPath)
		if a.IgnorePath != "" {
			args = append(args, "-i", a.IgnorePath)
		}
	}
	stdout, stderr, code, runErr := execFn(ctx, binPath, args, scanRoot)
	diag := firstStderrLine(stderr)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed, CoverageReason: diag}, runErr
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed, CoverageReason: diag}, nil
	}
	if gitReason, failed := gitleaksGitFailure(stderr); failed {
		return Result{Coverage: kpreceipt.CoverageFailed, CoverageReason: gitReason}, nil
	}
	findings, err := decodeGitleaksFindings(stdout, root, adapterHeadSHA(a.HeadSHA))
	if err != nil {
		return Result{Coverage: kpreceipt.CoverageFailed, CoverageReason: diag}, err
	}
	coverage := kpreceipt.CoverageCompleted
	reason := ""
	if code != 0 && len(findings) == 0 {
		coverage = kpreceipt.CoverageFailed
		reason = diag
	}
	version := toolVersion(ctx, binPath, []string{"version"}, execFn, nil)
	return Result{
		Coverage:       coverage,
		CoverageReason: reason,
		Findings:       findings,
		Version:        version,
	}, nil
}

// cloneBareRepo copies git objects without the worktree. gitleaks git opens
// <repo>/.gitleaksignore from that worktree even when -i names another file
// (measured on 8.30.1). A bare repo has no worktree file to open.
func cloneBareRepo(ctx context.Context, repo string) (bare string, cleanup func(), err error) {
	parent, err := os.MkdirTemp("", "kp-gitleaks-bare-")
	if err != nil {
		return "", nil, err
	}
	bare = filepath.Join(parent, "repo.git")
	cloneCtx, cancel := context.WithTimeout(ctx, 2*time.Minute)
	defer cancel()
	if err := gitCloneBare(cloneCtx, repo, bare); err != nil {
		_ = os.RemoveAll(parent)
		return "", nil, err
	}
	return bare, func() { _ = os.RemoveAll(parent) }, nil
}

// gitCloneBareArgs is the only clone argv. A local source hardlinks pack
// files unless --no-hardlinks is set. The dest is a private temp dir, often
// another device than the worktree (tmpfs vs the repo disk), and the hardlink
// fails with "Invalid cross-device link".
func gitCloneBareArgs(repo, bare string) []string {
	return []string{"clone", "--bare", "--no-hardlinks", "--", repo, bare}
}

func gitCloneBare(ctx context.Context, repo, bare string) error {
	cmd := exec.CommandContext(ctx, "git", gitCloneBareArgs(repo, bare)...) //#nosec G204 -- git subcommand is fixed; repo is the operator scan root, not diff or issue content
	cmd.Env = scrubbedEnv(nil)
	out, err := cmd.CombinedOutput()
	if err != nil {
		return fmt.Errorf("kp-adapter: gitleaks bare clone: %w: %s", err, bytes.TrimSpace(out))
	}
	return nil
}

func buildGitleaksArgs() []string {
	return []string{
		"git", ".",
		"--no-banner",
		"--redact",
		"--exit-code", "1",
		"--report-format", "json",
		"--report-path", "-",
	}
}

// gitleaksTooOldReason is fixed text: it must not echo output of a binary KP refuses to run.
const gitleaksTooOldReason = "gitleaks is too old: it needs the git subcommand and --report-path - on stdout; install the version pinned in scripts/lib/kp-tool-bootstrap.sh"

// gitleaksTooOld reads --help before any scan. A release without the git subcommand (Debian
// ships 8.16) takes --report-path - as a file name and writes "-" into the target. When --help
// says nothing usable the answer is false: the git argv is still safe, because such a release
// stops at the unknown command. The version string cannot decide, since the Debian build
// prints "version is set by build process".
func gitleaksTooOld(ctx context.Context, binPath, root string, execFn ToolExec) bool {
	stdout, stderr, code, runErr := execFn(ctx, binPath, []string{"--help"}, root)
	if runErr != nil || code != 0 {
		return false
	}
	help := string(stdout) + "\n" + string(stderr)
	if !gitleaksHelpListsGit(help) {
		return true
	}
	for _, line := range strings.Split(help, "\n") {
		if strings.Contains(line, "--report-path") {
			return !strings.Contains(line, "stdout")
		}
	}
	return false
}

func gitleaksHelpListsGit(help string) bool {
	for _, line := range strings.Split(help, "\n") {
		fields := strings.Fields(line)
		if len(fields) > 0 && fields[0] == "git" {
			return true
		}
	}
	return false
}

var ansiEscapeRE = regexp.MustCompile("\x1b\\[[0-9;]*[A-Za-z]")

// gitleaksGitFailure reports the git error that gitleaks logged. gitleaks
// 8.30.1 logs "[git] fatal: ..." and error="stderr is not empty" when the git
// it runs fails (for one, safe.bareRepository=explicit refusing the bare
// clone), and still exits 0 with an empty report. That scan did not read the
// history, so it is failed coverage, never a clean one (5.51, #543).
func gitleaksGitFailure(stderr []byte) (string, bool) {
	text := ansiEscapeRE.ReplaceAllString(string(stderr), "")
	if !strings.Contains(text, "[git] fatal:") && !strings.Contains(text, "stderr is not empty") {
		return "", false
	}
	for _, line := range strings.Split(text, "\n") {
		if i := strings.Index(line, "[git] "); i >= 0 {
			return kpreceipt.SanitizeIdentifierField("gitleaks: git failed: " + strings.TrimSpace(line[i+len("[git] "):])), true
		}
	}
	return "gitleaks: git failed: stderr is not empty", true
}

func firstStderrLine(stderr []byte) string {
	for _, line := range strings.Split(string(stderr), "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		return kpreceipt.SanitizeIdentifierField(line)
	}
	return ""
}

type gitleaksReportRow struct {
	RuleID      string `json:"RuleID"`
	StartLine   int    `json:"StartLine"`
	EndLine     int    `json:"EndLine"`
	Secret      string `json:"Secret"`
	Match       string `json:"Match"`
	File        string `json:"File"`
	Fingerprint string `json:"Fingerprint"`
	Commit      string `json:"Commit"`
}

type headPathCache struct {
	root string
	sha  string
	seen map[string]bool
}

func (c *headPathCache) exists(path string) (bool, error) {
	if c.seen == nil {
		c.seen = map[string]bool{}
	}
	if v, ok := c.seen[path]; ok {
		return v, nil
	}
	ok, err := pathExistsAtHead(c.root, c.sha, path)
	if err != nil {
		return false, err
	}
	c.seen[path] = ok
	return ok, nil
}

func decodeGitleaksFindings(stdout []byte, root, snapshotSHA string) ([]kpreceipt.Finding, error) {
	stdout = bytes.TrimSpace(stdout)
	if len(stdout) == 0 || string(stdout) == "null" {
		return nil, nil
	}
	var rows []gitleaksReportRow
	if err := json.Unmarshal(stdout, &rows); err != nil {
		return nil, fmt.Errorf("kp-adapter: gitleaks json: %w", err)
	}
	findings := make([]kpreceipt.Finding, 0, len(rows))
	cache := &headPathCache{root: root, sha: snapshotSHA}
	for _, row := range rows {
		if row.RuleID == "" || row.File == "" {
			return nil, fmt.Errorf("kp-adapter: gitleaks json: incomplete row")
		}
		start := row.StartLine
		end := row.EndLine
		if start < 1 {
			start = 1
		}
		if end < start {
			end = start
		}
		path := filepath.ToSlash(filepath.Clean(row.File))
		path = strings.TrimPrefix(path, "./")
		ruleID := gitleaksFindingRuleID(row)
		finding := kpreceipt.Finding{
			RuleID: ruleID,
			Tool:   GitleaksToolName,
			Location: kpreceipt.Location{
				Path:        path,
				StartLine:   start,
				EndLine:     end,
				SnapshotSHA: snapshotSHA,
			},
			ToolSeverity:   "high",
			CandidateState: kpreceipt.CandidateSuspected,
		}
		if row.Commit != "" {
			if !gitleaksCommitRE.MatchString(row.Commit) {
				return nil, fmt.Errorf("kp-adapter: gitleaks json: invalid commit")
			}
			if snapshotSHA == "" {
				return nil, fmt.Errorf("kp-adapter: gitleaks json: missing head sha")
			}
			exists, err := cache.exists(path)
			if err != nil {
				return nil, err
			}
			finding.Commit = row.Commit
			finding.ExistsAtHead = &exists
		}
		findings = append(findings, finding)
	}
	return findings, nil
}

func gitleaksFindingRuleID(row gitleaksReportRow) string {
	material := row.Fingerprint
	if material == "" {
		material = fmt.Sprintf("%s:%s:%d:%d", row.RuleID, row.File, row.StartLine, row.EndLine)
	}
	sum := sha256.Sum256([]byte(material))
	digest := hex.EncodeToString(sum[:])
	return fmt.Sprintf("%s@%s", row.RuleID, digest)
}
