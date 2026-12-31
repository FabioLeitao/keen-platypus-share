package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"
)

type nucleiLock struct {
	Tool    string            `json:"tool"`
	Version string            `json:"version"`
	SHA256  map[string]string `json:"sha256"`
}

func loadNucleiLock(path string) (nucleiLock, error) {
	var lock nucleiLock
	b, err := os.ReadFile(path) //#nosec G703,G304 -- path under KP-controlled pinned templates dir (never downloaded); tshark fixed BPF + KP iface
	if err != nil {
		return lock, err
	}
	err = json.Unmarshal(b, &lock)
	return lock, err
}

func fileSHA256(path string) (string, error) {
	f, err := os.Open(path) //#nosec G703,G304 -- path under KP-controlled pinned templates dir (never downloaded); tshark fixed BPF + KP iface
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

// nucleiBinFromEnv é KP_TEMPLATE_SCAN_NUCLEI_BIN: ausente ("") ou o caminho absoluto de um
// arquivo executável, mesma regra do envAbsPath do kp-striker (#457).
func nucleiBinFromEnv() (string, error) {
	const name = "KP_TEMPLATE_SCAN_NUCLEI_BIN"
	v := strings.TrimSpace(os.Getenv(name))
	if v == "" {
		return "", nil
	}
	if !filepath.IsAbs(v) {
		return "", fmt.Errorf("%s deve ser um caminho absoluto: %q", name, v)
	}
	st, err := os.Stat(v) //#nosec G703 -- operator-named absolute path; only its mode is read here
	if err != nil {
		return "", fmt.Errorf("%s: %w", name, err)
	}
	if !st.Mode().IsRegular() || (runtime.GOOS != "windows" && st.Mode().Perm()&0o111 == 0) {
		return "", fmt.Errorf("%s não é um arquivo executável: %q", name, v)
	}
	return filepath.Clean(v), nil
}

func verifyNucleiPin(bin, lockPath string) error {
	if os.Getenv("KP_TEMPLATE_SCAN_SKIP_BIN_PIN") == "1" {
		fmt.Fprintln(os.Stderr, "kp-template-scan: AVISO — pin do binario nuclei DESLIGADO por KP_TEMPLATE_SCAN_SKIP_BIN_PIN=1")
		return nil
	}
	lock, err := loadNucleiLock(lockPath)
	if err != nil {
		return fmt.Errorf("kp-template-scan: nuclei.lock ilegível (%s): %w", lockPath, err)
	}
	key := runtime.GOOS + "/" + runtime.GOARCH
	want := strings.TrimSpace(lock.SHA256[key])
	if want == "" {
		return fmt.Errorf("kp-template-scan: nuclei.lock sem sha256 para %s — recuse scan (não baixar binário; grave o pin após sha256sum)", key)
	}
	got, err := fileSHA256(bin)
	if err != nil {
		return fmt.Errorf("kp-template-scan: não foi possível hashear %s: %w", bin, err)
	}
	if !strings.EqualFold(got, want) {
		return fmt.Errorf("kp-template-scan: checksum nuclei divergente (got=%s want=%s version=%s); o pin é o sha256 do binário oficial do release e um build local nunca bate", got, want, lock.Version)
	}
	return nil
}

func countTemplateYAML(dir string) int {
	n := 0
	_ = filepath.Walk(dir, func(path string, info os.FileInfo, err error) error { //#nosec G703 -- path under KP-controlled pinned templates dir (never downloaded); tshark fixed BPF + KP iface
		if err != nil || info.IsDir() {
			return nil
		}
		low := strings.ToLower(info.Name())
		if strings.HasSuffix(low, ".yaml") || strings.HasSuffix(low, ".yml") {
			n++
		}
		return nil
	})
	return n
}
