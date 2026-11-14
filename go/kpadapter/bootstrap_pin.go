package kpadapter

import (
	"fmt"
	"io"
	"regexp"
	"strconv"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// Pins copied from scripts/lib/kp-tool-bootstrap.sh. A test keeps the strings identical.
// kp_ensure_* returns when any binary is already on PATH, so an older install stays in use.
const (
	BootstrapPinSemgrep = "1.178.0"
	BootstrapPinZizmor  = "1.30.1"
)

var dottedVersionRE = regexp.MustCompile(`\d+(?:\.\d+)+`)

func bootstrapPin(name string) (string, bool) {
	switch name {
	case SemgrepToolName:
		return BootstrapPinSemgrep, true
	case ZizmorToolName:
		return BootstrapPinZizmor, true
	default:
		return "", false
	}
}

// noteBootstrapPin warns when a completed semgrep or zizmor is strictly older than the
// bootstrap pin. Coverage and the process exit stay unchanged. An unparseable version
// is reported on stderr only.
func noteBootstrapPin(warn io.Writer, record *kpreceipt.ToolRecord) {
	if record == nil || record.Coverage != kpreceipt.CoverageCompleted {
		return
	}
	pin, ok := bootstrapPin(record.Name)
	if !ok {
		return
	}
	if warn == nil {
		warn = io.Discard
	}
	cmp, parsed, err := compareDottedPrefix(record.Version, pin)
	if err != nil {
		fmt.Fprintf(warn, "kp-code-security: %s versao %q nao pode ser comparada com o pin %s\n", record.Name, record.Version, pin)
		return
	}
	if cmp >= 0 {
		return
	}
	msg := kpreceipt.SanitizeIdentifierField(fmt.Sprintf("%s %s esta abaixo do pin %s do bootstrap", record.Name, parsed, pin))
	fmt.Fprintf(warn, "kp-code-security: %s\n", msg)
	switch {
	case record.CoverageReason == "":
		record.CoverageReason = msg
	case strings.Contains(record.CoverageReason, msg):
		return
	default:
		joined := record.CoverageReason + "; " + msg
		if len(joined) <= kpreceipt.MaxLenCoverageReason {
			record.CoverageReason = joined
		}
	}
}

func compareDottedPrefix(got, pin string) (int, string, error) {
	gotMatch := dottedVersionRE.FindString(got)
	pinMatch := dottedVersionRE.FindString(pin)
	if gotMatch == "" || pinMatch == "" {
		return 0, "", fmt.Errorf("unparsed version")
	}
	a := splitDotted(gotMatch)
	b := splitDotted(pinMatch)
	if a == nil || b == nil {
		return 0, "", fmt.Errorf("unparsed version")
	}
	n := len(a)
	if len(b) > n {
		n = len(b)
	}
	for i := 0; i < n; i++ {
		av, bv := 0, 0
		if i < len(a) {
			av = a[i]
		}
		if i < len(b) {
			bv = b[i]
		}
		if av < bv {
			return -1, gotMatch, nil
		}
		if av > bv {
			return 1, gotMatch, nil
		}
	}
	return 0, gotMatch, nil
}

func splitDotted(raw string) []int {
	parts := strings.Split(raw, ".")
	out := make([]int, len(parts))
	for i, part := range parts {
		n, err := strconv.Atoi(part)
		if err != nil {
			return nil
		}
		out[i] = n
	}
	return out
}
