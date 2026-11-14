package main

import (
	"bytes"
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
