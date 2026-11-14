// kp-diff-prep is the deterministic front end of kp-review-phased --base (#233).
// It lists commit-range changes (base...HEAD), resolves SHAs and repo identity,
// and validates grounding without gh.
//
//	kp-diff-prep --root DIR --base REF [--repo OWNER/REPO] [--diff-only]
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
	OK           bool          `json:"ok"`
	Grounding    string        `json:"grounding"`
	RepoIdentity string        `json:"repo_identity"`
	BaseSHA      string        `json:"base_sha"`
	HeadSHA      string        `json:"head_sha"`
	ScanPaths    []string      `json:"scan_paths"`
	Changed      []row         `json:"changed_files"`
	Added        []addedRow    `json:"added_lines"`
	Isolated     []isolatedRow `json:"isolated_files,omitempty"`
	ErrorCode    string        `json:"error_code,omitempty"`
	ErrorDetail  string        `json:"error_detail,omitempty"`
}

type isolatedRow struct {
	Path   string `json:"path"`
	Reason string `json:"reason"`
}

type row struct {
	Status   string `json:"status"`
	Filename string `json:"filename"`
}

type addedRow struct {
	Path string `json:"path"`
	Line int    `json:"line"`
	Text string `json:"text"`
}

type options struct {
	root     string
	base     string
	repo     string
	diffOnly bool
}

func parseArgs(args []string) (options, error) {
	var o options
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "--root", "--base", "--repo":
			if i+1 >= len(args) {
				return o, fmt.Errorf("%s exige um valor", args[i])
			}
			switch args[i] {
			case "--root":
				o.root = args[i+1]
			case "--base":
				o.base = args[i+1]
			default:
				o.repo = args[i+1]
			}
			i++
		case "--diff-only":
			o.diffOnly = true
		default:
			return o, fmt.Errorf("opção desconhecida: %s", args[i])
		}
	}
	if o.root == "" || o.base == "" {
		return o, errors.New("--root e --base são obrigatórios")
	}
	return o, nil
}

func toOutput(p kpreview.BaseDiffPrep) output {
	out := output{
		OK:           p.OK,
		Grounding:    p.Grounding,
		RepoIdentity: p.RepoIdentity,
		BaseSHA:      p.BaseSHA,
		HeadSHA:      p.HeadSHA,
		ScanPaths:    p.ScanPaths,
		ErrorCode:    p.ErrorCode,
		ErrorDetail:  p.ErrorDetail,
	}
	if out.ScanPaths == nil {
		out.ScanPaths = []string{}
	}
	if out.Changed == nil {
		out.Changed = []row{}
	}
	if out.Added == nil {
		out.Added = []addedRow{}
	}
	for _, f := range p.ChangedFiles {
		out.Changed = append(out.Changed, row{Status: f.Status, Filename: f.Filename})
	}
	for _, line := range p.AddedLines {
		out.Added = append(out.Added, addedRow{Path: line.Path, Line: line.Line, Text: line.Text})
	}
	for _, f := range p.IsolatedFiles {
		out.Isolated = append(out.Isolated, isolatedRow{Path: f.Path, Reason: f.Reason})
	}
	return out
}

func run(args []string, stdout, stderr io.Writer) int {
	o, err := parseArgs(args)
	if err != nil {
		fmt.Fprintln(stderr, "kp-diff-prep:", err)
		return 2
	}
	prep := kpreview.PrepareBaseDiff(o.root, o.base, o.repo, o.diffOnly)
	if err := json.NewEncoder(stdout).Encode(toOutput(prep)); err != nil {
		fmt.Fprintln(stderr, "kp-diff-prep:", err)
		return 1
	}
	// Match kp-issue-prep: JSON on stdout even when ok=false; caller reads error_code.
	return 0
}

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}
