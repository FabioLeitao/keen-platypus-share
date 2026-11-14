package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"gopkg.in/yaml.v3"
)

// Structural YAML allowlist for pinned nuclei-function templates (issue #192).
// Analogous to safetensors vs pickle: refuse executable YAML constructs instead
// of trying to sandbox them. Tag-level allowlists in argv.go are orthogonal.
//
// Allowed root keys match the default tag set (technology/ssl/dns/exposure/cve):
// HTTP, DNS, SSL, and TCP probes only. No code/javascript/headless/exec engines.
var allowedTemplateRootKeys = map[string]struct{}{
	"id":        {},
	"info":      {},
	"http":      {},
	"dns":       {},
	"ssl":       {},
	"tcp":       {},
	"variables": {},
	"requests":  {}, // legacy nuclei HTTP alias
}

var forbiddenTemplateKeys = map[string]struct{}{
	"code":            {},
	"javascript":      {},
	"headless":        {},
	"workflow":        {},
	"workflows":       {},
	"flow":            {},
	"exec":            {},
	"execute":         {},
	"command":         {},
	"shell":           {},
	"interactsh":      {},
	"interactsh-url":  {},
	"interactsh_url":  {},
	"oast":            {},
	"file":            {},
	"network":         {},
	"websocket":       {},
	"ssl-certificate": {},
	"payloads":        {},
	"unsafe":          {},
}

func forbiddenYAMLTag(tag string) bool {
	t := strings.ToLower(strings.TrimSpace(tag))
	if t == "" || t == "!" || t == "!!str" || t == "!!int" || t == "!!bool" ||
		t == "!!float" || t == "!!null" || t == "!!map" || t == "!!seq" ||
		t == "!!timestamp" || t == "!!merge" {
		return false
	}
	if strings.Contains(t, "python") || strings.Contains(t, "ruby") ||
		strings.Contains(t, "perl") || strings.Contains(t, "binary") ||
		strings.Contains(t, "exec") || strings.Contains(t, "cmd") {
		return true
	}
	return false
}

func forbiddenTemplateKey(key string) bool {
	k := strings.ToLower(strings.TrimSpace(key))
	if _, ok := forbiddenTemplateKeys[k]; ok {
		return true
	}
	if strings.Contains(k, "interactsh") || strings.Contains(k, "javascript") ||
		strings.Contains(k, "oast") {
		return true
	}
	return false
}

func walkTemplateYAML(n *yaml.Node, atRootMapping bool) error {
	if n == nil {
		return nil
	}
	if forbiddenYAMLTag(n.Tag) {
		return fmt.Errorf("kp-template-scan: tag YAML recusada %q (constructo não está na allowlist)", n.Tag)
	}
	switch n.Kind {
	case yaml.DocumentNode, yaml.SequenceNode:
		for _, c := range n.Content {
			root := atRootMapping && n.Kind == yaml.DocumentNode
			if err := walkTemplateYAML(c, root); err != nil {
				return err
			}
		}
	case yaml.MappingNode:
		if len(n.Content)%2 != 0 {
			return fmt.Errorf("kp-template-scan: mapping YAML malformado")
		}
		for i := 0; i < len(n.Content); i += 2 {
			k := n.Content[i]
			v := n.Content[i+1]
			key := strings.ToLower(strings.TrimSpace(k.Value))
			if atRootMapping {
				if _, ok := allowedTemplateRootKeys[key]; !ok {
					return fmt.Errorf("kp-template-scan: chave de topo recusada %q (allowlist estrutural; sem exec/code/network extra)", k.Value)
				}
			}
			if forbiddenTemplateKey(key) {
				return fmt.Errorf("kp-template-scan: constructo YAML recusado %q (safetensors-not-pickle: sem motor executável)", k.Value)
			}
			if err := walkTemplateYAML(v, false); err != nil {
				return err
			}
		}
	case yaml.ScalarNode:
		if domainHitsExfilNeedle(n.Value) {
			return fmt.Errorf("kp-template-scan: template contém indicador OAST/interactsh")
		}
	case yaml.AliasNode:
		return walkTemplateYAML(n.Alias, false)
	}
	return nil
}

func validateTemplateFile(path, scanTarget string) error {
	b, err := os.ReadFile(path) //#nosec G304 -- path under KP-controlled pinned templates dir (never downloaded); tshark fixed BPF + KP iface
	if err != nil {
		return fmt.Errorf("kp-template-scan: não leu template %s: %w", path, err)
	}
	var doc yaml.Node
	if err := yaml.Unmarshal(b, &doc); err != nil {
		return fmt.Errorf("kp-template-scan: YAML inválido em %s: %w", path, err)
	}
	if err := walkTemplateYAML(&doc, true); err != nil {
		return fmt.Errorf("%s: %w", path, err)
	}
	if scanTarget != "" {
		if err := validateTemplateDestinations(b, scanTarget); err != nil {
			return fmt.Errorf("%s: %w", path, err)
		}
	}
	return nil
}

func validateTemplateDir(dir, scanTarget string) error {
	var first error
	err := filepath.Walk(dir, func(path string, info os.FileInfo, err error) error { //#nosec G703 -- path under KP-controlled pinned templates dir (never downloaded); tshark fixed BPF + KP iface
		if err != nil || info.IsDir() {
			return nil
		}
		low := strings.ToLower(info.Name())
		if !strings.HasSuffix(low, ".yaml") && !strings.HasSuffix(low, ".yml") {
			return nil
		}
		if vErr := validateTemplateFile(path, scanTarget); vErr != nil && first == nil {
			first = vErr
		}
		return nil
	})
	if err != nil {
		return err
	}
	return first
}
