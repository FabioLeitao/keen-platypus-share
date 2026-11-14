package main

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func redactCat(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	p := filepath.Join(dir, "kp-redact")
	if err := os.WriteFile(p, []byte("#!/bin/sh\ncat\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	return p
}

func skipIfNoRDAPNet(t *testing.T, err error) {
	t.Helper()
	if err == nil {
		return
	}
	msg := err.Error()
	if strings.Contains(msg, "no such host") ||
		strings.Contains(msg, "network is unreachable") ||
		strings.Contains(msg, "connection refused") ||
		strings.Contains(msg, "i/o timeout") ||
		strings.Contains(msg, "TLS handshake") {
		t.Skip("live RDAP unreachable: " + msg)
	}
}

func TestLookupRDAP_RIR_IPv4(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	sum, err := lookupRDAP(ctx, "8.8.8.8")
	skipIfNoRDAPNet(t, err)
	if err != nil {
		t.Fatal(err)
	}
	blob := strings.ToLower(formatRDAP(sum))
	if !strings.Contains(blob, "google") {
		t.Fatalf("RIR RDAP for 8.8.8.8 missing org Google:\n%s", formatRDAP(sum))
	}
	if !strings.Contains(blob, "8.8.8.0") {
		t.Fatalf("RIR RDAP for 8.8.8.8 missing covering prefix 8.8.8.0:\n%s", formatRDAP(sum))
	}
}

func TestLookupRDAP_ccTLD(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	sum, err := lookupRDAP(ctx, "globo.com.br")
	skipIfNoRDAPNet(t, err)
	if err != nil {
		t.Fatal(err)
	}
	blob := strings.ToLower(formatRDAP(sum))
	if !strings.Contains(blob, "globo.com.br") {
		t.Fatalf("ccTLD RDAP missing ldhName globo.com.br:\n%s", formatRDAP(sum))
	}
	if !strings.Contains(blob, "ns") {
		t.Fatalf("ccTLD RDAP missing nameserver field:\n%s", formatRDAP(sum))
	}
}

func TestLookupRDAP_gTLD(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	sum, err := lookupRDAP(ctx, "example.com")
	skipIfNoRDAPNet(t, err)
	if err != nil {
		t.Fatal(err)
	}
	blob := strings.ToLower(formatRDAP(sum))
	if !strings.Contains(blob, "example.com") {
		t.Fatalf("gTLD RDAP missing example.com:\n%s", formatRDAP(sum))
	}
}

func TestSkipPublicRDAP(t *testing.T) {
	if !skipPublicRDAP("127.0.0.1") {
		t.Fatal("loopback should skip")
	}
	if !skipPublicRDAP("10.1.2.3") {
		t.Fatal("RFC1918 should skip")
	}
	if skipPublicRDAP("8.8.8.8") {
		t.Fatal("public unicast must query RDAP")
	}
	if skipPublicRDAP("example.com") {
		t.Fatal("gTLD hostname must query RDAP")
	}
}

func TestRunRDAP_skipsLoopback(t *testing.T) {
	redact := redactCat(t)
	err := runRDAP("127.0.0.1", "5", redact)
	if err != nil {
		t.Fatal(err)
	}
}

// TestAssertPublicHostBlocksPrivate is the regression for the SSRF gap a bugbot
// review caught (#315): the RDAP server URL comes from the IANA bootstrap JSON,
// so the INITIAL request host — not only redirects — must be rejected when it is
// private/reserved. Public hosts pass; loopback/private/link-local/unspecified fail.
func TestAssertPublicHostBlocksPrivate(t *testing.T) {
	blocked := []string{"127.0.0.1", "::1", "10.0.0.5", "192.168.1.1", "169.254.169.254", "0.0.0.0", "224.0.0.1"}
	for _, h := range blocked {
		if err := assertPublicHost(h); err == nil {
			t.Errorf("assertPublicHost(%q) = nil, want blocked (SSRF)", h)
		}
	}
	for _, h := range []string{"8.8.8.8", "1.1.1.1"} {
		if err := assertPublicHost(h); err != nil {
			t.Errorf("assertPublicHost(%q) = %v, want allowed (public)", h, err)
		}
	}
	if err := assertPublicHost(""); err == nil {
		t.Error("assertPublicHost(\"\") = nil, want error on empty host")
	}
}
