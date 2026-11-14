package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"strings"
	"time"

	kpbaseline "github.com/DataBoar/keen-platypus/go/kp-baseline"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func usage(w io.Writer) {
	fmt.Fprintln(w, "usage: kp-baseline validate <file>")
	fmt.Fprintln(w, "       kp-baseline classify --findings F [--baseline B] [--suppressions S] [--root DIR] [--trusted-ref REF] [--now RFC3339Z]")
	fmt.Fprintln(w, "       kp-baseline freeze --findings F --out B [--root DIR] [--trusted-ref REF] [--force]")
	fmt.Fprintln(w, "       Baseline/suppression files live in the target repo (default .kp/code-security/).")
	fmt.Fprintln(w, "       For review of untrusted changes, pass --trusted-ref (merge base) with --root; without it, files are read from the working tree.")
	fmt.Fprintln(w, "       Unrelated to phased PR CompareBaselineReport (issue #212).")
}

func run(args []string, stdout, stderr io.Writer) int {
	if len(args) == 0 {
		usage(stderr)
		return 2
	}
	if args[0] == "-h" || args[0] == "--help" {
		usage(stderr)
		return 0
	}
	switch args[0] {
	case "validate":
		return runValidate(args[1:], stdout, stderr)
	case "classify":
		return runClassify(args[1:], stdout, stderr)
	case "freeze":
		return runFreeze(args[1:], stdout, stderr)
	default:
		usage(stderr)
		return 2
	}
}

func runValidate(args []string, stdout, stderr io.Writer) int {
	var repoRoot, policyPath string
	var maxDays int
	positional := make([]string, 0, 1)
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "--root":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --root requires path")
				return 2
			}
			repoRoot = args[i]
		case "--policy":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --policy requires path")
				return 2
			}
			policyPath = args[i]
		case "--max-suppression-days":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --max-suppression-days requires integer")
				return 2
			}
			n, err := parseMaxSuppressionDaysFlag(args[i])
			if err != nil {
				fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
				return 2
			}
			maxDays = n
		default:
			positional = append(positional, args[i])
		}
	}
	if len(positional) != 1 {
		fmt.Fprintln(stderr, "usage: kp-baseline validate <file> [--root DIR] [--policy PATH] [--max-suppression-days N]")
		return 2
	}
	kind, data, err := readValidateFile(positional[0])
	if err != nil {
		fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
		return 1
	}
	switch kind {
	case "baseline":
		doc, err := kpbaseline.ParseBaseline(bytes.NewReader(data))
		if err != nil {
			return validateErr(stderr, err)
		}
		fmt.Fprintf(stdout, "valid baseline findings=%d\n", len(doc.Findings))
	case "suppressions":
		doc, err := kpbaseline.ParseSuppressions(bytes.NewReader(data))
		if err != nil {
			return validateErr(stderr, err)
		}
		capDays, err := resolveMaxSuppressionDays(repoRoot, policyPath, maxDays)
		if err != nil {
			fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
			return 1
		}
		if err := kpbaseline.AssertSuppressionsWritable(doc, capDays, kpbaseline.SystemClock{}); err != nil {
			fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
			return 1
		}
		fmt.Fprintf(stdout, "valid suppressions entries=%d\n", len(doc.Suppressions))
	default:
		fmt.Fprintf(stderr, "kp-baseline: unknown document kind\n")
		return 1
	}
	return 0
}

func readValidateFile(path string) (string, []byte, error) {
	b, err := os.ReadFile(path) //#nosec G304,G703 -- operator-supplied CLI path (--baseline/--policy/--out); not from untrusted input
	if err != nil {
		return "", nil, err
	}
	var peek map[string]json.RawMessage
	if err := json.Unmarshal(b, &peek); err != nil {
		return "", nil, fmt.Errorf("decode: %w", err)
	}
	if _, ok := peek["suppressions"]; ok {
		return "suppressions", b, nil
	}
	if _, ok := peek["findings"]; ok {
		return "baseline", b, nil
	}
	return "", nil, fmt.Errorf("expected baseline (findings) or suppressions document")
}

