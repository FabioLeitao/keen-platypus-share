package kpprivacy

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

func writeScanConfig(workDir string, targetDirs []string) (configPath string, err error) {
	if len(targetDirs) == 0 {
		return "", fmt.Errorf("kp-privacy: no filesystem targets")
	}
	outDir := filepath.Join(workDir, "out")
	if err := os.MkdirAll(outDir, 0o700); err != nil {
		return "", err
	}
	dbPath := filepath.Join(workDir, "audit_results.db")
	var b strings.Builder
	b.WriteString("report:\n")
	b.WriteString("  output_dir: ")
	writeYAMLString(&b, outDir)
	b.WriteString("\nsqlite:\n")
	b.WriteString("  path: ")
	writeYAMLString(&b, dbPath)
	b.WriteString("\nmax_workers: 1\n")
	b.WriteString("targets:\n")
	for i, dir := range targetDirs {
		b.WriteString(fmt.Sprintf("  - name: kp-scope-%d\n", i))
		b.WriteString("    type: filesystem\n")
		b.WriteString("    path: ")
		writeYAMLString(&b, dir)
		b.WriteString("\n    file_scan:\n")
		b.WriteString("      extensions: [\".csv\", \".json\", \".sql\", \".log\", \".txt\"]\n")
	}
	configPath = filepath.Join(workDir, "config.yaml")
	if err := os.WriteFile(configPath, []byte(b.String()), 0o600); err != nil {
		return "", err
	}
	return configPath, nil
}

func writeYAMLString(b *strings.Builder, s string) {
	if strings.ContainsAny(s, ":#\"'\\") || strings.Contains(s, "\n") {
		b.WriteByte('"')
		b.WriteString(strings.ReplaceAll(s, "\"", "\\\""))
		b.WriteByte('"')
		return
	}
	b.WriteString(s)
}
