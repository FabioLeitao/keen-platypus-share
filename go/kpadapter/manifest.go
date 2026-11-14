package kpadapter

import (
	"bufio"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

const rulesManifestName = "MANIFEST.sha256"

// VerifyRulesManifest checks rules/MANIFEST.sha256 against files under rules/ (#232).
func VerifyRulesManifest(rulesRoot string) error {
	return verifyRulesManifest(rulesRoot)
}

// verifyRulesManifest checks rules/MANIFEST.sha256 against files under rules/ (#232).
// Fail closed on missing entries, hash mismatch, or unlisted files under rules/semgrep/.
func verifyRulesManifest(rulesRoot string) error {
	manifestPath := filepath.Join(rulesRoot, rulesManifestName)
	data, err := os.ReadFile(manifestPath) //#nosec G304 -- manifestPath is under the KP install rules dir, not user input
	if err != nil {
		return fmt.Errorf("kp-adapter: rules manifest: %w", err)
	}
	listed := map[string]struct{}{}
	scanner := bufio.NewScanner(strings.NewReader(string(data)))
	lineNo := 0
	for scanner.Scan() {
		lineNo++
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		hashHex, rel, ok := strings.Cut(line, "  ")
		if !ok {
			return fmt.Errorf("kp-adapter: rules manifest line %d: invalid format", lineNo)
		}
		hashHex = strings.TrimSpace(hashHex)
		rel = strings.TrimSpace(rel)
		if len(hashHex) != 64 {
			return fmt.Errorf("kp-adapter: rules manifest line %d: hash length", lineNo)
		}
		if strings.Contains(rel, "..") || filepath.IsAbs(rel) {
			return fmt.Errorf("kp-adapter: rules manifest line %d: bad path %q", lineNo, rel)
		}
		filePath := filepath.Join(rulesRoot, filepath.FromSlash(rel))
		sum, err := fileSHA256Hex(filePath)
		if err != nil {
			return fmt.Errorf("kp-adapter: rules manifest %q: %w", rel, err)
		}
		if !strings.EqualFold(sum, hashHex) {
			return fmt.Errorf("kp-adapter: rules manifest hash mismatch for %q", rel)
		}
		listed[rel] = struct{}{}
	}
	if err := scanner.Err(); err != nil {
		return err
	}
	semgrepDir := filepath.Join(rulesRoot, "semgrep")
	if err := ensureSemgrepTreeListed(semgrepDir, rulesRoot, listed); err != nil {
		return err
	}
	return nil
}

func ensureSemgrepTreeListed(semgrepDir, rulesRoot string, listed map[string]struct{}) error {
	return filepath.WalkDir(semgrepDir, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() {
			return nil
		}
		rel, err := filepath.Rel(rulesRoot, path)
		if err != nil {
			return err
		}
		rel = filepath.ToSlash(rel)
		if _, ok := listed[rel]; !ok {
			return fmt.Errorf("kp-adapter: rules file %q not listed in manifest", rel)
		}
		return nil
	})
}
