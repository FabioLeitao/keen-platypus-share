package main

import (
	"bufio"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func readEvents(t *testing.T, path string) []map[string]any {
	t.Helper()
	f, err := os.Open(path) //#nosec G304 -- test temp dir
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	var rows []map[string]any
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		var m map[string]any
		if err := json.Unmarshal(sc.Bytes(), &m); err != nil {
			t.Fatal(err)
		}
		rows = append(rows, m)
	}
	return rows
}

// D5.5-13: the session store lines have the envelope of the real zero; a failed call has no provider_usage.
func TestSessionEventsLikeZero(t *testing.T) {
	dir := t.TempDir()
	if err := appendSessionEvents(dir, "fake-1", 1, "Stage X PROMPT-MARKER", "vendor-a/m1", 100, 7, false); err != nil {
		t.Fatal(err)
	}
	if err := appendSessionEvents(dir, "fake-1", 3, "second", "vendor-b/m2", 100, 7, true); err != nil {
		t.Fatal(err)
	}
	rows := readEvents(t, filepath.Join(dir, "fake-1", "events.jsonl"))
	if len(rows) != 3 {
		t.Fatalf("linhas: %d", len(rows))
	}
	for _, r := range rows {
		for _, k := range []string{"id", "sessionId", "sequence", "type", "createdAt", "payload"} {
			if _, ok := r[k]; !ok {
				t.Fatalf("sem %s: %v", k, r)
			}
		}
	}
	if rows[0]["type"] != "message" || rows[0]["payload"].(map[string]any)["content"] != "Stage X PROMPT-MARKER" {
		t.Fatalf("message: %v", rows[0])
	}
	pu := rows[1]["payload"].(map[string]any)
	if rows[1]["type"] != "provider_usage" || pu["resolvedModel"] != "vendor-a/m1" || pu["promptTokens"] != 100.0 ||
		pu["completionTokens"] != 7.0 || pu["totalTokens"] != 107.0 {
		t.Fatalf("provider_usage: %v", rows[1])
	}
	if rows[2]["type"] != "message" {
		t.Fatalf("chamada que falhou não grava provider_usage: %v", rows[2])
	}
}

func TestResolvedModelRotation(t *testing.T) {
	l := "vendor-a/m1, vendor-b/m2"
	got := []string{resolvedModelAt(l, 1), resolvedModelAt(l, 2), resolvedModelAt(l, 3), resolvedModelAt("", 1)}
	want := []string{"vendor-a/m1", "vendor-b/m2", "vendor-a/m1", ""}
	if strings.Join(got, "|") != strings.Join(want, "|") {
		t.Fatalf("%v", got)
	}
}

// D5.5-21: the on-prompt executable runs without a shell, sees the session and the sequence, and a
// non-zero exit fails the prompt.
func TestOnPromptCmd(t *testing.T) {
	dir := t.TempDir()
	out := filepath.Join(dir, "seen")
	script := filepath.Join(dir, "cmd.sh")
	body := "#!/bin/sh\nprintf '%s %s' \"$FAKE_ACP_SESSION\" \"$FAKE_ACP_SEQ\" > \"" + out + "\"\n"
	if err := os.WriteFile(script, []byte(body), 0o700); err != nil { //#nosec G306 -- executable test helper
		t.Fatal(err)
	}
	if err := runOnPromptCmd(script, "fake-3", 5); err != nil {
		t.Fatal(err)
	}
	b, err := os.ReadFile(out) //#nosec G304 -- test temp dir
	if err != nil || string(b) != "fake-3 5" {
		t.Fatalf("visto: %q %v", b, err)
	}
	failing := filepath.Join(dir, "fail.sh")
	if err := os.WriteFile(failing, []byte("#!/bin/sh\nexit 4\n"), 0o700); err != nil { //#nosec G306 -- executable test helper
		t.Fatal(err)
	}
	if err := runOnPromptCmd(failing, "fake-3", 6); err == nil {
		t.Fatal("saída 4 tinha de falhar o prompt")
	}
	if err := runOnPromptCmd("", "fake-3", 7); err != nil {
		t.Fatal(err)
	}
}

// D5.5-23: the fake offers the "auto" model, besides m-a and m-b.
func TestModelOptionsOfferAuto(t *testing.T) {
	var vals []string
	for _, o := range modelOptions() {
		vals = append(vals, string(o.Value))
	}
	if strings.Join(vals, ",") != "m-a,m-b,auto" {
		t.Fatalf("%v", vals)
	}
}

// D5.6-10: with FAKE_ACP_VERDICT_REQUIRES, a verdict prompt without the text is UNVERIFIABLE.
func TestVerdictRequiresText(t *testing.T) {
	t.Setenv("FAKE_ACP_VERDICT", "VERDICT|CONFIRMED|py/db.py:19|line 19")
	t.Setenv("FAKE_ACP_VERDICT_REQUIRES", "LIKE '%{name}%'")
	if got := stageAnswer("Stage VALIDATE py/db.py:19 sem código"); got != "VERDICT|UNVERIFIABLE||no code in prompt" {
		t.Fatalf("sem o texto: %q", got)
	}
	if got := stageAnswer("Stage REFUTE 19| q = f\"... LIKE '%{name}%'\""); got != "VERDICT|CONFIRMED|py/db.py:19|line 19" {
		t.Fatalf("com o texto: %q", got)
	}
	t.Setenv("FAKE_ACP_VERDICT_REQUIRES", "")
	if got := stageAnswer("Stage VALIDATE sem código"); got != "VERDICT|CONFIRMED|py/db.py:19|line 19" {
		t.Fatalf("sem a variável, o de hoje: %q", got)
	}
}
