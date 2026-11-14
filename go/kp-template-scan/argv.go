package main

import (
	"fmt"
	"strings"
)

var (
	defaultTags   = []string{"technology", "ssl", "dns", "exposure", "cve"}
	sensitiveTags = []string{"default-login", "intrusive", "fuzz", "dos"}
	exfilNeedles  = []string{
		"interact.sh", "oast.", "interactsh-url", "interactsh-token", "oast.fun", "oast.pro",
		"github.com", "api.github.com", "projectdiscovery.io",
	}
)

func isSensitiveTag(tag string) bool {
	t := strings.ToLower(strings.TrimSpace(tag))
	for _, s := range sensitiveTags {
		if t == s {
			return true
		}
	}
	return false
}

func argvHasNoInteractsh(argv []string) bool {
	for _, a := range argv {
		if a == "-no-interactsh" || a == "-ni" {
			return true
		}
	}
	return false
}

func argvLooksLikeExfil(argv []string) bool {
	for _, a := range argv {
		if a == "-no-interactsh" || a == "-ni" || a == "-disable-update-check" {
			continue
		}
		if domainHitsExfilNeedle(a) {
			return true
		}
	}
	return false
}

func domainHitsExfilNeedle(s string) bool {
	low := strings.ToLower(s)
	for _, n := range exfilNeedles {
		if n != "" && strings.Contains(low, strings.ToLower(n)) {
			return true
		}
	}
	return false
}

func parseDNSQueryNames(tsharkOut string) []string {
	var names []string
	for _, line := range strings.Split(tsharkOut, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		names = append(names, line)
	}
	return names
}

func exfilNeedleHits(names []string) []string {
	var hits []string
	seen := map[string]struct{}{}
	for _, name := range names {
		if !domainHitsExfilNeedle(name) {
			continue
		}
		key := strings.ToLower(name)
		if _, ok := seen[key]; ok {
			continue
		}
		seen[key] = struct{}{}
		hits = append(hits, name)
	}
	return hits
}

func formatDNSExfilSummary(names []string) []string {
	lines := []string{
		fmt.Sprintf("kp-template-scan: [tshark exfil] DNS queries: %d", len(names)),
	}
	hits := exfilNeedleHits(names)
	if len(hits) == 0 {
		lines = append(lines, "kp-template-scan: [tshark exfil] nenhum domínio bateu com needles de exfil")
		return lines
	}
	for _, h := range hits {
		needle := ""
		low := strings.ToLower(h)
		for _, n := range exfilNeedles {
			if strings.Contains(low, strings.ToLower(n)) {
				needle = n
				break
			}
		}
		lines = append(lines, fmt.Sprintf("kp-template-scan: [tshark exfil] EXFIL: domínio %q bateu com needle %q", h, needle))
	}
	return lines
}

func forbiddenNucleiFlag(arg string) bool {
	low := strings.ToLower(arg)
	switch {
	case strings.HasPrefix(low, "-update-templates"),
		low == "-ut",
		strings.HasPrefix(low, "-new-templates"),
		strings.Contains(low, "interactsh-url"),
		strings.Contains(low, "interactsh-token"),
		low == "-interactsh",
		strings.HasPrefix(low, "-no-interactsh="):
		return true
	default:
		return false
	}
}

func buildNucleiArgv(nucleiBin, templatesDir, url string, rate, conc, timeout, retries int, tags []string, exclude []string) []string {
	argv := []string{
		nucleiBin,
		"-no-interactsh",
		"-disable-update-check",
		"-rate-limit", fmt.Sprintf("%d", rate),
		"-c", fmt.Sprintf("%d", conc),
		"-timeout", fmt.Sprintf("%d", timeout),
		"-retries", fmt.Sprintf("%d", retries),
		"-templates", templatesDir,
		"-tags", strings.Join(tags, ","),
		"-u", url,
	}
	if len(exclude) > 0 {
		argv = append(argv, "-exclude-tags", strings.Join(exclude, ","))
	}
	return argv
}
