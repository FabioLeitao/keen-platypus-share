package kpcandidate

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"

	"github.com/DataBoar/keen-platypus/go/kpgit"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const (
	reasonCurlNoHeader = "curl-auth-header: no credential header on the finding line"
	reasonProseKey     = "generic-api-key: prose without a key assignment"
	reasonJWTFixture   = "jwt fixture basename hybrid_hostile"
)

var (
	credHeaderRE = regexp.MustCompile(`(?i)(?:--header|-H)(?:\s+|=)['"]?[^\n]{0,240}?(?:Authorization|X-Api-Key|Bearer|Basic)`)
	akiaRE       = regexp.MustCompile(`AKIA[0-9A-Z]{16}`)
	assignRE     = regexp.MustCompile(`(?:=|:=|:)\s*(?:"(?:[^"\\]|\\.){16,}"|'(?:[^'\\]|\\.){16,}'|[A-Za-z0-9+/=_-]{20,})`)
)

// LineContextDismiss drops a candidate only when the line text matches a known false-positive
// shape. The directory of the path is not an input. A read failure leaves the candidate undecided.
type LineContextDismiss struct {
	Root  string
	mu    sync.Mutex
	cache map[string]fileLines
}

type fileLines struct {
	lines []string
	err   error
}

func (d *LineContextDismiss) Kind() ValidatorKind { return ValidatorRuleRecheck }

func (d *LineContextDismiss) Tool() string { return "line-context" }

func (d *LineContextDismiss) Validate(_ context.Context, f kpreceipt.Finding) (ValidateResult, error) {
	switch {
	case f.Tool == "gitleaks" && rulePrefix(f.RuleID) == "curl-auth-header":
		text, ok := d.findingText(f)
		if !ok {
			return ValidateResult{Decision: DecisionUndecided}, nil
		}
		if credHeaderRE.MatchString(text) {
			return ValidateResult{Decision: DecisionUndecided}, nil
		}
		return ValidateResult{Decision: DecisionDismissed, Reason: reasonCurlNoHeader}, nil
	case f.Tool == "gitleaks" && rulePrefix(f.RuleID) == "generic-api-key":
		text, ok := d.findingText(f)
		if !ok {
			return ValidateResult{Decision: DecisionUndecided}, nil
		}
		if hasKeyAssignment(text) {
			return ValidateResult{Decision: DecisionUndecided}, nil
		}
		return ValidateResult{Decision: DecisionDismissed, Reason: reasonProseKey}, nil
	case f.Tool == "bandit" && banditTrigger(rulePrefix(f.RuleID), ""):
		lines, ok := d.file(f)
		if !ok {
			return ValidateResult{Decision: DecisionUndecided}, nil
		}
		line, ok := lineAt(lines, f.Location.StartLine)
		if !ok || !banditTrigger(rulePrefix(f.RuleID), line) || !testContextAbove(lines, f.Location.StartLine) {
			return ValidateResult{Decision: DecisionUndecided}, nil
		}
		return ValidateResult{Decision: DecisionDismissed, Reason: fmt.Sprintf("bandit %s: trigger inside a test function", rulePrefix(f.RuleID))}, nil
	default:
		if jwtFixtureName(f.Location.Path) {
			return ValidateResult{Decision: DecisionDismissed, Reason: reasonJWTFixture}, nil
		}
		return ValidateResult{Decision: DecisionUndecided}, nil
	}
}

func rulePrefix(ruleID string) string {
	if i := strings.IndexByte(ruleID, '@'); i >= 0 {
		return ruleID[:i]
	}
	return ruleID
}

func hasKeyAssignment(line string) bool {
	return akiaRE.MatchString(line) || assignRE.MatchString(line)
}

func jwtFixtureName(path string) bool {
	base := filepath.Base(filepath.ToSlash(path))
	return strings.HasPrefix(base, "hybrid_hostile") && strings.HasSuffix(base, ".jwt")
}

func banditTrigger(rule, line string) bool {
	switch rule {
	case "B101":
		return line == "" || strings.Contains(line, "assert")
	case "B104":
		return line == "" || strings.Contains(line, "0.0.0.0")
	case "B108":
		return line == "" || strings.Contains(line, "/tmp") || strings.Contains(line, "/var/tmp") || strings.Contains(line, "/dev/shm")
	case "B701":
		lower := strings.ToLower(line)
		return line == "" || (strings.Contains(lower, "autoescape") && strings.Contains(lower, "false"))
	default:
		return false
	}
}

