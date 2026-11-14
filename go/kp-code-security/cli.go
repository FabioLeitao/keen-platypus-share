package kpcodesecurity

import (
	"context"
	"fmt"
	"io"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// RunCLI is the kp-code-security entrypoint (subcommands run, report).
func RunCLI(args []string, stdout, stderr io.Writer) int {
	if len(args) == 0 {
		usage(stderr)
		return ExitUsage
	}
	if args[0] == "-h" || args[0] == "--help" {
		usage(stderr)
		return ExitOK
	}
	switch args[0] {
	case "run":
		return runRun(args[1:], stderr)
	case "report":
		return runReport(args[1:], stderr)
	default:
		usage(stderr)
		return ExitUsage
	}
}

func usage(w io.Writer) {
	fmt.Fprintln(w, "usage: kp-code-security run --root R --out DIR [--base REF] [--surface pre-pr|periodic] [--history-dir DIR] [--offline-bundle DIR] [--notify webhook|signal] [--budget-seconds N] [--max-parallel N] [--include-ignored] [--validate-candidates] [--dev-trust-working-tree-manifest]")
	fmt.Fprintln(w, "       kp-code-security report --receipt F [--out DIR]")
	fmt.Fprintln(w, "       Pre-PR code-security: inventory, adapters, receipt, Markdown, and SARIF (#236).")
}

func runRun(args []string, stderr io.Writer) int {
	root, out, base, historyDir, offlineBundle, surface, notify, devWT, validateCandidates, includeIgnored, budgetSeconds, maxParallel, err := parseRootOutBase(args)
	if err != nil {
		fmt.Fprintf(stderr, "kp-code-security: %v\n", err)
		return ExitUsage
	}
	res, err := Run(context.Background(), RunOptions{
		Root:                        root,
		OutDir:                      out,
		BaseRef:                     base,
		Surface:                     surface,
		HistoryDir:                  historyDir,
		OfflineBundle:               offlineBundle,
		DevTrustWorkingTreeManifest: devWT,
		ValidateCandidates:          validateCandidates,
		IncludeIgnored:              includeIgnored,
		BudgetSeconds:               budgetSeconds,
		MaxParallel:                 maxParallel,
		Warn:                        stderr,
	})
	if err != nil {
		fmt.Fprintf(stderr, "kp-code-security: %v\n", err)
		return ExitFindings
	}
	fmt.Fprintf(stderr, "kp-code-security: %s\n", res.ScanScope.SummaryLine())
	if res.Receipt != nil && res.Receipt.InventoryTruncation != nil {
		fmt.Fprintf(stderr, "kp-code-security: inventory truncated (%s)\n", res.Receipt.InventoryTruncation.Summary())
	}
	exit := ExitCode(res.Receipt, res.Policy)
	if exit == ExitNotConfigured {
		fmt.Fprintf(stderr, "kp-code-security: %s\n", notConfiguredGuidance)
	}
	if notify != "" {
		if err := recordDelivery(out, notify, res.Receipt, nil); err != nil {
			fmt.Fprintf(stderr, "kp-code-security: delivery: %v\n", err)
		}
	}
	return exit
}

func runReport(args []string, stderr io.Writer) int {
	receiptPath, out, err := parseReceiptOut(args)
	if err != nil {
		fmt.Fprintf(stderr, "kp-code-security: %v\n", err)
		return ExitUsage
	}
	code, err := ReportReceipt(receiptPath, out)
	if err != nil {
		fmt.Fprintf(stderr, "%v\n", err)
	}
	return code
}

func parseRootOutBase(args []string) (root, out, base, historyDir, offlineBundle string, surface kpreceipt.RunSurface, notify NotifyMode, devWT, validateCandidates, includeIgnored bool, budgetSeconds, maxParallel int, err error) {
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "--include-ignored":
			includeIgnored = true
		case "--validate-candidates":
			validateCandidates = true
		case "--dev-trust-working-tree-manifest":
			devWT = true
		case "--budget-seconds":
			i++
			if i >= len(args) {
				return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, fmt.Errorf("--budget-seconds requires a value")
			}
			budgetSeconds, err = parseNonNegativeInt(args[i], "--budget-seconds")
			if err != nil {
				return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, err
			}
		case "--max-parallel":
			i++
			if i >= len(args) {
				return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, fmt.Errorf("--max-parallel requires a value")
			}
			maxParallel, err = parseNonNegativeInt(args[i], "--max-parallel")
			if err != nil {
				return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, err
			}
		case "--surface":
			i++
			if i >= len(args) {
				return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, fmt.Errorf("--surface requires a value")
			}
			surface, err = kpreceipt.ParseRunSurfaceFlag(args[i])
			if err != nil {
				return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, err
			}
		case "--history-dir":
			i++
			if i >= len(args) {
				return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, fmt.Errorf("--history-dir requires a value")
			}
			historyDir = args[i]
		case "--offline-bundle":
			i++
			if i >= len(args) {
				return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, fmt.Errorf("--offline-bundle requires a value")
			}
			offlineBundle = args[i]
		case "--notify":
			i++
			if i >= len(args) {
				return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, fmt.Errorf("--notify requires a value")
			}
			notify, err = parseNotifyMode(args[i])
			if err != nil {
				return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, err
			}
		case "--root":
			i++
			if i >= len(args) {
				return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, fmt.Errorf("--root requires a value")
			}
			root = args[i]
		case "--out":
			i++
			if i >= len(args) {
				return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, fmt.Errorf("--out requires a value")
			}
			out = args[i]
		case "--base":
			i++
			if i >= len(args) {
				return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, fmt.Errorf("--base requires a value")
			}
			base = args[i]
		default:
			return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, fmt.Errorf("unknown flag %q", args[i])
		}
	}
	if root == "" || out == "" {
		return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, fmt.Errorf("--root and --out are required")
	}
	if err := validateRunSurfaceFlags(surface, strings.TrimSpace(base)); err != nil {
		return "", "", "", historyDir, offlineBundle, surface, notify, false, false, false, 0, 0, err
	}
	return root, out, base, historyDir, offlineBundle, surface, notify, devWT, validateCandidates, includeIgnored, budgetSeconds, maxParallel, nil
}

func parseNonNegativeInt(raw, flag string) (int, error) {
	var n int
	_, err := fmt.Sscanf(raw, "%d", &n)
	if err != nil || n < 0 {
		return 0, fmt.Errorf("%s requires a non-negative integer", flag)
	}
	return n, nil
}

func parseReceiptOut(args []string) (receipt, out string, err error) {
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "--receipt":
			i++
			if i >= len(args) {
				return "", "", fmt.Errorf("--receipt requires a value")
			}
			receipt = args[i]
		case "--out":
			i++
			if i >= len(args) {
				return "", "", fmt.Errorf("--out requires a value")
			}
			out = args[i]
		default:
			return "", "", fmt.Errorf("unknown flag %q", args[i])
		}
	}
	if strings.TrimSpace(receipt) == "" {
		return "", "", fmt.Errorf("--receipt is required")
	}
	return receipt, out, nil
}
