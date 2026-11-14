// kp-issue-prep is the deterministic front end of kp-issue-triage. The issue text is
// UNTRUSTED input, so everything that parses it stays in Go (RE2, no backtracking) and
// everything that confines a path to the checkout goes through kpreview's confinement:
//
//	kp-issue-prep --root DIR --repo OWNER/REPO [--scan-path P] [--diff-only]   < issue body
//
// It prints one JSON object: the repo-relative paths the issue cites that resolve inside
// the checkout, the ones it rejected, and the grounding verdict (checkout identity and
// that every cited path exists). The LLM part runs elsewhere, through the harness.
package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"io"
	"os"

	"github.com/DataBoar/keen-platypus/go/kpreview"
)

type output struct {
	OK          bool     `json:"ok"`
	Grounding   string   `json:"grounding"`
	ScanPaths   []string `json:"scan_paths"`
	Rejected    []string `json:"rejected"`
	TargetPath  string   `json:"target_path"`
	ErrorCode   string   `json:"error_code,omitempty"`
	ErrorDetail string   `json:"error_detail,omitempty"`
}

type options struct {
	root     string
	repo     string
	scanPath string
	diffOnly bool
}

func parseArgs(args []string) (options, error) {
	var o options
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "--root", "--repo", "--scan-path":
			if i+1 >= len(args) {
				return o, fmt.Errorf("%s exige um valor", args[i])
			}
			switch args[i] {
			case "--root":
				o.root = args[i+1]
			case "--repo":
				o.repo = args[i+1]
			default:
				o.scanPath = args[i+1]
			}
			i++
		case "--diff-only":
			o.diffOnly = true
		default:
			return o, fmt.Errorf("opção desconhecida: %s", args[i])
		}
	}
	if o.root == "" || o.repo == "" {
		return o, errors.New("--root e --repo são obrigatórios")
	}
	return o, nil
}

func prepare(o options, body string) output {
	reviewRoot := kpreview.ResolveReviewRoot(o.root)
	var raw []string
	if o.scanPath != "" {
		raw = []string{o.scanPath}
	} else {
		raw = kpreview.ExtractPathsFromIssueBodyUnder(body, reviewRoot)
	}
	scan := kpreview.FilterScanPathsUnderRoot(reviewRoot, raw)
	kept := map[string]bool{}
	for _, p := range scan {
		kept[p] = true
	}
	out := output{OK: true, Grounding: kpreview.GroundingFull, ScanPaths: scan, Rejected: []string{}}
	if out.ScanPaths == nil {
		out.ScanPaths = []string{}
	}
	for _, p := range raw {
		if !kept[p] {
			out.Rejected = append(out.Rejected, p)
		}
	}
	out.TargetPath = kpreview.JoinTargetPaths(scan)
	if o.diffOnly {
		out.Grounding = kpreview.GroundingDiffOnly
		return out
	}
	if err := kpreview.ValidateIssueReviewGrounding(o.root, o.repo, scan); err != nil {
		out.OK = false
		var ge *kpreview.GroundingError
		if errors.As(err, &ge) {
			out.ErrorCode, out.ErrorDetail = ge.Code, ge.Detail
		} else {
			out.ErrorCode, out.ErrorDetail = kpreview.GroundingCodeCheckoutMissing, err.Error()
		}
	}
	return out
}

func run(args []string, in io.Reader, stdout, stderr io.Writer) int {
	o, err := parseArgs(args)
	if err != nil {
		fmt.Fprintln(stderr, "kp-issue-prep:", err)
		return 2
	}
	body, err := io.ReadAll(io.LimitReader(in, 4<<20))
	if err != nil {
		fmt.Fprintln(stderr, "kp-issue-prep: leitura do corpo da issue:", err)
		return 2
	}
	if err := json.NewEncoder(stdout).Encode(prepare(o, string(body))); err != nil {
		fmt.Fprintln(stderr, "kp-issue-prep:", err)
		return 1
	}
	return 0
}

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	os.Exit(run(os.Args[1:], os.Stdin, os.Stdout, os.Stderr))
}
