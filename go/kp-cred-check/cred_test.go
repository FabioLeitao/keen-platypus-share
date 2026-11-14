package main

import (
	"strings"
	"testing"
)

func TestValidateSingleTargetRejectsComma(t *testing.T) {
	ok, msg := validateSingleTarget("a,b")
	if ok {
		t.Fatal("expected reject")
	}
	if !strings.Contains(msg, "vírgula") {
		t.Fatalf("msg=%q", msg)
	}
}

func TestValidateLiteralCommaUser(t *testing.T) {
	ok, msg := validateSingleLiteral("user", "u1,u2")
	if ok {
		t.Fatal("expected reject")
	}
	if !strings.Contains(msg, "vírgula") {
		t.Fatalf("msg=%q", msg)
	}
}

func TestPasswordDigestStablePrefix(t *testing.T) {
	d := passwordAuditDigest("S3cretPass")
	if len(d) != 12 {
		t.Fatalf("len=%d d=%s", len(d), d)
	}
	if strings.Contains(d, "S3cretPass") {
		t.Fatal("digest leaked password")
	}
}

func TestMaskPreview(t *testing.T) {
	got := maskSecretPreview("S3cretPass")
	if got != "S***s (10 caracteres)" {
		t.Fatalf("got %q", got)
	}
}

func TestClassifyRateLimitBody(t *testing.T) {
	if classifyResult("401", "too many attempts, try later") != "rate_limited" {
		t.Fatal("body lockout")
	}
	if classifyResult("429", "ok") != "rate_limited" {
		t.Fatal("429")
	}
	if classifyResult("200", "welcome") != "login_success" {
		t.Fatal("200 success")
	}
}

func TestCurlArgvNeverFollowsRedirect(t *testing.T) {
	argv := curlArgv(30, "/tmp/h", "/tmp/b", "username", "u", "password", "p", "http://lab.example.com/login")
	if hasRedirectFlag(argv) {
		t.Fatalf("argv has -L: %v", argv)
	}
}

func TestParseHTTPCode(t *testing.T) {
	h := "HTTP/1.1 429 OK\r\nContent-Type: text/html\r\n\r\n"
	if parseHTTPCode(h) != "429" {
		t.Fatalf("got %s", parseHTTPCode(h))
	}
}

func TestBuildLoginURLTrimSlash(t *testing.T) {
	u := buildLoginURL("lab.example.com", "/login/", true)
	if u != "http://lab.example.com/login" {
		t.Fatalf("got %s", u)
	}
}
