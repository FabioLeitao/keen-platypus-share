package kpreview

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

// keen-platypus#553: budget.top_call is optional, closed and never carries a file name.
func TestValidatePhasedReportTopCall(t *testing.T) {
	top := func(extra map[string]any) func(doc map[string]any) {
		return func(doc map[string]any) {
			tc := map[string]any{"profile": "cloud-a", "stage": "candidates", "call": 2, "calls": 3, "secs": 643,
				"outcome": "budget_exhausted"}
			for k, v := range extra {
				tc[k] = v
			}
			doc["budget"].(map[string]any)["top_call"] = tc
		}
	}
	for name, extra := range map[string]map[string]any{
		"budget_exhausted": nil,
		"ok":               {"outcome": "ok"},
		"sonda":            {"stage": "probe", "call": 1, "outcome": "timeout"},
	} {
		if err := phasedEdited(t, top(extra)); err != nil {
			t.Errorf("%s recusado: %v", name, err)
		}
	}
	for name, extra := range map[string]map[string]any{
		"call 0":               {"call": 0},
		"call acima de calls":  {"call": 4},
		"secs negativo":        {"secs": -1},
		"profile vazio":        {"profile": " "},
		"stage com caminho":    {"stage": "src/a.py"},
		"stage vazio":          {"stage": ""},
		"outcome fora do enum": {"outcome": "outro"},
		"campo com o alvo":     {"target": "src/a.py"},
	} {
		if err := phasedEdited(t, top(extra)); err == nil {
			t.Errorf("%s: aceito", name)
		}
	}
}

// The schema has the same fields and the same outcomes as the Go contract.
func TestPhasedTopCallSchemaParity(t *testing.T) {
	_, file, _, _ := runtime.Caller(0)
	b, err := os.ReadFile(filepath.Join(filepath.Dir(file), "..", "..", "schemas", "kp-phased-review-report.v1.schema.json"))
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Defs map[string]struct {
			Additional *bool    `json:"additionalProperties"`
			Required   []string `json:"required"`
			Properties map[string]struct {
				Enum []string `json:"enum"`
			} `json:"properties"`
		} `json:"$defs"`
	}
	if err := json.Unmarshal(b, &doc); err != nil {
		t.Fatal(err)
	}
	if _, ok := doc.Defs["budget"].Properties["top_call"]; !ok {
		t.Fatal("schema sem $defs.budget.top_call")
	}
	def := doc.Defs["top_call"]
	if def.Additional == nil || *def.Additional || len(def.Properties) != 6 || len(def.Required) != 6 {
		t.Fatalf("$defs.top_call: seis campos obrigatórios e nenhum outro: %+v", def)
	}
	got := map[string]bool{}
	for _, v := range def.Properties["outcome"].Enum {
		got[v] = true
	}
	if len(got) != len(AllPhasedFailureClasses())+1 || !got["ok"] {
		t.Fatalf("outcome no schema: %v", got)
	}
	for _, c := range AllPhasedFailureClasses() {
		if !got[string(c)] {
			t.Errorf("schema sem o outcome %s", c)
		}
	}
}
