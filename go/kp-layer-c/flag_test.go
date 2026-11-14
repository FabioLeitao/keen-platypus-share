package main

import (
	"strings"
	"testing"
)

func TestMissingVerbatim(t *testing.T) {
	t.Parallel()
	got := classifyFinding(Finding{FindingID: "KP-1", Message: "ssh old"}, "", "")
	if got.Status != "flag" || !hasCode(got, ReasonMissingVerbatim) {
		t.Fatalf("want FLAG %s, got %+v", ReasonMissingVerbatim, got)
	}
	ok := classifyFinding(Finding{
		FindingID: "KP-2",
		Message:   "ssh",
		Evidence:  Evidence{Verbatim: "22/tcp open ssh OpenSSH 9.6p1"},
	}, "", "")
	if ok.Status != "pass" || len(ok.ReasonCodes) != 0 {
		t.Fatalf("want pass, got %+v", ok)
	}
}

func TestTechMismatch(t *testing.T) {
	t.Parallel()
	f := Finding{
		FindingID: "KP-3",
		Message:   "nginx CVE",
		Evidence: Evidence{
			Verbatim: "80/tcp open http nginx",
			Product:  "nginx",
		},
	}
	got := classifyFinding(f, "", "Apache httpd 2.4")
	if !hasCode(got, ReasonTechMismatch) {
		t.Fatalf("want %s, got %+v", ReasonTechMismatch, got)
	}
	match := classifyFinding(f, "", "nginx/1.24 Ubuntu")
	if hasCode(match, ReasonTechMismatch) {
		t.Fatalf("did not expect mismatch: %+v", match)
	}
}

func TestScopeCIDRAndHost(t *testing.T) {
	t.Parallel()
	cidr := classifyFinding(Finding{
		FindingID: "KP-4",
		Message:   "scan 10.0.0.0/24",
		Evidence:  Evidence{Verbatim: "note"},
	}, "127.0.0.1", "")
	if !hasCode(cidr, ReasonScopeInvariant) {
		t.Fatalf("CIDR should flag: %+v", cidr)
	}
	wrongHost := classifyFinding(Finding{
		FindingID: "KP-5",
		Message:   "panel",
		Locations: []Location{{URI: "http://example.com:443/"}},
		Evidence:  Evidence{Verbatim: "443/tcp open https"},
	}, "127.0.0.1", "")
	if !hasCode(wrongHost, ReasonScopeInvariant) {
		t.Fatalf("host mismatch should flag: %+v", wrongHost)
	}
	same := classifyFinding(Finding{
		FindingID: "KP-6",
		Message:   "ssh",
		Locations: []Location{{URI: "127.0.0.1:22"}},
		Evidence:  Evidence{Verbatim: "22/tcp open ssh"},
	}, "127.0.0.1", "")
	if hasCode(same, ReasonScopeInvariant) {
		t.Fatalf("same host should not flag scope: %+v", same)
	}
}

func TestParseEnvelope(t *testing.T) {
	t.Parallel()
	env, err := parseEnvelope([]byte(`{"findings":[{"finding_id":"A","message":"x","evidence":{"verbatim":"l"}}]}`))
	if err != nil || len(env.Findings) != 1 {
		t.Fatalf("envelope: %v %+v", err, env)
	}
	one, err := parseEnvelope([]byte(`{"finding_id":"B","message":"y"}`))
	if err != nil || one.Findings[0].FindingID != "B" {
		t.Fatalf("single: %v %+v", err, one)
	}
}

func TestRunClassifiesStdin(t *testing.T) {
	in := strings.NewReader(`{"findings":[{"finding_id":"Z","message":"x"}]}`)
	var out, errBuf strings.Builder
	code := run(nil, in, &out, &errBuf)
	if code != 0 {
		t.Fatalf("exit %d err=%s", code, errBuf.String())
	}
	if !strings.Contains(out.String(), ReasonMissingVerbatim) {
		t.Fatalf("stdout=%s", out.String())
	}
}

func hasCode(r LayerCResult, code string) bool {
	for _, c := range r.ReasonCodes {
		if c == code {
			return true
		}
	}
	return false
}
