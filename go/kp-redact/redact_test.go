package main

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func fixture(t *testing.T, name string) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("runtime.Caller")
	}
	p := filepath.Join(filepath.Dir(file), "..", "..", "tests", "fixtures", "redact", name)
	b, err := os.ReadFile(p)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func redactString(in string) string {
	var buf bytes.Buffer
	if err := redactStream(strings.NewReader(in), &buf); err != nil {
		panic(err)
	}
	return buf.String()
}

func TestAuthHeader(t *testing.T) {
	in := fixture(t, "auth_header.in")
	out := redactString(in)
	if !strings.Contains(out, "[REDACTED:auth]") {
		t.Fatalf("missing auth marker:\n%s", out)
	}
	if strings.Contains(out, "super-secret-bearer-value") {
		t.Fatalf("secret leaked:\n%s", out)
	}
}

func TestCookieHeaderAndFlags(t *testing.T) {
	in := fixture(t, "cookie_header.in")
	out := redactString(in)
	if !strings.Contains(out, "sess=[REDACTED:cookie]") {
		t.Fatalf("sess not redacted:\n%s", out)
	}
	if !strings.Contains(out, "HttpOnly") || !strings.Contains(out, "Secure") {
		t.Fatalf("bare flags must stay:\n%s", out)
	}
	if !strings.Contains(out, "Path=[REDACTED:cookie]") {
		t.Fatalf("Path= value must redact:\n%s", out)
	}
	if strings.Contains(out, "abc123session") || strings.Contains(out, "/admin") {
		t.Fatalf("cookie values leaked:\n%s", out)
	}
}

func TestBearerAndBasic(t *testing.T) {
	in := fixture(t, "bearer_basic.in")
	out := redactString(in)
	if strings.Count(out, "Bearer [REDACTED:auth]") != 1 {
		t.Fatalf("bearer:\n%s", out)
	}
	if strings.Count(out, "Basic [REDACTED:auth]") != 1 {
		t.Fatalf("basic:\n%s", out)
	}
	if strings.Contains(out, "eyJhbGciOiJIUzI1NiJ9") || strings.Contains(out, "dXNlcjpwYXNz") {
		t.Fatalf("token leaked:\n%s", out)
	}
}

func TestKVSecret(t *testing.T) {
	in := fixture(t, "json_quoted_password.in")
	out := redactString(in)
	if !strings.Contains(out, "[REDACTED:secret]") {
		t.Fatalf("missing secret marker:\n%s", out)
	}
	if strings.Contains(out, "super_secret_value_12345") {
		t.Fatalf("password leaked:\n%s", out)
	}
}

func TestKnownPrefixes(t *testing.T) {
	in := fixture(t, "known_prefix.in")
	out := redactString(in)
	if strings.Count(out, "[REDACTED:token]") < 3 {
		t.Fatalf("expected several token markers:\n%s", out)
	}
	for _, leak := range []string{
		"AKIAIOSFODNN7EXAMPLE",
		"ghp_abcdefghijklmnopqrst",
		"sk_live_abc123def4567890123456789012",
	} {
		if strings.Contains(out, leak) {
			t.Fatalf("prefix leaked %q:\n%s", leak, out)
		}
	}
}

func TestNiktoEcho(t *testing.T) {
	in := fixture(t, "nikto_header_echo.in")
	out := redactString(in)
	if !strings.Contains(out, "[REDACTED:nikto-echo]") {
		t.Fatalf("missing nikto marker:\n%s", out)
	}
	if strings.Contains(out, "mysecretapikeyvalue12345") {
		t.Fatalf("nikto value leaked:\n%s", out)
	}
	if !strings.Contains(out, "x-api-key") {
		t.Fatalf("header name is the finding, must remain:\n%s", out)
	}
}

