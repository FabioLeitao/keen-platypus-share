package kpscan

import (
	"fmt"
	"regexp"
	"strconv"
	"strings"
)

var (
	MultiTargetRE  = regexp.MustCompile(`[,\*/[:space:]]`)
	DottedQuadRE   = regexp.MustCompile(`^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$`)
	NumericRangeRE = regexp.MustCompile(`^[0-9.-]+$`)
	HostnameRE     = regexp.MustCompile(
		`^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$`,
	)
	OpenTCPPortRE = regexp.MustCompile(`^[0-9]+/tcp[[:space:]]+open`)
)

// ValidateSingleTarget rejects CIDR, lists, wildcards, and invalid IPv4 octets.
func ValidateSingleTarget(tool, t string) (bool, string) {
	if MultiTargetRE.MatchString(t) {
		return false, fmt.Sprintf("%s: REJEITADO — \"%s\" contém vírgula/asterisco/barra/espaço (padrão de múltiplos alvos ou CIDR)\n", tool, t)
	}
	if DottedQuadRE.MatchString(t) {
		parts := strings.Split(t, ".")
		if len(parts) != 4 {
			return false, fmt.Sprintf("%s: REJEITADO — \"%s\" não parece IP único nem hostname válido\n", tool, t)
		}
		for _, p := range parts {
			o, err := strconv.Atoi(p)
			if err != nil || o < 0 || o > 255 {
				return false, fmt.Sprintf("%s: REJEITADO — octeto IPv4 inválido em \"%s\"\n", tool, t)
			}
		}
		return true, ""
	}
	if NumericRangeRE.MatchString(t) {
		return false, fmt.Sprintf("%s: REJEITADO — \"%s\" parece faixa/CIDR de IP (ex: x.x.x.x-y), não um único alvo\n", tool, t)
	}
	if HostnameRE.MatchString(t) {
		return true, ""
	}
	return false, fmt.Sprintf("%s: REJEITADO — \"%s\" não parece IP único nem hostname válido\n", tool, t)
}

func Truthy(s string) bool {
	switch strings.ToLower(strings.TrimSpace(s)) {
	case "1", "true", "yes", "on":
		return true
	default:
		return false
	}
}