// testContextAbove reports whether the nearest def or class above startLine is a test.
// Indentation is ignored. A test function earlier in the file does not cover a later sibling.
func testContextAbove(lines []string, startLine int) bool {
	limit := startLine - 1
	if limit > len(lines) {
		limit = len(lines)
	}
	for i := limit - 1; i >= 0; i-- {
		s := strings.TrimSpace(lines[i])
		if !isDefOrClass(s) {
			continue
		}
		return strings.HasPrefix(s, "def test_") || strings.HasPrefix(s, "async def test_") || strings.HasPrefix(s, "class Test")
	}
	return false
}

func isDefOrClass(s string) bool {
	return strings.HasPrefix(s, "def ") || strings.HasPrefix(s, "async def ") || strings.HasPrefix(s, "class ")
}

func (d *LineContextDismiss) findingText(f kpreceipt.Finding) (string, bool) {
	lines, ok := d.file(f)
	if !ok {
		return "", false
	}
	start := f.Location.StartLine
	if start < 1 || start > len(lines) {
		return "", false
	}
	var b strings.Builder
	for i := start - 1; i < len(lines) && i < start-1+8; i++ {
		line := lines[i]
		b.WriteString(line)
		if !strings.HasSuffix(strings.TrimRight(line, " \t"), `\`) {
			break
		}
		b.WriteByte('\n')
	}
	return b.String(), true
}

func lineAt(lines []string, start int) (string, bool) {
	if start < 1 || start > len(lines) {
		return "", false
	}
	return lines[start-1], true
}

func (d *LineContextDismiss) file(f kpreceipt.Finding) ([]string, bool) {
	if strings.TrimSpace(d.Root) == "" {
		return nil, false
	}
	key := f.Commit + "\x00" + f.Location.Path
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.cache == nil {
		d.cache = map[string]fileLines{}
	}
	if hit, ok := d.cache[key]; ok {
		return hit.lines, hit.err == nil
	}
	lines, err := readFindingFile(d.Root, f)
	d.cache[key] = fileLines{lines: lines, err: err}
	return lines, err == nil
}

func readFindingFile(root string, f kpreceipt.Finding) ([]string, error) {
	var data []byte
	var err error
	if f.Commit != "" {
		data, err = kpgit.ReadFileAtRef(root, f.Commit, f.Location.Path)
	} else {
		data, err = readWorktreeFile(root, f.Location.Path)
	}
	if err != nil {
		return nil, err
	}
	return splitLines(data), nil
}

func readWorktreeFile(root, rel string) ([]byte, error) {
	if err := kpreceipt.ValidateRepoRelativeLocationPath(rel); err != nil {
		return nil, err
	}
	absRoot, err := filepath.Abs(root)
	if err != nil {
		return nil, err
	}
	joined := filepath.Join(absRoot, filepath.FromSlash(rel))
	back, err := filepath.Rel(absRoot, joined)
	if err != nil || back == ".." || strings.HasPrefix(back, ".."+string(filepath.Separator)) {
		return nil, os.ErrNotExist
	}
	fh, err := os.Open(joined) //#nosec G304 -- joined is absRoot plus a path that passed ValidateRepoRelativeLocationPath; filepath.Rel rejected .. before this open
	if err != nil {
		return nil, err
	}
	defer fh.Close()
	data, err := io.ReadAll(io.LimitReader(fh, kpgit.MaxReadBytes+1))
	if err != nil {
		return nil, err
	}
	if len(data) > kpgit.MaxReadBytes {
		return nil, fmt.Errorf("kpcandidate: %s exceeds read cap", rel)
	}
	return data, nil
}

func splitLines(data []byte) []string {
	sc := bufio.NewScanner(strings.NewReader(string(data)))
	sc.Buffer(make([]byte, 0, 64*1024), kpgit.MaxReadBytes)
	var lines []string
	for sc.Scan() {
		lines = append(lines, sc.Text())
	}
	return lines
}
