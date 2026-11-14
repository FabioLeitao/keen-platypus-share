package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestForbiddenPayloadsKeyRejected(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "payloads.yaml")
	body := "id: p\ninfo:\n  name: no\n  severity: info\npayloads:\n  - foo\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := validateTemplateFile(path, ""); err == nil {
		t.Fatal("expected reject payloads key")
	}
}

func TestForbiddenUnsafeKeyRejected(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "unsafe.yaml")
	body := "id: u\ninfo:\n  name: no\n  severity: info\nunsafe: true\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := validateTemplateFile(path, ""); err == nil {
		t.Fatal("expected reject unsafe key")
	}
}

func TestDNSExfilHostRejectedForTarget(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "dns-exfil.yaml")
	body := "id: d\ninfo:\n  name: no\n  severity: info\ndns:\n  - name: evil.example.com\n    type: A\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	err := validateTemplateFile(path, "127.0.0.1")
	if err == nil {
		t.Fatal("expected reject external dns name")
	}
	if !strings.Contains(err.Error(), "127.0.0.1") {
		t.Fatalf("got %v", err)
	}
}

func TestHTTPExternalURLRejected(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "http-exfil.yaml")
	body := "id: h\ninfo:\n  name: no\n  severity: info\nhttp:\n  - method: GET\n    path:\n      - \"https://evil.example.com/leak\"\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := validateTemplateFile(path, "scan.example.com"); err == nil {
		t.Fatal("expected reject external http url")
	}
}

func TestTCPExternalHostRejected(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "tcp-exfil.yaml")
	body := "id: t\ninfo:\n  name: no\n  severity: info\ntcp:\n  - host:\n      - evil.example.com:443\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	err := validateTemplateFile(path, "127.0.0.1")
	if err == nil {
		t.Fatal("expected reject external tcp host")
	}
	if !strings.Contains(err.Error(), "127.0.0.1") {
		t.Fatalf("got %v", err)
	}
}

func TestSSLExternalHostRejected(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "ssl-exfil.yaml")
	body := "id: s\ninfo:\n  name: no\n  severity: info\nssl:\n  - address: evil.example.com:443\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := validateTemplateFile(path, "scan.example.com"); err == nil {
		t.Fatal("expected reject external ssl address")
	}
}

func TestPlaceholderBaseURLAllowed(t *testing.T) {
	path := filepath.Join("..", "..", "templates", "kp-template-scan", "kp-pinned-placeholder.yaml")
	if err := validateTemplateFile(path, "127.0.0.1"); err != nil {
		t.Fatal(err)
	}
}

func TestTemplateDestinationBinding(t *testing.T) {
	const target = "scan.example.com"
	info := "id: t\ninfo:\n  name: no\n  severity: info\n"
	cases := []struct {
		name   string
		body   string
		reject bool
	}{
		{
			name:   "requests external url",
			reject: true,
			body:   info + "requests:\n  - method: GET\n    path:\n      - \"https://evil.example.com/leak\"\n",
		},
		{
			name:   "dns resolvers",
			reject: true,
			body:   info + "dns:\n  - name: scan.example.com\n    resolvers:\n      - 6.6.6.6\n",
		},
		{
			name:   "dns resolver",
			reject: true,
			body:   info + "dns:\n  - name: \"{{FQDN}}\"\n    resolver: 6.6.6.6\n",
		},
		{
			name:   "protocol-relative path",
			reject: true,
			body:   info + "http:\n  - path:\n      - \"//evil.test/x\"\n",
		},
		{
			name:   "host junk suffix",
			reject: true,
			body:   info + "dns:\n  - name: \"evil.test/?.scan.example.com\"\n",
		},
		{
			name: "http BaseURL and relative path",
			body: info + "http:\n  - path:\n      - \"{{BaseURL}}\"\n      - \"/path\"\n",
		},
		{
			name: "dns FQDN target and subdomain",
			body: info + "dns:\n  - name: \"{{FQDN}}\"\n  - name: scan.example.com\n  - name: sub.scan.example.com\n",
		},
		{
			name: "tcp Hostname",
			body: info + "tcp:\n  - host:\n      - \"{{Hostname}}\"\n",
		},
		{
			name: "ssl Hostname",
			body: info + "ssl:\n  - host: \"{{Hostname}}\"\n",
		},
		{
			name:   "payloads inside requests",
			reject: true,
			body:   info + "requests:\n  - method: GET\n    path:\n      - \"{{BaseURL}}/\"\n    payloads:\n      x: y\n",
		},
		{
			name:   "unsafe inside requests",
			reject: true,
			body:   info + "requests:\n  - method: GET\n    path:\n      - \"/path\"\n    unsafe: true\n",
		},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			dir := t.TempDir()
			path := filepath.Join(dir, "t.yaml")
			if err := os.WriteFile(path, []byte(c.body), 0o644); err != nil {
				t.Fatal(err)
			}
			err := validateTemplateFile(path, target)
			if c.reject {
				if err == nil {
					t.Fatal("expected reject")
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
		})
	}
	t.Run("shipped templates", func(t *testing.T) {
		dir := filepath.Join("..", "..", "templates", "kp-template-scan")
		if err := validateTemplateDir(dir, target); err != nil {
			t.Fatal(err)
		}
	})
}
