package main

import (
	"net/url"
	"regexp"
	"strings"
)

// RE2 (Go regexp) — Stage 4.5 Layer C never uses LLM and never verdicts.
var (
	cidrRE     = regexp.MustCompile(`\b\d{1,3}(?:\.\d{1,3}){3}/\d{1,2}\b`)
	commaIPRE  = regexp.MustCompile(`\b\d{1,3}(?:\.\d{1,3}){3}\s*,\s*\d{1,3}(?:\.\d{1,3}){3}\b`)
	wildcardRE = regexp.MustCompile(`\b\d{1,3}(?:\.\d{1,3}){0,2}\.\*\b`)
	hostPortRE = regexp.MustCompile(`^([^/:]+)(?::\d+)?$`)
)

func classifyFinding(f Finding, target, siblingFingerprint string) LayerCResult {
	codes := make([]string, 0, 3)
	if missingVerbatim(f) {
		codes = append(codes, ReasonMissingVerbatim)
	}
	if techMismatch(f, siblingFingerprint) {
		codes = append(codes, ReasonTechMismatch)
	}
	if scopeInvariant(f, target) {
		codes = append(codes, ReasonScopeInvariant)
	}
	status := "pass"
	if len(codes) > 0 {
		status = "flag"
	}
	return LayerCResult{
		FindingID:   f.FindingID,
		Status:      status,
		ReasonCodes: codes,
		Finding:     f,
	}
}

func missingVerbatim(f Finding) bool {
	return strings.TrimSpace(f.Evidence.Verbatim) == ""
}

func productToken(f Finding) string {
	p := strings.TrimSpace(f.Evidence.Product)
	if p != "" {
		return p
	}
	ver := strings.TrimSpace(f.Evidence.ObservedVersion)
	if ver == "" {
		return ""
	}
	fields := strings.Fields(ver)
	if len(fields) == 0 {
		return ""
	}
	return fields[0]
}

func fingerprintBlob(f Finding, sibling string) string {
	parts := []string{
		f.Evidence.Fingerprint,
		f.Evidence.Whatweb,
		sibling,
	}
	return strings.Join(parts, "\n")
}

func techMismatch(f Finding, sibling string) bool {
	product := productToken(f)
	blob := fingerprintBlob(f, sibling)
	if product == "" || strings.TrimSpace(blob) == "" {
		return false
	}
	return !strings.Contains(strings.ToLower(blob), strings.ToLower(product))
}

func scopeInvariant(f Finding, target string) bool {
	blob := f.Message + " " + f.Evidence.Verbatim + " " + f.Evidence.HeaderObserved
	if cidrRE.MatchString(blob) || commaIPRE.MatchString(blob) || wildcardRE.MatchString(blob) {
		return true
	}
	target = strings.TrimSpace(target)
	if target == "" {
		return false
	}
	for _, loc := range f.Locations {
		host := hostFromURI(loc.URI)
		if host != "" && !hostMatchesTarget(host, target) {
			return true
		}
	}
	return false
}

func hostFromURI(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	if strings.Contains(raw, "://") {
		u, err := url.Parse(raw)
		if err == nil && u.Hostname() != "" {
			return u.Hostname()
		}
	}
	m := hostPortRE.FindStringSubmatch(raw)
	if len(m) == 2 {
		return m[1]
	}
	return ""
}

func hostMatchesTarget(host, target string) bool {
	h := strings.ToLower(strings.TrimSpace(host))
	t := strings.ToLower(strings.TrimSpace(target))
	if h == t {
		return true
	}
	// target:port written as location host
	if strings.HasPrefix(h, t+":") {
		return true
	}
	return false
}
