// kp-base-receipt writes a minimal JSON run receipt for kp-review-phased --base (#233).
//
//	kp-base-receipt write --out PATH --repo ID --base-sha SHA --head-sha SHA
//	  --started RFC3339Z --finished RFC3339Z
//	  --instructions-root DIR --repo-dir DIR
//	  [--scope diff] [--egress local_only]
//	  --tool 'name|coverage|abs-path|version'   (repeatable; path/version empty when N/A)
package main

import (
	"fmt"
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"os"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	os.Exit(run(os.Args[1:]))
}

func run(args []string) int {
	if len(args) == 0 || args[0] != "write" {
		fmt.Fprintln(os.Stderr, "usage: kp-base-receipt write --out PATH --repo ID --base-sha SHA --head-sha SHA --started T --finished T --instructions-root DIR --repo-dir DIR [--scope diff] [--egress local_only] --tool 'name|coverage|path|version'")
		return 2
	}
	var (
		outPath, repo, baseSHA, headSHA, scope, started, finished, instrRoot, repoDir, egress, diffJSON string
		tools                                                                                           []baseToolOutcome
	)
	scope = "diff"
	egress = string(kpreceipt.EgressLocalOnly)
	for i := 1; i < len(args); i++ {
		a := args[i]
		if i+1 >= len(args) {
			fmt.Fprintf(os.Stderr, "kp-base-receipt: %s exige um valor\n", a)
			return 2
		}
		v := args[i+1]
		switch a {
		case "--out":
			outPath = v
		case "--repo":
			repo = v
		case "--base-sha":
			baseSHA = v
		case "--head-sha":
			headSHA = v
		case "--scope":
			scope = v
		case "--started":
			started = v
		case "--finished":
			finished = v
		case "--instructions-root":
			instrRoot = v
		case "--repo-dir":
			repoDir = v
		case "--egress":
			egress = v
		case "--diff-json":
			diffJSON = v
		case "--tool":
			t, err := parseToolSpec(v)
			if err != nil {
				fmt.Fprintf(os.Stderr, "kp-base-receipt: %v\n", err)
				return 2
			}
			tools = append(tools, t)
			i++
			continue
		default:
			fmt.Fprintf(os.Stderr, "kp-base-receipt: opção desconhecida: %s\n", a)
			return 2
		}
		i++
	}
	if outPath == "" || repo == "" || baseSHA == "" || headSHA == "" || started == "" || finished == "" || instrRoot == "" || repoDir == "" {
		fmt.Fprintln(os.Stderr, "kp-base-receipt: --out, --repo, --base-sha, --head-sha, --started, --finished, --instructions-root e --repo-dir são obrigatórios")
		return 2
	}
	if len(tools) == 0 {
		fmt.Fprintln(os.Stderr, "kp-base-receipt: pelo menos um --tool é obrigatório")
		return 2
	}
	digest, err := phasedBaseInstructionsDigest(instrRoot, repoDir, scope, egress)
	if err != nil {
		fmt.Fprintf(os.Stderr, "kp-base-receipt: %v\n", err)
		return 1
	}
	eg := kpreceipt.EgressState(egress)
	if !validEgress(eg) {
		fmt.Fprintf(os.Stderr, "kp-base-receipt: egress inválido: %q\n", egress)
		return 2
	}
	findings, files, lines, err := trustFindingsFromDiffJSON(diffJSON)
	if err != nil {
		fmt.Fprintf(os.Stderr, "kp-base-receipt: %v\n", err)
		return 1
	}
	if diffJSON != "" {
		tools = appendTrustConfigGuardTool(tools, files, lines)
	}
	receipt := buildBaseReceipt(baseReceiptInput{
		Repo:               repo,
		BaseSHA:            baseSHA,
		HeadSHA:            headSHA,
		Scope:              scope,
		InstructionsDigest: digest,
		StartedAt:          started,
		FinishedAt:         finished,
		Egress:             eg,
		Tools:              tools,
		Findings:           findings,
	})
	if err := writeBaseReceiptFile(outPath, receipt); err != nil {
		fmt.Fprintf(os.Stderr, "kp-base-receipt: %v\n", err)
		return 1
	}
	return 0
}

func parseToolSpec(spec string) (baseToolOutcome, error) {
	parts := strings.Split(spec, "|")
	if len(parts) < 2 {
		return baseToolOutcome{}, fmt.Errorf("--tool inválido (esperado name|coverage|path|version): %q", spec)
	}
	name := strings.TrimSpace(parts[0])
	cov := kpreceipt.CoverageState(strings.TrimSpace(parts[1]))
	path := ""
	version := ""
	if len(parts) > 2 {
		path = parts[2]
	}
	if len(parts) > 3 {
		version = parts[3]
	}
	if name == "" {
		return baseToolOutcome{}, fmt.Errorf("--tool: name vazio")
	}
	return baseToolOutcome{Name: name, Coverage: cov, Path: path, Version: version}, nil
}

func validEgress(s kpreceipt.EgressState) bool {
	for _, v := range kpreceipt.AllEgressStates {
		if s == v {
			return true
		}
	}
	return false
}
