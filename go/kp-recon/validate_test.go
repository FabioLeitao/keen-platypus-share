package main

import (
	"bytes"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func captureValidate(t string) (ok bool, stderr string) {
	r, w, err := os.Pipe()
	if err != nil {
		panic(err)
	}
	old := os.Stderr
	os.Stderr = w
	ok = ValidateSingleTarget(t)
	_ = w.Close()
	os.Stderr = old
	var buf bytes.Buffer
	_, _ = io.Copy(&buf, r)
	_ = r.Close()
	return ok, buf.String()
}

func TestValidateSingleTarget(t *testing.T) {
	t.Parallel()
	cases := []struct {
		name   string
		in     string
		accept bool
		sub    string
	}{
		{name: "cidr", in: "10.0.0.0/24", accept: false, sub: "vírgula/asterisco/barra/espaço"},
		{name: "comma-list", in: "127.0.0.1,127.0.0.2", accept: false, sub: "vírgula/asterisco/barra/espaço"},
		{name: "wildcard", in: "10.0.0.*", accept: false, sub: "vírgula/asterisco/barra/espaço"},
		{name: "space-list", in: "127.0.0.1 127.0.0.2", accept: false, sub: "vírgula/asterisco/barra/espaço"},
		{name: "tab", in: "example.com\t", accept: false, sub: "vírgula/asterisco/barra/espaço"},
		{name: "slash-path", in: "example.com/foo", accept: false, sub: "vírgula/asterisco/barra/espaço"},
		{name: "bad-octet", in: "256.1.1.1", accept: false, sub: "octeto IPv4 inválido"},
		{name: "ip-range", in: "10.0.0.1-10.0.0.50", accept: false, sub: "faixa/CIDR"},
		{name: "empty-label", in: "foo..bar", accept: false, sub: "não parece IP único nem hostname válido"},
		{name: "trailing-hyphen-label", in: "bad-.example.com", accept: false, sub: "não parece IP único nem hostname válido"},
		{name: "underscore", in: "not_a_host", accept: false, sub: "não parece IP único nem hostname válido"},
		{name: "loopback", in: "127.0.0.1", accept: true},
		{name: "hostname", in: "example.com", accept: true},
		{name: "single-label", in: "localhost", accept: true},
		{name: "lab-style-fqdn", in: "grafana.local.homelan", accept: true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			ok, errOut := captureValidate(tc.in)
			if ok != tc.accept {
				t.Fatalf("ValidateSingleTarget(%q)=%v want %v; stderr=%q", tc.in, ok, tc.accept, errOut)
			}
			if !tc.accept && !strings.Contains(errOut, "REJEITADO") {
				t.Fatalf("rejected %q without REJEITADO: %q", tc.in, errOut)
			}
			if tc.sub != "" && !strings.Contains(errOut, tc.sub) {
				t.Fatalf("rejected %q stderr %q missing %q", tc.in, errOut, tc.sub)
			}
		})
	}
}

func TestValidateSingleTargetParityWithBash(t *testing.T) {
	bash := filepath.Join("..", "..", "bin", "kp-recon")
	if st, err := os.Stat(bash); err != nil || st.Mode()&0o111 == 0 {
		t.Skip("bin/kp-recon not executable")
	}
	inputs := []string{
		"10.0.0.0/24",
		"127.0.0.1,127.0.0.2",
		"10.0.0.*",
		"127.0.0.1 127.0.0.2",
		"256.1.1.1",
		"10.0.0.1-10.0.0.50",
		"foo..bar",
		"not_a_host",
	}
	for _, in := range inputs {
		t.Run(in, func(t *testing.T) {
			cmd := exec.Command(bash, in)
			out, _ := cmd.CombinedOutput()
			bashOK := cmd.ProcessState.ExitCode() == 0
			ok, goErr := captureValidate(in)
			if ok != bashOK {
				t.Fatalf("parity %q: go accept=%v bash accept=%v\nbash=%s\ngo=%s", in, ok, bashOK, out, goErr)
			}
			if !strings.Contains(string(out), "REJEITADO") {
				t.Fatalf("bash did not print REJEITADO for %q: %s", in, out)
			}
		})
	}
}

func TestResolveRedactMissing(t *testing.T) {
	dir := t.TempDir()
	fakeExe := filepath.Join(dir, "kp-recon")
	if err := os.WriteFile(fakeExe, []byte("x"), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", dir)
	_, err := resolveRedactBin(fakeExe)
	if err == nil {
		t.Fatal("expected missing kp-redact error")
	}
	if !strings.Contains(err.Error(), "kp-redact ausente") {
		t.Fatalf("unexpected error: %v", err)
	}
}

func TestResolveRedactSibling(t *testing.T) {
	dir := t.TempDir()
	fakeExe := filepath.Join(dir, "kp-recon")
	redact := filepath.Join(dir, "kp-redact")
	if err := os.WriteFile(fakeExe, []byte("x"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(redact, []byte("#!/bin/sh\ncat\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", "/usr/bin:/bin")
	got, err := resolveRedactBin(fakeExe)
	if err != nil {
		t.Fatal(err)
	}
	want, _ := filepath.Abs(redact)
	if got != want {
		t.Fatalf("got %s want %s", got, want)
	}
}

func TestRunMissingArgs(t *testing.T) {
	if code := run([]string{"kp-recon"}); code != 1 {
		t.Fatalf("exit %d", code)
	}
}
