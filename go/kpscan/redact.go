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

// installDir is the absolute directory of the running binary. A bare argv0
// (called by name) counts only where PATH finds it: exec.LookPath returns an
// error for a match relative to the current directory (#457).
func installDir(argv0 string) string {
	if argv0 == "" || filepath.Base(argv0) == argv0 {
		p, err := exec.LookPath(argv0)
		if err != nil {
			return ""
		}
		argv0 = p
	}
	abs, err := filepath.Abs(filepath.Dir(argv0))
	if err != nil {
		return ""
	}
	return abs
}

// RepoRoot returns "" when argv0 does not identify an install directory. The
// caller must refuse it: joining "" would yield a path relative to the cwd.
func RepoRoot(argv0 string) string {
	abs := installDir(argv0)
	if abs == "" {
		return ""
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
	dir := installDir(argv0)
	if dir == "" {
		return "", fmt.Errorf("%s: ERRO: kp-redact ausente no PATH e raiz de instalação não identificada por %q — abortando", tool, argv0)
	}
	cand := filepath.Join(dir, "kp-redact")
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
