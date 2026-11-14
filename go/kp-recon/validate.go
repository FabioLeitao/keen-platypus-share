package main

import (
	"fmt"
	"os"
	"regexp"
	"strconv"
	"strings"
)

// Same character class as bash: [,\*/[:space:]] — comma, asterisk, slash, whitespace.
var multiTargetRE = regexp.MustCompile(`[,\*/[:space:]]`)

var dottedQuadRE = regexp.MustCompile(`^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$`)

var numericRangeRE = regexp.MustCompile(`^[0-9.-]+$`)

// Hostname labels: leading alnum, optional interior, dotted labels. Matches the
// bash ERE in bin/kp-recon (no underscore, no trailing hyphen on a label).
var hostnameRE = regexp.MustCompile(
	`^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$`,
)

// ValidateSingleTarget is a faithful port of validate_single_target in bin/kp-recon.
// On rejection it writes the same Portuguese messages to stderr and returns false.
func ValidateSingleTarget(t string) bool {
	if multiTargetRE.MatchString(t) {
		fmt.Fprintf(os.Stderr, "kp-recon: REJEITADO — \"%s\" contém vírgula/asterisco/barra/espaço (padrão de múltiplos alvos ou CIDR)\n", t)
		return false
	}
	if dottedQuadRE.MatchString(t) {
		parts := strings.Split(t, ".")
		if len(parts) != 4 {
			fmt.Fprintf(os.Stderr, "kp-recon: REJEITADO — \"%s\" não parece IP único nem hostname válido\n", t)
			return false
		}
		for _, p := range parts {
			o, err := strconv.Atoi(p)
			if err != nil || o < 0 || o > 255 {
				fmt.Fprintf(os.Stderr, "kp-recon: REJEITADO — octeto IPv4 inválido em \"%s\"\n", t)
				return false
			}
		}
		return true
	}
	if numericRangeRE.MatchString(t) {
		fmt.Fprintf(os.Stderr, "kp-recon: REJEITADO — \"%s\" parece faixa/CIDR de IP (ex: x.x.x.x-y), não um único alvo\n", t)
		return false
	}
	if hostnameRE.MatchString(t) {
		return true
	}
	fmt.Fprintf(os.Stderr, "kp-recon: REJEITADO — \"%s\" não parece IP único nem hostname válido\n", t)
	return false
}
