package main

import (
	"fmt"
	"net/url"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpscan"
	"gopkg.in/yaml.v3"
)

// validateTemplateDestinations ensures DNS/HTTP/TCP/SSL literals in pinned templates cannot
// beacon to hosts other than the validated scan target (issue #210).
func validateTemplateDestinations(raw []byte, scanTarget string) error {
	ok, msg := kpscan.ValidateSingleTarget("kp-template-scan", scanTarget)
	if !ok {
		return fmt.Errorf("%s", strings.TrimSpace(msg))
	}
	allowed := strings.ToLower(strings.TrimSpace(scanTarget))
	var doc yaml.Node
	if err := yaml.Unmarshal(raw, &doc); err != nil {
		return err
	}
	return walkTemplateDestinations(&doc, allowed, destCtx{})
}

type destCtx struct {
	inDNSBlock  bool
	inHTTPBlock bool
	inTCPBlock  bool
	inSSLBlock  bool
	lastKey     string
}

func walkTemplateDestinations(n *yaml.Node, allowed string, ctx destCtx) error {
	if n == nil {
		return nil
	}
	switch n.Kind {
	case yaml.DocumentNode, yaml.SequenceNode:
		for _, c := range n.Content {
			if err := walkTemplateDestinations(c, allowed, ctx); err != nil {
				return err
			}
		}
	case yaml.MappingNode:
		for i := 0; i+1 < len(n.Content); i += 2 {
			k := strings.ToLower(strings.TrimSpace(n.Content[i].Value))
			v := n.Content[i+1]
			childCtx := ctx
			childCtx.lastKey = k
			if ctx.inDNSBlock && (k == "resolvers" || k == "resolver") && yamlValueNonEmpty(v) {
				return fmt.Errorf("kp-template-scan: resolvers customizados recusados em template DNS (KP não permite resolver fora do alvo)")
			}
			if !ctx.inDNSBlock && !ctx.inHTTPBlock && !ctx.inTCPBlock && !ctx.inSSLBlock {
				switch k {
				case "dns":
					childCtx = destCtx{inDNSBlock: true, lastKey: k}
				case "http", "requests":
					childCtx = destCtx{inHTTPBlock: true, lastKey: k}
				case "tcp":
					childCtx = destCtx{inTCPBlock: true, lastKey: k}
				case "ssl":
					childCtx = destCtx{inSSLBlock: true, lastKey: k}
				}
			}
			if err := walkTemplateDestinations(v, allowed, childCtx); err != nil {
				return err
			}
		}
	case yaml.ScalarNode:
		if ctx.inDNSBlock || ctx.inHTTPBlock || ctx.inTCPBlock || ctx.inSSLBlock {
			if err := checkDestinationScalar(allowed, ctx, n.Value); err != nil {
				return err
			}
		}
	case yaml.AliasNode:
		return walkTemplateDestinations(n.Alias, allowed, ctx)
	}
	return nil
}

func checkDestinationScalar(allowed string, ctx destCtx, value string) error {
	v := strings.TrimSpace(value)
	if v == "" {
		return nil
	}
	// Only enforce on keys that carry destinations.
	switch ctx.lastKey {
	case "name", "host", "hosts", "server", "address", "url", "urls", "path", "paths", "raw":
	default:
		return nil
	}
	return destinationLiteralOK(allowed, v)
}

func destinationLiteralOK(allowed, lit string) error {
	lit = strings.TrimSpace(lit)
	if lit == "" {
		return nil
	}
	if strings.Contains(lit, "{{") {
		if nucleiPlaceholderOnly(lit) {
			return nil
		}
		return fmt.Errorf("kp-template-scan: placeholder de destino não permitido %q (amarrar ao alvo ou usar {{BaseURL}}/{{Hostname}})", lit)
	}
	if strings.HasPrefix(lit, "//") {
		return fmt.Errorf("kp-template-scan: path protocol-relative %q recusado", lit)
	}
	if strings.HasPrefix(lit, "/") {
		return nil
	}
	if strings.HasPrefix(lit, "http://") || strings.HasPrefix(lit, "https://") {
		u, err := url.Parse(lit)
		if err != nil {
			return fmt.Errorf("kp-template-scan: URL inválida em template: %w", err)
		}
		h := strings.ToLower(u.Hostname())
		if h != allowed {
			return fmt.Errorf("kp-template-scan: host HTTP %q fora do alvo único %q", h, allowed)
		}
		return nil
	}
	if !hostLiteralShape(lit) {
		return fmt.Errorf("kp-template-scan: destino DNS/HTTP %q não é um host amarrado ao alvo %q", lit, allowed)
	}
	h := strings.ToLower(strings.TrimPrefix(lit, "."))
	if i := strings.Index(h, ":"); i >= 0 {
		h = h[:i]
	}
	if h != allowed && !strings.HasSuffix(h, "."+allowed) {
		return fmt.Errorf("kp-template-scan: destino DNS/HTTP %q não amarrado ao alvo %q", lit, allowed)
	}
	return nil
}

func yamlValueNonEmpty(n *yaml.Node) bool {
	if n == nil {
		return false
	}
	switch n.Kind {
	case yaml.ScalarNode:
		return strings.TrimSpace(n.Value) != ""
	case yaml.SequenceNode, yaml.MappingNode:
		for _, c := range n.Content {
			if yamlValueNonEmpty(c) {
				return true
			}
		}
		return false
	case yaml.AliasNode:
		return yamlValueNonEmpty(n.Alias)
	case yaml.DocumentNode:
		for _, c := range n.Content {
			if yamlValueNonEmpty(c) {
				return true
			}
		}
		return false
	default:
		return strings.TrimSpace(n.Value) != ""
	}
}

func hostLiteralShape(lit string) bool {
	h := strings.ToLower(strings.TrimSpace(lit))
	h = strings.TrimPrefix(h, ".")
	if h == "" {
		return false
	}
	host := h
	if i := strings.IndexByte(h, ':'); i >= 0 {
		host = h[:i]
		port := h[i+1:]
		if port == "" || strings.IndexByte(port, ':') >= 0 {
			return false
		}
		for _, r := range port {
			if r < '0' || r > '9' {
				return false
			}
		}
	}
	if host == "" {
		return false
	}
	for _, r := range host {
		if (r < 'a' || r > 'z') && (r < '0' || r > '9') && r != '.' && r != '-' {
			return false
		}
	}
	return true
}

func nucleiPlaceholderOnly(s string) bool {
	rest := s
	allowed := []string{
		"{{BaseURL}}", "{{RootURL}}", "{{Hostname}}", "{{Host}}",
		"{{FQDN}}", "{{RDN}}", "{{DN}}", "{{Port}}", "{{Path}}",
		"{{File}}", "{{Scheme}}", "{{scheme}}", "{{BaseURL/path}}",
	}
	for {
		changed := false
		for _, ph := range allowed {
			if strings.Contains(rest, ph) {
				rest = strings.ReplaceAll(rest, ph, "")
				changed = true
			}
		}
		if !changed {
			break
		}
	}
	rest = strings.TrimSpace(rest)
	if rest == "" {
		return true
	}
	// Allow path suffixes glued to placeholders, e.g. {{BaseURL}}/api
	for _, r := range rest {
		if r != '/' && r != '-' && r != '_' && r != '.' {
			return false
		}
	}
	return true
}
