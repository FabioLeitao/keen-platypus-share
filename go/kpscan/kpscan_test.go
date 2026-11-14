package kpscan

import (
	"os"
	"strings"
	"testing"
)

func TestValidateSingleTarget(t *testing.T) {
	ok, _ := ValidateSingleTarget("kp-vuln-scan", "127.0.0.1")
	if !ok {
		t.Fatal("loopback")
	}
	ok, msg := ValidateSingleTarget("kp-vuln-scan", "192.168.1.0/24")
	if ok || !strings.Contains(msg, "REJEITADO") {
		t.Fatalf("cidr: ok=%v msg=%s", ok, msg)
	}
	ok, msg = ValidateSingleTarget("kp-vuln-scan", "10.0.0.1-10.0.0.50")
	if ok || !strings.Contains(msg, "faixa") {
		t.Fatalf("range: %v %s", ok, msg)
	}
	ok, _ = ValidateSingleTarget("kp-vuln-scan", "256.0.0.1")
	if ok {
		t.Fatal("bad octet")
	}
}

func TestExtractOpenPorts(t *testing.T) {
	in := "80/tcp  open  http\n443/tcp open  https\n22/tcp  closed ssh\n"
	ports := ExtractOpenPorts(strings.NewReader(in))
	if len(ports) != 2 || ports[0] != 80 || ports[1] != 443 {
		t.Fatalf("got %v", ports)
	}
}

func TestExtractOpenPortsNmapSVFixture(t *testing.T) {
	b, err := os.ReadFile("testdata/nmap-sV-open.txt")
	if err != nil {
		t.Fatal(err)
	}
	ports := ExtractOpenPorts(strings.NewReader(string(b)))
	if len(ports) != 2 || ports[0] != 22 || ports[1] != 80 {
		t.Fatalf("got %v", ports)
	}
}

func TestPanelMatchRedirectBodyOnly(t *testing.T) {
	resp := "HTTP/1.1 302 Found\nLocation: /login?next=/kibana\n\nnot a match"
	surf, ok := PanelMatchSurface(resp, "302")
	if !ok {
		t.Fatal("ok")
	}
	if strings.Contains(surf, "Location") {
		t.Fatalf("redirect surface leaked headers: %q", surf)
	}
}

func TestPanelMatch200DropsLocation(t *testing.T) {
	resp := "HTTP/1.1 200 OK\nLocation: /kibana\nkbn-name: kibana\n\ngrafana-app"
	surf, ok := PanelMatchSurface(resp, "200")
	if !ok {
		t.Fatal("ok")
	}
	if strings.Contains(strings.ToLower(surf), "location:") {
		t.Fatal("location kept")
	}
	if !strings.Contains(surf, "grafana-app") {
		t.Fatal("body missing")
	}
}

func TestAmbiguousHandshakeNeverMatch(t *testing.T) {
	v := CompareFieldVerdict("cipher", "A", "B")
	if !strings.Contains(v, "MISMATCH") {
		t.Fatal(v)
	}
	v = CompareFieldVerdict("cipher", "", "A")
	if !strings.Contains(v, "INCONCLUSIVE") {
		t.Fatal(v)
	}
}

func TestParsePanelSignatureRestIsPattern(t *testing.T) {
	s := ParsePanelSignature(`/grafana/login|Grafana|grafana-app|"Grafana"`)
	if s.Path != "/grafana/login" || s.Label != "Grafana" {
		t.Fatalf("%+v", s)
	}
	if s.Pattern == nil || !s.Pattern.MatchString(`grafana-app`) {
		t.Fatal("pattern")
	}
}
