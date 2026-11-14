package kpscan

import (
	"regexp"
	"strings"
)

type PanelSignature struct {
	Path    string
	Label   string
	Pattern *regexp.Regexp
}

func ParsePanelSignature(entry string) PanelSignature {
	parts := strings.SplitN(entry, "|", 3)
	sig := PanelSignature{Path: parts[0]}
	if len(parts) > 1 {
		sig.Label = parts[1]
	}
	pat := ""
	if len(parts) > 2 {
		pat = parts[2]
	}
	if pat != "" {
		sig.Pattern = regexp.MustCompile("(?i)" + pat)
	}
	return sig
}

var PanelProbeEntries = []string{
	`/grafana/login|Grafana|grafana-app|"Grafana"|login\.css\?.*grafana`,
	`/login|Grafana (login genérico)|grafana-app|"Grafana"|login\.css\?.*grafana`,
	`/api/health|Grafana API|"database"\s*:\s*"ok"|grafana`,
	`/kibana|Kibana|kbn-version:|kbn-name:|/bundles/kibana`,
	`/app/kibana|Kibana (app)|kbn-version:|kbn-name:|/bundles/kibana`,
	`/phpmyadmin/|phpMyAdmin|phpMyAdmin|pma_username|pmahomme`,
	`/pma/|phpMyAdmin (alias)|phpMyAdmin|pma_username|pmahomme`,
	`/admin/|Painel admin (genérico)|<title>[^<]*(administr|login|sign[\s-]?in)[^<]*</title>|name="password"`,
	`/administrator/|Painel admin (Joomla-style)|Joomla!|com_administrator|option=com_login`,
	`/prometheus/|Prometheus|Prometheus Time Series|prometheus_build_info`,
	`/api/v1/status/config|Prometheus API|"status"\s*:\s*"success"|prometheus`,
}

func PanelSignatures() []PanelSignature {
	out := make([]PanelSignature, 0, len(PanelProbeEntries))
	for _, e := range PanelProbeEntries {
		out = append(out, ParsePanelSignature(e))
	}
	return out
}

var locRefreshRE = regexp.MustCompile(`(?i)^(location|refresh):`)

func SplitHTTPMessage(response string) (headers, body string) {
	norm := strings.ReplaceAll(response, "\r\n", "\n")
	idx := strings.Index(norm, "\n\n")
	if idx < 0 {
		return norm, ""
	}
	return norm[:idx], strings.TrimPrefix(norm[idx+2:], "\n")
}

func HTTPStatusCode(response string) string {
	for _, line := range strings.Split(strings.ReplaceAll(response, "\r\n", "\n"), "\n") {
		fields := strings.Fields(line)
		if len(fields) >= 2 && strings.HasPrefix(strings.ToUpper(fields[0]), "HTTP/") {
			return fields[1]
		}
	}
	return ""
}

// PanelMatchSurface mirrors bash panel_probe_match_surface:
// redirects require body match; 200/401/403 drop Location/Refresh headers.
func PanelMatchSurface(response, httpCode string) (string, bool) {
	headers, body := SplitHTTPMessage(response)
	switch httpCode {
	case "301", "302", "303", "307", "308":
		return body, true
	case "200", "401", "403":
		var kept []string
		for _, line := range strings.Split(headers, "\n") {
			if locRefreshRE.MatchString(line) {
				continue
			}
			kept = append(kept, line)
		}
		return strings.Join(kept, "\n") + "\n" + body, true
	default:
		return "", false
	}
}