func validateErr(stderr io.Writer, err error) int {
	switch {
	case errors.Is(err, kpbaseline.ErrNewerMinor):
		fmt.Fprintf(stderr, "kp-baseline: newer_minor: %v\n", err)
		return 3
	case errors.Is(err, kpbaseline.ErrUnsupportedMajor):
		fmt.Fprintf(stderr, "kp-baseline: unsupported_major: %v\n", err)
		return 3
	default:
		fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
		return 1
	}
}

func runClassify(args []string, stdout, stderr io.Writer) int {
	var baselinePath, suppressionsPath, findingsPath, nowRaw, repoRoot, trustedRef, policyPath string
	var maxDays int
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "--policy":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --policy requires path")
				return 2
			}
			policyPath = args[i]
		case "--max-suppression-days":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --max-suppression-days requires integer")
				return 2
			}
			n, err := parseMaxSuppressionDaysFlag(args[i])
			if err != nil {
				fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
				return 2
			}
			maxDays = n
		case "--root":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --root requires path")
				return 2
			}
			repoRoot = args[i]
		case "--trusted-ref":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --trusted-ref requires ref")
				return 2
			}
			trustedRef = args[i]
		case "--baseline":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --baseline requires path")
				return 2
			}
			baselinePath = args[i]
		case "--suppressions":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --suppressions requires path")
				return 2
			}
			suppressionsPath = args[i]
		case "--findings":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --findings requires path")
				return 2
			}
			findingsPath = args[i]
		case "--now":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --now requires RFC3339 UTC timestamp")
				return 2
			}
			nowRaw = args[i]
		default:
			fmt.Fprintf(stderr, "kp-baseline: unknown argument %q\n", args[i])
			return 2
		}
	}
	if findingsPath == "" {
		fmt.Fprintln(stderr, "kp-baseline: --findings is required")
		return 2
	}
	if trustedRef != "" && strings.TrimSpace(repoRoot) == "" {
		fmt.Fprintln(stderr, "kp-baseline: --root is required with --trusted-ref")
		return 2
	}
	findings, err := loadFindings(findingsPath)
	if err != nil {
		fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
		return 1
	}
	baseline, err := loadBaselineSource(repoRoot, trustedRef, baselinePath)
	if err != nil {
		return validateErr(stderr, err)
	}
	suppressions, err := loadSuppressionsSource(repoRoot, trustedRef, suppressionsPath)
	if err != nil {
		return validateErr(stderr, err)
	}
	var clock kpbaseline.Clock = kpbaseline.SystemClock{}
	if nowRaw != "" {
		t, err := parseNowFlag(nowRaw)
		if err != nil {
			fmt.Fprintf(stderr, "kp-baseline: --now: %v\n", err)
			return 1
		}
		clock = kpbaseline.FixedClock{T: t}
	}
	capDays, err := resolveMaxSuppressionDays(repoRoot, policyPath, maxDays)
	if err != nil {
		fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
		return 1
	}
	result, err := kpbaseline.Classify(findings, baseline, suppressions, clock, kpbaseline.ClassifyConfig{MaxSuppressionDays: capDays})
	if err != nil {
		fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
		return 1
	}
	out := classifyJSON(result)
	enc := json.NewEncoder(stdout)
	enc.SetIndent("", "  ")
	if err := enc.Encode(out); err != nil {
		fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
		return 1
	}
	if out.BeyondHorizonCount > 0 {
		fmt.Fprintf(stderr, "kp-baseline: classify: beyond_horizon_suppression_count=%d\n", out.BeyondHorizonCount)
		return 1
	}
	return 0
}

