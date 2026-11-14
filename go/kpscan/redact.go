package kpscan

import (
	"bytes"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

func Which(name string) string {
	p, err := exec.LookPath(name)
	if err != nil {
		return ""
	}
	return p
}

func RepoRoot(argv0 string) string {
	dir := filepath.Dir(argv0)
	abs, err := filepath.Abs(dir)
	if err != nil {
		abs = dir
	}
	cur := abs
	for i := 0; i < 10; i++ {
		if _, err := os.Stat(filepath.Join(cur, "go", "kp-redact", "go.mod")); err == nil {
			return cur
		}
		parent := filepath.Dir(cur)
		if parent == cur {
			break
		}
		cur = parent
	}
	return filepath.Clean(filepath.Join(abs, "..", ".."))
}

func ResolveRedactBin(tool, argv0 string) (string, error) {
	if p := Which("kp-redact"); p != "" {
		if st, err := os.Stat(p); err == nil && !st.IsDir() {
			return p, nil
		}
	}
	cand := filepath.Join(filepath.Dir(argv0), "kp-redact")
	if st, err := os.Stat(cand); err == nil && !st.IsDir() {
		return cand, nil
	}
	cand = filepath.Join(RepoRoot(argv0), "bin", "kp-redact")
	if st, err := os.Stat(cand); err == nil && !st.IsDir() {
		return cand, nil
	}
	return "", fmt.Errorf("%s: ERRO: kp-redact ausente em %s — abortando", tool, cand)
}

func EmitRedacted(redactBin, text string, out io.Writer) error {
	cmd := exec.Command(redactBin)
	cmd.Stdin = strings.NewReader(text)
	if !strings.HasSuffix(text, "\n") {
		cmd.Stdin = strings.NewReader(text + "\n")
	}
	cmd.Stdout = out
	cmd.Stderr = os.Stderr
	return cmd.Run()
}

func RedactBytesPrefixed(redactBin string, raw []byte, prefix string, out io.Writer) error {
	cmd := exec.Command(redactBin)
	cmd.Stdin = bytes.NewReader(raw)
	var buf bytes.Buffer
	cmd.Stdout = &buf
	cmd.Stderr = os.Stderr
	if err := cmd.Run(); err != nil {
		return err
	}
	s := strings.TrimRight(buf.String(), "\n")
	if s == "" {
		return nil
	}
	for _, line := range strings.Split(s, "\n") {
		fmt.Fprintln(out, prefix+line)
	}
	return nil
}
