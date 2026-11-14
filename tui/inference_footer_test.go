package main

import "testing"

func TestFormatInferenceFactsDeadFixture(t *testing.T) {
	raw := []byte(`{"backend":"fixture","endpoint":"http://127.0.0.1:1","reachable":false,"model":null,"num_ctx_loaded":null,"slots_total":null,"slots_busy":null,"queue_depth":null,"notes":"endpoint unreachable"}`)
	got, err := formatInferenceFacts(raw)
	if err != nil {
		t.Fatal(err)
	}
	want := "substrato reachable=false slots=null/null num_ctx=null"
	if got != want {
		t.Fatalf("got %q", got)
	}
}

func TestFormatInferenceFactsHealthEnvelope(t *testing.T) {
	raw := []byte(`{"ok":true,"inference":{"reachable":true,"slots_busy":1,"slots_total":4,"num_ctx_loaded":8192}}`)
	got, err := formatInferenceFacts(raw)
	if err != nil {
		t.Fatal(err)
	}
	want := "substrato reachable=true slots=1/4 num_ctx=8192"
	if got != want {
		t.Fatalf("got %q", got)
	}
}

func TestFormatInferenceFactsRejectsEmptyObject(t *testing.T) {
	if _, err := formatInferenceFacts([]byte(`{"ok":true}`)); err == nil {
		t.Fatal("expected error")
	}
}
