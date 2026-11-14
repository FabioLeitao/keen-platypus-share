package kpreceipt

import (
	"reflect"
	"strings"
	"testing"
)

func TestCheckPlainText_identifierRejectsControlsAndBidi(t *testing.T) {
	bad := []string{
		"ok\x00bad",
		"ok\nbad",
		"ok\rbad",
		"ok\x1b[31m",
		"ok\x7fbad",
		"ok\u0080bad",
		"ok\u202ebad",
		"ok\u2066bad",
		"ok\u2028bad",
		"ok\u2029bad",
		"ok\u200ebad",
	}
	for _, s := range bad {
		if err := checkPlainText("field", s, false); err == nil {
			t.Fatalf("expected reject %q", s)
		}
	}
}

func TestCheckPlainText_freeTextAllowsNewlineTab(t *testing.T) {
	if err := checkPlainText("field", "line1\nline2\ttab", true); err != nil {
		t.Fatal(err)
	}
	if err := checkPlainText("field", "has\x00nul", true); err == nil {
		t.Fatal("expected reject NUL in free text")
	}
}

func TestCheckPlainText_acceptsLegitimateUnicodeInFreeText(t *testing.T) {
	ok := []string{
		"ação-regra",
		"中文路径",
		"severity-high 🔒",
	}
	for _, s := range ok {
		if err := checkPlainText("field", s, true); err != nil {
			t.Fatalf("%q: %v", s, err)
		}
	}
}

func TestReceiptStringFields_allClassified(t *testing.T) {
	types := []reflect.Type{
		reflect.TypeOf(RunReceipt{}),
		reflect.TypeOf(Timings{}),
		reflect.TypeOf(ToolRecord{}),
		reflect.TypeOf(HarnessRecord{}),
		reflect.TypeOf(EgressRecord{}),
		reflect.TypeOf(ModelRecord{}),
		reflect.TypeOf(ClaimsDropped{}),
		reflect.TypeOf(Location{}),
		reflect.TypeOf(Finding{}),
		reflect.TypeOf(Confirmation{}),
	}
	seen := make(map[string]struct{})
	for _, typ := range types {
		for key := range stringFieldsOfType(typ) {
			seen[key] = struct{}{}
			if _, ok := receiptStringFieldClasses[key]; !ok {
				t.Fatalf("unclassified string field %s", key)
			}
		}
	}
	for key := range receiptStringFieldClasses {
		if _, ok := seen[key]; !ok {
			t.Fatalf("stale classification %s (no such string field)", key)
		}
	}
}

func stringFieldsOfType(t reflect.Type) map[string]struct{} {
	out := make(map[string]struct{})
	if t.Kind() == reflect.Ptr {
		t = t.Elem()
	}
	for i := 0; i < t.NumField(); i++ {
		f := t.Field(i)
		if f.Type.Kind() == reflect.String {
			out[t.Name()+"."+f.Name] = struct{}{}
		}
	}
	return out
}

func TestParseRunReceipt_rejectsBidiInRuleID(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	mut := strings.Replace(string(raw), `"rule_id": "python.lang.security.audit.insecure-hash-algorithm"`, `"rule_id": "python.lang.security.audit.insecure-hash-algorithm\u202e"`, 1)
	_, err := ParseRunReceipt(strings.NewReader(mut))
	if err == nil {
		t.Fatal("expected text hygiene rejection")
	}
}
