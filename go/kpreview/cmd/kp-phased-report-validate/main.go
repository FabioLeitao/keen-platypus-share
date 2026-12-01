// Command kp-phased-report-validate checks a kp-review-phased --json-out report against the Go
// contract of go/kpreview (docs/desenho/5.4.md, "Ponto de entrada do validador"). It is a test
// entry point for the acceptance suites: it is not shipped in bin/ nor in the release.
//
// Exit 0 and "ok" on stdout when the report is valid; 1 with one line on stderr when it is not;
// 2 when the argument is missing or the file cannot be read. The error never quotes the report.
// With --log <file> it checks a run log of kp-review-phased --log-dir (docs/desenho/5.28.md) the same way.
package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreview"
)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	if len(args) >= 1 && args[0] == "--log" {
		return runLog(args[1:], stdout, stderr)
	}
	if len(args) != 1 || strings.TrimSpace(args[0]) == "" {
		_, _ = fmt.Fprintln(stderr, "uso: kp-phased-report-validate <relatório.json> | --log <log.jsonl>")
		return 2
	}
	b, err := os.ReadFile(args[0])
	if err != nil {
		_, _ = fmt.Fprintln(stderr, "kp-phased-report-validate: relatório ilegível")
		return 2
	}
	// a field the report writes and the Go contract does not declare is exactly the drift to catch
	dec := json.NewDecoder(bytes.NewReader(b))
	dec.DisallowUnknownFields()
	var r kpreview.PhasedReviewReport
	if err := dec.Decode(&r); err != nil {
		_, _ = fmt.Fprintln(stderr, "kp-phased-report-validate: inválido: "+oneLine(decodeErr(err)))
		return 1
	}
	if dec.More() {
		_, _ = fmt.Fprintln(stderr, "kp-phased-report-validate: inválido: conteúdo depois do objeto")
		return 1
	}
	if err := kpreview.ValidatePhasedReviewReport(&r); err != nil {
		_, _ = fmt.Fprintln(stderr, "kp-phased-report-validate: inválido: "+oneLine(err.Error()))
		return 1
	}
	_, _ = fmt.Fprintln(stdout, "ok")
	return 0
}

// runLog checks a run log of kp-review-phased --log-dir (docs/desenho/5.28.md, contract 2). The error names
// the line and the field, never the content.
func runLog(args []string, stdout, stderr io.Writer) int {
	if len(args) != 1 || strings.TrimSpace(args[0]) == "" {
		_, _ = fmt.Fprintln(stderr, "uso: kp-phased-report-validate --log <log.jsonl>")
		return 2
	}
	f, err := os.Open(args[0])
	if err != nil {
		_, _ = fmt.Fprintln(stderr, "kp-phased-report-validate: log ilegível")
		return 2
	}
	defer func() { _ = f.Close() }()
	if err := kpreview.ValidatePhasedRunLog(f); err != nil {
		_, _ = fmt.Fprintln(stderr, "kp-phased-report-validate: log inválido: "+oneLine(err.Error()))
		return 1
	}
	_, _ = fmt.Fprintln(stdout, "ok")
	return 0
}

// decodeErr names the problem without the report's values: json errors can quote them.
func decodeErr(err error) string {
	var syn *json.SyntaxError
	var typ *json.UnmarshalTypeError
	switch {
	case errors.As(err, &syn):
		return fmt.Sprintf("JSON malformado no byte %d", syn.Offset)
	case errors.As(err, &typ):
		return fmt.Sprintf("tipo errado em %s", typ.Field)
	case strings.HasPrefix(err.Error(), "json: unknown field "):
		return err.Error()
	default:
		return "JSON não decodificado"
	}
}

func oneLine(s string) string {
	return strings.Join(strings.Fields(s), " ")
}
