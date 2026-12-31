package kpreview

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// D5.28-13 (docs/desenho/5.28.md): the run log of kp-review-phased (--log-dir) and its Go contract.

func readLogFixture(t *testing.T, name string) string {
	t.Helper()
	b, err := os.ReadFile(filepath.Join("testdata", name))
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func TestValidatePhasedRunLogFixtures(t *testing.T) {
	for _, name := range []string{"phased_run_log_full.jsonl", "phased_run_log_refused.jsonl", "phased_run_log_issue.jsonl"} {
		if err := ValidatePhasedRunLog(strings.NewReader(readLogFixture(t, name))); err != nil {
			t.Fatalf("%s recusado: %v", name, err)
		}
	}
}

// a log without the outcome line is a process that died before the end: still valid
func TestValidatePhasedRunLogWithoutOutcome(t *testing.T) {
	full := readLogFixture(t, "phased_run_log_full.jsonl")
	lines := strings.Split(strings.TrimRight(full, "\n"), "\n")
	cut := strings.Join(lines[:len(lines)-1], "\n") + "\n"
	if err := ValidatePhasedRunLog(strings.NewReader(cut)); err != nil {
		t.Fatalf("log sem outcome recusado: %v", err)
	}
}

func TestValidatePhasedRunLogRefusals(t *testing.T) {
	full := readLogFixture(t, "phased_run_log_full.jsonl")
	refused := readLogFixture(t, "phased_run_log_refused.jsonl")
	cases := []struct {
		name, base, old, new string
	}{
		{"campo desconhecido", full, `"pid":4242`, `"pid":4242,"extra":1`},
		{"v diferente de 1", full, `{"v":1,"ev":"start"`, `{"v":2,"ev":"start"`},
		{"ev desconhecido", full, `"ev":"tier0"`, `"ev":"outro"`},
		{"refused sem reason", refused, `"reason":"usage_error",`, ``},
		{"reason de recusa fora do enum", refused, `"reason":"usage_error"`, `"reason":"target_mismatch"`},
		{"arg fora da gramática", refused, `"arg":"unknown"`, `"arg":"ghp segredo"`},
		{"cmd com espaço", full, `"cmd":["kp-redact"]`, `"cmd":["kp-redact","um valor"]`},
		{"cmd com valor cru", full, `"cmd":["kp-redact"]`, `"cmd":["kp-redact","/tmp/x/prompt.txt"]`},
		{"result failed sem reason", full, `"result":"failed","reason":"exit_nonzero"`, `"result":"failed"`},
		{"tool com reason de modelo", full, `"reason":"exit_nonzero"`, `"reason":"usage_limit"`},
		{"ok com reason", full, `"ms":21,"result":"ok"`, `"ms":21,"result":"ok","reason":"format_error"`},
		{"skipped com reason de falha", full, `"result":"skipped","reason":"breaker_open"`, `"result":"skipped","reason":"usage_limit"`},
		{"invalid sem format_error", full, `"result":"invalid","reason":"format_error"`, `"result":"invalid","reason":"timeout"`},
		{"tier 0", full, `"tier":1,"profile":"p1","transport":"exec"`, `"tier":0,"profile":"p1","transport":"exec"`},
		{"transport fora do enum", full, `"transport":"acp","ms":21`, `"transport":"http","ms":21`},
		{"stage de tool fora do enum", full, `"stage":"stage2"`, `"stage":"stage3"`},
		{"tier0 com causa em escalated", full, `"state":"unlicensed","cause":"license_missing"`, `"state":"escalated","cause":"license_missing"`},
		{"tier0 sem causa em absent", full, `"state":"unlicensed","cause":"license_missing"`, `"state":"absent"`},
		{"causa de outro estado", full, `"state":"unlicensed","cause":"license_missing"`, `"state":"absent","cause":"license_missing"`},
		{"outcome com arg sem recusa", full, `"refused":false,"status"`, `"refused":false,"arg":"unknown","status"`},
		{"outcome refused com status", refused, `"arg":"unknown"`, `"arg":"unknown","status":"ok"`},
		{"status fora do enum", full, `"status":"partial"`, `"status":"outro"`},
		{"start não é a 1ª linha", refused, `{"v":1,"ev":"start","t_ms":0,"at":"2026-11-24T12:00:00Z","entry":"pr","pid":7}` + "\n", ``},
		{"linha que não é JSON", full, `{"v":1,"ev":"tier0"`, `{"v":1 "ev":"tier0"`},
		{"t_ms negativo", full, `"t_ms":3,`, `"t_ms":-3,`},
		{"entry fora do enum", full, `"entry":"pr"`, `"entry":"outra"`},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			bad := strings.Replace(tc.base, tc.old, tc.new, 1)
			if bad == tc.base {
				t.Fatalf("%s: a troca não casou", tc.name)
			}
			if err := ValidatePhasedRunLog(strings.NewReader(bad)); err == nil {
				t.Fatalf("%s: aceito", tc.name)
			}
		})
	}
	// a line after the outcome
	if err := ValidatePhasedRunLog(strings.NewReader(refused + refused[strings.Index(refused, "\n")+1:])); err == nil {
		t.Fatal("linha depois do outcome aceita")
	}
	// the log is ASCII: a raw UTF-8 byte is refused
	if err := ValidatePhasedRunLog(strings.NewReader(strings.Replace(full, `p\ud83d\ude00`, "p\U0001F600", 1))); err == nil {
		t.Fatal("byte não ASCII aceito")
	}
}