func resolveMaxSuppressionDays(repoRoot, policyPath string, flagDays int) (int, error) {
	if flagDays > 0 {
		if flagDays < kpbaseline.MinMaxSuppressionDays || flagDays > kpbaseline.MaxMaxSuppressionDays {
			return 0, fmt.Errorf("max_suppression_days must be between %d and %d", kpbaseline.MinMaxSuppressionDays, kpbaseline.MaxMaxSuppressionDays)
		}
		return flagDays, nil
	}
	if policyPath != "" {
		data, err := os.ReadFile(policyPath) //#nosec G304,G703 -- operator-supplied CLI path (--baseline/--policy/--out); not from untrusted input
		if err != nil {
			return 0, err
		}
		p, err := kppolicy.Parse(data)
		if err != nil {
			return 0, err
		}
		return p.MaxSuppressionDays, nil
	}
	if strings.TrimSpace(repoRoot) != "" {
		p, err := kppolicy.Load(repoRoot)
		if err != nil {
			return 0, err
		}
		return p.MaxSuppressionDays, nil
	}
	return kpbaseline.DefaultMaxSuppressionDays, nil
}

func parseMaxSuppressionDaysFlag(raw string) (int, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return 0, fmt.Errorf("empty max_suppression_days")
	}
	var n int
	for _, ch := range raw {
		if ch < '0' || ch > '9' {
			return 0, fmt.Errorf("max_suppression_days must be a positive integer")
		}
		n = n*10 + int(ch-'0')
	}
	if n < kpbaseline.MinMaxSuppressionDays || n > kpbaseline.MaxMaxSuppressionDays {
		return 0, fmt.Errorf("max_suppression_days must be between %d and %d", kpbaseline.MinMaxSuppressionDays, kpbaseline.MaxMaxSuppressionDays)
	}
	return n, nil
}

func runFreeze(args []string, stdout, stderr io.Writer) int {
	var findingsPath, outPath, repoRoot, trustedRef string
	force := false
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "--root":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --root requires path")
				return 2
			}
			repoRoot = args[i]
		case "--trusted-ref":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --trusted-ref requires ref")
				return 2
			}
			trustedRef = args[i]
		case "--findings":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --findings requires path")
				return 2
			}
			findingsPath = args[i]
		case "--out":
			i++
			if i >= len(args) {
				fmt.Fprintln(stderr, "kp-baseline: --out requires path")
				return 2
			}
			outPath = args[i]
		case "--force":
			force = true
		default:
			fmt.Fprintf(stderr, "kp-baseline: unknown argument %q\n", args[i])
			return 2
		}
	}
	if findingsPath == "" || outPath == "" {
		fmt.Fprintln(stderr, "kp-baseline: freeze requires --findings and --out")
		return 2
	}
	if trustedRef != "" && strings.TrimSpace(repoRoot) == "" {
		fmt.Fprintln(stderr, "kp-baseline: --root is required with --trusted-ref")
		return 2
	}
	findings, err := loadFindings(findingsPath)
	if err != nil {
		fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
		return 1
	}
	var mergeFrom *kpbaseline.BaselineFile
	if trustedRef != "" {
		rel, err := kpbaseline.RepoRelPath(repoRoot, outPath)
		if err != nil {
			fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
			return 1
		}
		mergeFrom, err = kpbaseline.LoadBaselineAtRef(repoRoot, trustedRef, rel)
		if err != nil {
			return validateErr(stderr, err)
		}
	}
	doc, summary, err := kpbaseline.PlanFreeze(outPath, force, findings, kpbaseline.SystemClock{}.Now(), mergeFrom)
	if err != nil {
		if errors.Is(err, kpbaseline.ErrBaselineExists) {
			fmt.Fprintf(stderr, "kp-baseline: %v (use --force to merge)\n", err)
			return 1
		}
		fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
		return 1
	}
	raw, err := json.MarshalIndent(doc, "", "  ")
	if err != nil {
		fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
		return 1
	}
	raw = append(raw, '\n')
	if err := os.WriteFile(outPath, raw, 0o600); err != nil { //#nosec G703 -- operator-supplied CLI path (--baseline/--policy/--out); not from untrusted input
		fmt.Fprintf(stderr, "kp-baseline: %v\n", err)
		return 1
	}
	fmt.Fprintf(stderr, "kp-baseline: freeze: added=%d unchanged=%d total=%d\n", summary.Added, summary.Unchanged, summary.Total)
	fmt.Fprintf(stdout, "wrote %s\n", outPath)
	return 0
}

