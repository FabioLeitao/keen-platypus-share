package main

import (
	"context"
	"fmt"
	"os/exec"
	"path/filepath"
	"strings"
)

// kpToolSpec is one allowlisted basename the TUI may exec (#218).
// posixSep inserts "--" before the first positional. Only set it when the
// child parser treats "--" as end of options.
//
// Exceptions (posixSep false — passing "--" would break or be a no-op):
//   - kp-recon: argv[1] is the target, so "--" would become the target.
//   - kp-vuln-scan: "--" is "opção desconhecida" (leading "-" is a flag).
//   - kp-cve-lookup, kp-deep-test, kp-review-phased, kp-recon-export-audience,
//     kp-lynx-query: flag-only parsers; "--" is an unknown argument.
//   - kp-validate-phased (argv[1] is the target): a "--" would become that positional.
//   - kp-review-clj-tier0, kp-sage-triage: stdin-only; they do not define "--".
//   - zero: not under kpBinDir (KP_ZERO_ACP_BIN or PATH "zero"). "acp" is a
//     subcommand, not a KP positional.
type kpToolSpec struct {
	posixSep bool
	external bool
}

var kpToolAllowlist = map[string]kpToolSpec{
	"kp-code-review":           {posixSep: true},
	"kp-recon":                 {},
	"kp-vuln-scan":             {},
	"kp-cve-lookup":            {},
	"kp-deep-test":             {},
	"kp-review-phased":         {},
	"kp-validate-phased":       {},
	"kp-review-clj-tier0":      {},
	"kp-recon-export-audience": {},
	"kp-lynx-query":            {},
	"kp-sage-triage":           {},
	"zero":                     {external: true},
}

// resolveKpTool execs an allowlisted basename. See kpToolSpec for "--" (#218).
func resolveKpTool(name string, args ...string) (*exec.Cmd, error) {
	return resolveKpToolContext(context.Background(), name, args...)
}

func resolveKpToolContext(ctx context.Context, name string, args ...string) (*exec.Cmd, error) {
	if ctx == nil {
		ctx = context.Background()
	}
	if name == "" || name != filepath.Base(name) || strings.Contains(name, "..") {
		return nil, fmt.Errorf("kp tool %q must be an allowlisted basename", name)
	}
	spec, ok := kpToolAllowlist[name]
	if !ok {
		return nil, fmt.Errorf("kp tool %q is not allowlisted", name)
	}
	var bin string
	if spec.external {
		bin = kpZeroACPBin()
	} else {
		binDir, err := kpBinDir()
		if err != nil {
			return nil, err
		}
		bin = filepath.Join(binDir, name)
	}
	return exec.CommandContext(ctx, bin, kpToolArgv(spec, args)...), nil //#nosec G204 -- bin is a KP-resolved tool path; argv built by KP, not from untrusted input
}

// kpToolArgv inserts "--" before the first positional when the child accepts it.
func kpToolArgv(spec kpToolSpec, args []string) []string {
	if !spec.posixSep {
		return args
	}
	for i, a := range args {
		if a == "--" {
			return args
		}
		if strings.HasPrefix(a, "-") {
			continue
		}
		out := make([]string, 0, len(args)+1)
		out = append(out, args[:i]...)
		out = append(out, "--")
		out = append(out, args[i:]...)
		return out
	}
	return args
}