func TestPEMKeyBlock(t *testing.T) {
	in := fixture(t, "pem_block.in")
	out := redactString(in)
	if strings.Count(out, "[REDACTED:key-block]") != 1 {
		t.Fatalf("want one key-block line:\n%s", out)
	}
	if strings.Contains(out, "BEGIN") || strings.Contains(out, "END") || strings.Contains(out, "MIIE") {
		t.Fatalf("PEM material leaked:\n%s", out)
	}
	if !strings.Contains(out, "after key") {
		t.Fatalf("lines after END must pass through:\n%s", out)
	}
}

func TestCleanPassthrough(t *testing.T) {
	in := strings.TrimSuffix(fixture(t, "clean_passthrough.in"), "\n")
	out := strings.TrimSuffix(redactString(in+"\n"), "\n")
	if out != in {
		t.Fatalf("clean content changed:\n got %q\nwant %q", out, in)
	}
}

func TestBrokenPipeIsSuccess(t *testing.T) {
	pr, pw, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	payload := strings.Repeat("visible line without secrets\n", 50_000)
	errCh := make(chan error, 1)
	go func() {
		errCh <- redactStream(strings.NewReader(payload), pw)
		_ = pw.Close()
	}()
	buf := make([]byte, 16)
	if _, rerr := pr.Read(buf); rerr != nil {
		t.Fatal(rerr)
	}
	if cerr := pr.Close(); cerr != nil {
		t.Fatal(cerr)
	}
	werr := <-errCh
	if werr != nil && !isBrokenPipe(werr) {
		t.Fatalf("closed pipe must not be a hard error: %v", werr)
	}
	if code := run(strings.NewReader(payload), brokenOnce{}, os.Stderr); code != 0 {
		t.Fatalf("run() exit %d, want 0 on broken pipe", code)
	}
}

type brokenOnce struct{}

func (brokenOnce) Write([]byte) (int, error) {
	return 0, &os.PathError{Op: "write", Path: "stdout", Err: errBrokenPipeForTest()}
}

// The redaction of what goes to an external model replaces only the secret value: quotes, commas,
// brackets and the rest of the line stay, so the redacted code keeps its syntax. Before, the key's
// closing quote, the value's quotes and the trailing comma went with the value, and a model read the
// result as an unterminated string (a false CRITICAL on data-boar#2436, tests/...:143).
func TestKVSecretKeepsSyntax(t *testing.T) {
	cases := []struct{ name, in, want string }{
		{"json/dict, the field of the false positive",
			`        "password": "secret",`, `        "password": "[REDACTED:secret]",`},
		{"python dict, single quotes",
			`cfg = {'password': 'hunter2', 'host': 'h'}`, `cfg = {'password': '[REDACTED:secret]', 'host': 'h'}`},
		{"python kwarg, quoted", `connect(password="hunter2", host="h")`,
			`connect(password="[REDACTED:secret]", host="h")`},
		{"key=value, unquoted inside a call", `connect(password=s3cr3t, host="h")`,
			`connect(password=[REDACTED:secret], host="h")`},
		{"key=value, trailing semicolon", `password=abc;`, `password=[REDACTED:secret];`},
		{"key=value, balanced brackets stay in the value", `password = os.environ["X"]`,
			`password = [REDACTED:secret]`},
		{"yaml, unquoted", `  password: hunter2`, `  password: [REDACTED:secret]`},
		{"yaml, quoted with spaces and a comment", `  password: "hunter 2"  # c`,
			`  password: "[REDACTED:secret]"  # c`},
		{"hash arrow", `  'password' => 'x1',`, `  'password' => '[REDACTED:secret]',`},
		{"comparison", `if password == "x1":`, `if password == "[REDACTED:secret]":`},
		{"escaped quote inside the value", `"password": "a\"b c",`, `"password": "[REDACTED:secret]",`},
		{"two secrets on one line", `{"token": "t1", "user": "u", "api_key": "k1"}`,
			`{"token": "[REDACTED:secret]", "user": "u", "api_key": "[REDACTED:secret]"}`},
		{"authorization header", `Authorization: Bearer abc.def`, `Authorization: [REDACTED:auth]`},
		{"authorization inside a dict", `headers = {"Authorization": "Bearer abc.def"}`,
			`headers = {"Authorization": "Bearer [REDACTED:auth]"}`},
	}
	for _, c := range cases {
		got := strings.TrimSuffix(redactString(c.in+"\n"), "\n")
		if got != c.want {
			t.Errorf("%s:\n  in   %s\n  got  %s\n  want %s", c.name, c.in, got, c.want)
		}
	}
}