func loadFindings(path string) ([]kpreceipt.Finding, error) {
	f, err := os.Open(path) //#nosec G304,G703 -- operator-supplied CLI path (--baseline/--policy/--out); not from untrusted input
	if err != nil {
		return nil, err
	}
	defer f.Close()
	return kpbaseline.ParseFindingsJSON(f)
}

func loadBaseline(path string) (*kpbaseline.BaselineFile, error) {
	f, err := os.Open(path) //#nosec G304,G703 -- operator-supplied CLI path (--baseline/--policy/--out); not from untrusted input
	if err != nil {
		return nil, err
	}
	defer f.Close()
	return kpbaseline.ParseBaseline(f)
}

func loadSuppressions(path string) (*kpbaseline.SuppressionsFile, error) {
	f, err := os.Open(path) //#nosec G304,G703 -- operator-supplied CLI path (--baseline/--policy/--out); not from untrusted input
	if err != nil {
		return nil, err
	}
	defer f.Close()
	return kpbaseline.ParseSuppressions(f)
}

func loadBaselineSource(repoRoot, trustedRef, path string) (*kpbaseline.BaselineFile, error) {
	if strings.TrimSpace(trustedRef) == "" {
		if path == "" {
			return nil, nil
		}
		return loadBaseline(path)
	}
	rel, err := baselineRelPath(repoRoot, path)
	if err != nil {
		return nil, err
	}
	return kpbaseline.LoadBaselineAtRef(repoRoot, trustedRef, rel)
}

func loadSuppressionsSource(repoRoot, trustedRef, path string) (*kpbaseline.SuppressionsFile, error) {
	if strings.TrimSpace(trustedRef) == "" {
		if path == "" {
			return nil, nil
		}
		return loadSuppressions(path)
	}
	rel, err := suppressionsRelPath(repoRoot, path)
	if err != nil {
		return nil, err
	}
	return kpbaseline.LoadSuppressionsAtRef(repoRoot, trustedRef, rel)
}

func baselineRelPath(repoRoot, path string) (string, error) {
	if strings.TrimSpace(path) == "" {
		return kpbaseline.DefaultBaselineRelPath, nil
	}
	return kpbaseline.RepoRelPath(repoRoot, path)
}

func suppressionsRelPath(repoRoot, path string) (string, error) {
	if strings.TrimSpace(path) == "" {
		return kpbaseline.DefaultSuppressionsRelPath, nil
	}
	return kpbaseline.RepoRelPath(repoRoot, path)
}

func parseNowFlag(raw string) (time.Time, error) {
	return parseRFC3339FromCLI(raw)
}

// parseRFC3339FromCLI is a thin wrapper tested via classify --now.
func parseRFC3339FromCLI(raw string) (time.Time, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return time.Time{}, fmt.Errorf("empty timestamp")
	}
	if !strings.HasSuffix(raw, "Z") {
		return time.Time{}, fmt.Errorf("must be RFC3339 UTC with Z suffix")
	}
	t, err := time.Parse(time.RFC3339Nano, raw)
	if err != nil {
		t, err = time.Parse(time.RFC3339, raw)
	}
	if err != nil {
		return time.Time{}, fmt.Errorf("must be RFC3339 UTC with Z suffix")
	}
	return t.UTC(), nil
}