func TestD54522ValidateModelJobSlot(t *testing.T) {
	start := `{"v":1,"ev":"start","t_ms":0,"at":"2026-11-24T12:00:00Z","entry":"pr","pid":1}` + "\n"
	withJob := `{"v":1,"ev":"call","t_ms":1,"kind":"model","stage":"cand","tier":1,"profile":"p1","transport":"exec","ms":1,"result":"ok","job":1,"slot":2}` + "\n"
	plain := `{"v":1,"ev":"call","t_ms":1,"kind":"model","stage":"cand","tier":1,"profile":"p1","transport":"exec","ms":1,"result":"ok"}` + "\n"
	if err := ValidatePhasedRunLog(strings.NewReader(start + withJob)); err != nil {
		t.Fatalf("com job/slot: %v", err)
	}
	if err := ValidatePhasedRunLog(strings.NewReader(start + plain)); err != nil {
		t.Fatalf("sem job/slot: %v", err)
	}
	jobOnly := strings.Replace(withJob, `,"slot":2`, ``, 1)
	if err := ValidatePhasedRunLog(strings.NewReader(start + jobOnly)); err == nil {
		t.Fatal("job sem slot aceito")
	}
}

func logSchemaDefEnum(t *testing.T, def string) []string {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(repoSchemasDir(t), "kp-phased-run-log.v1.schema.json"))
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Defs map[string]struct {
			Enum []any `json:"enum"`
		} `json:"$defs"`
	}
	if err := json.Unmarshal(b, &doc); err != nil {
		t.Fatal(err)
	}
	d, ok := doc.Defs[def]
	if !ok || len(d.Enum) == 0 {
		t.Fatalf("esquema do log sem enum em $defs.%s", def)
	}
	return anyStrings(d.Enum)
}

// D5.28-13: the enums of the Go contract equal the schema's.
func TestPhasedRunLogEnumsSchemaParity(t *testing.T) {
	for _, c := range []struct {
		def  string
		vals []string
	}{
		{"ev", PhasedLogEvents()},
		{"kind", PhasedLogKinds()},
		{"entry", PhasedLogEntries()},
		{"tool_stage", PhasedLogToolStages()},
		{"tool_result", PhasedLogToolResults()},
		{"tool_reason", PhasedLogToolReasons()},
		{"transport", PhasedLogTransports()},
		{"model_result", PhasedLogModelResults()},
		{"model_failed_reason", PhasedLogModelFailedReasons()},
		{"model_skipped_reason", PhasedLogModelSkippedReasons()},
		{"refusal_reason", PhasedRefusalReasons()},
		{"tier0_state", enumStrings(AllPhasedTier0States())},
		{"tier0_cause", enumStrings(AllPhasedTier0Causes())},
	} {
		assertSameStrings(t, c.def, sortedCopy(logSchemaDefEnum(t, c.def)), append([]string(nil), c.vals...))
	}
}

func sortedCopy(s []string) []string {
	out := append([]string(nil), s...)
	for i := 1; i < len(out); i++ {
		for j := i; j > 0 && out[j] < out[j-1]; j-- {
			out[j], out[j-1] = out[j-1], out[j]
		}
	}
	return out
}