// The repro of the false positive, as three lines of a Python dict: only the value changes.
func TestKVSecretDictBlockRepro(t *testing.T) {
	in := "        \"user\": \"reader\",\n        \"password\": \"secret\",\n    }\n"
	want := "        \"user\": \"reader\",\n        \"password\": \"[REDACTED:secret]\",\n    }\n"
	if got := redactString(in); got != want {
		t.Fatalf("got\n%s\nwant\n%s", got, want)
	}
}

// A JSON document stays valid JSON after the redaction, and the secret field holds the marker.
func TestKVSecretJSONStaysValid(t *testing.T) {
	in := `{"user": "reader", "password": "se\"cret, with spaces", "client_secret": "cs", "n": 1}`
	out := strings.TrimSuffix(redactString(in+"\n"), "\n")
	var doc map[string]any
	if err := json.Unmarshal([]byte(out), &doc); err != nil {
		t.Fatalf("redacted JSON does not parse: %v\n%s", err, out)
	}
	if doc["password"] != "[REDACTED:secret]" || doc["client_secret"] != "[REDACTED:secret]" {
		t.Fatalf("secret fields: %v", doc)
	}
	if doc["user"] != "reader" || doc["n"] != float64(1) {
		t.Fatalf("other fields changed: %v", doc)
	}
}

// Fail-closed: keeping the syntax never leaks part of a secret.
// The secret word itself must not survive either (the leak strings above are its tails).
func TestKVSecretTripleQuotesKeepSyntax(t *testing.T) {
	for _, c := range []struct{ in, want string }{
		{`password = """secret"""`, `password = """[REDACTED:secret]"""`},
		{`password = '''secret'''`, `password = '''[REDACTED:secret]'''`},
		{`password = """open`, `password = """[REDACTED:secret]`},
	} {
		if got := strings.TrimSuffix(redactString(c.in+"\n"), "\n"); got != c.want {
			t.Errorf("%q: got %q, want %q", c.in, got, c.want)
		}
	}
}

func TestKVSecretNoPartialLeak(t *testing.T) {
	for _, c := range []struct{ in, leak string }{
		{`"password": "my secret pass",`, "secret pass"},
		{`"password": "a\"b c",`, "b c"},
		{`"password": "abc def`, "def"},    // unterminated on this line: the rest of the line goes
		{`password=abc,def`, "def"},        // a comma inside an unquoted value is the value's
		{`password: hunter2,tail`, "tail"}, // same, YAML
		{`token = 'x1 y2`, "y2"},           // unterminated single quote
		// security review of the harness: a closed quoted match must never stop short of the value
		{`password = """secret"""`, "secret\"\"\""}, // triple double quotes
		{`password = '''secret'''`, "secret'''"},    // triple single quotes
		{`"password": ""secret",`, "secret\","},     // empty string, then text
		{`password = "a"tail2`, "tail2"},            // closed string glued to more text
		{`password = """s1 s2""" + x`, "s2"},        // triple quotes with a space inside
		// second security review of the harness: a secret after a skipped value is still redacted
		{`x = """a""" password=segredo1`, "segredo1"},
		{`x = '''a''' token: "segredo2"`, "segredo2"},
		{`password = """a""" token: "segredo3"`, "segredo3"},
		{`password = "a", token = "segredo4"`, "segredo4"},
		{`password: """a""", secret: segredo5`, "segredo5"},
		{`password = """a token: 'b""" secret=segredo6'`, "segredo6"}, // a skipped match swallows the next key
	} {
		out := redactString(c.in + "\n")
		if strings.Contains(out, c.leak) || !strings.Contains(out, "[REDACTED:secret]") {
			t.Errorf("leak or no marker for %q: %q", c.in, out)
		}
	}
}
