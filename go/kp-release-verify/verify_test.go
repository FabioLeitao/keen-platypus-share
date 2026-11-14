package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"testing"
)

func TestVerifyInstallDir_tamperedSBOM(t *testing.T) {
	root := sharedFixtureRoot(t)
	tmp := t.TempDir()
	if err := copyDir(root, tmp); err != nil {
		t.Fatal(err)
	}
	sbom := filepath.Join(tmp, "sbom", "sbom-application.cdx.json")
	if err := os.WriteFile(sbom, []byte("tampered\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	prov := filepath.Join(tmp, "provenance", "local-provenance.json")
	if err := VerifyInstallDir(tmp, prov); err == nil {
		t.Fatal("expected digest mismatch")
	}
}

func TestVerifyInstallDir_missingSubject(t *testing.T) {
	root := sharedFixtureRoot(t)
	tmp := t.TempDir()
	if err := copyDir(root, tmp); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(filepath.Join(tmp, "bin", "sample-subject")); err != nil {
		t.Fatal(err)
	}
	prov := filepath.Join(tmp, "provenance", "local-provenance.json")
	if err := VerifyInstallDir(tmp, prov); err == nil {
		t.Fatal("expected missing subject error")
	}
}

func TestVerifyInstallDir_okSharedFixture(t *testing.T) {
	root := sharedFixtureRoot(t)
	prov := filepath.Join(root, "provenance", "local-provenance.json")
	if err := VerifyInstallDir(root, prov); err != nil {
		t.Fatal(err)
	}
}

func TestVerifyInstallDir_rejectsSymlinkSubject(t *testing.T) {
	tmp := copyFixtureToTemp(t)
	subject := filepath.Join(tmp, "bin", "sample-subject")
	if err := os.Remove(subject); err != nil {
		t.Fatal(err)
	}
	target := filepath.Join(tmp, "sbom", "sbom-application.cdx.json")
	if err := os.Symlink(target, subject); err != nil {
		t.Fatal(err)
	}
	prov := filepath.Join(tmp, "provenance", "local-provenance.json")
	err := VerifyInstallDir(tmp, prov)
	if err == nil {
		t.Fatal("expected symlink refusal")
	}
	if !strings.Contains(err.Error(), "symlink") {
		t.Fatalf("error %v", err)
	}
}

func TestVerifyInstallDir_rejectsFIFOSubject(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("FIFO subject tests require Unix")
	}
	tmp := copyFixtureToTemp(t)
	subject := filepath.Join(tmp, "bin", "sample-subject")
	if err := os.Remove(subject); err != nil {
		t.Fatal(err)
	}
	if err := syscall.Mkfifo(subject, 0o666); err != nil {
		t.Fatal(err)
	}
	prov := filepath.Join(tmp, "provenance", "local-provenance.json")
	err := VerifyInstallDir(tmp, prov)
	if err == nil {
		t.Fatal("expected FIFO refusal")
	}
	if !strings.Contains(err.Error(), "regular file") {
		t.Fatalf("error %v", err)
	}
}

func TestVerifyInstallDir_rejectsUnknownProvenanceField(t *testing.T) {
	tmp := copyFixtureToTemp(t)
	prov := filepath.Join(tmp, "provenance", "local-provenance.json")
	doc, err := readProvenanceDoc(prov)
	if err != nil {
		t.Fatal(err)
	}
	doc["unexpected_field"] = true
	if err := writeProvenanceDoc(prov, doc); err != nil {
		t.Fatal(err)
	}
	if err := VerifyInstallDir(tmp, prov); err == nil {
		t.Fatal("expected unknown field error")
	}
}

func TestVerifyInstallDir_rejectsDuplicateProvenanceKey(t *testing.T) {
	tmp := copyFixtureToTemp(t)
	prov := filepath.Join(tmp, "provenance", "local-provenance.json")
	raw, err := os.ReadFile(prov)
	if err != nil {
		t.Fatal(err)
	}
	// Inject a duplicate top-level key before the closing brace.
	patched := strings.Replace(string(raw), `"signed_slsa": false`, `"signed_slsa": false, "schema": "duplicate"`, 1)
	if err := os.WriteFile(prov, []byte(patched), 0o644); err != nil {
		t.Fatal(err)
	}
	err = VerifyInstallDir(tmp, prov)
	if err == nil {
		t.Fatal("expected duplicate key error")
	}
	if !strings.Contains(err.Error(), "duplicate") {
		t.Fatalf("error %v", err)
	}
}

func TestVerifyInstallDir_rejectsEmptyArtifacts(t *testing.T) {
	tmp := copyFixtureToTemp(t)
	prov := filepath.Join(tmp, "provenance", "local-provenance.json")
	doc, err := readProvenanceDoc(prov)
	if err != nil {
		t.Fatal(err)
	}
	doc["artifacts"] = []any{}
	if err := writeProvenanceDoc(prov, doc); err != nil {
		t.Fatal(err)
	}
	err = VerifyInstallDir(tmp, prov)
	if err == nil {
		t.Fatal("expected empty artifacts error")
	}
	if !strings.Contains(err.Error(), "artifact") {
		t.Fatalf("error %v", err)
	}
}

func TestVerifyInstallDir_acceptsDoubleDotInFilename(t *testing.T) {
	tmp := copyFixtureToTemp(t)
	name := "a..b"
	content := []byte("kp-release-verify a..b fixture\n")
	path := filepath.Join(tmp, "bin", name)
	if err := os.WriteFile(path, content, 0o644); err != nil {
		t.Fatal(err)
	}
	sum, err := fileSHA256Hex(path)
	if err != nil {
		t.Fatal(err)
	}
	prov := filepath.Join(tmp, "provenance", "local-provenance.json")
	doc, err := readProvenanceDoc(prov)
	if err != nil {
		t.Fatal(err)
	}
	arts, ok := doc["artifacts"].([]any)
	if !ok || len(arts) == 0 {
		t.Fatal("artifacts")
	}
	art, ok := arts[0].(map[string]any)
	if !ok {
		t.Fatal("artifact map")
	}
	art["path_role"] = "bin/" + name
	art["sha256"] = sum
	if err := writeProvenanceDoc(prov, doc); err != nil {
		t.Fatal(err)
	}
	if err := VerifyInstallDir(tmp, prov); err != nil {
		t.Fatal(err)
	}
}

func TestVerifyInstallDir_rejectsParentSegmentPath(t *testing.T) {
	tmp := copyFixtureToTemp(t)
	prov := filepath.Join(tmp, "provenance", "local-provenance.json")
	doc, err := readProvenanceDoc(prov)
	if err != nil {
		t.Fatal(err)
	}
	arts, ok := doc["artifacts"].([]any)
	if !ok || len(arts) == 0 {
		t.Fatal("artifacts")
	}
	art, ok := arts[0].(map[string]any)
	if !ok {
		t.Fatal("artifact map")
	}
	art["path_role"] = "../sbom/sbom-application.cdx.json"
	if err := writeProvenanceDoc(prov, doc); err != nil {
		t.Fatal(err)
	}
	err = VerifyInstallDir(tmp, prov)
	if err == nil {
		t.Fatal("expected parent segment rejection")
	}
	if !strings.Contains(err.Error(), "invalid path") {
		t.Fatalf("error %v", err)
	}
}

func sharedFixtureRoot(t *testing.T) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	return filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", "testdata", "release-verify", "minimal"))
}

func copyFixtureToTemp(t *testing.T) string {
	t.Helper()
	root := sharedFixtureRoot(t)
	tmp := t.TempDir()
	if err := copyDir(root, tmp); err != nil {
		t.Fatal(err)
	}
	return tmp
}

func readProvenanceDoc(path string) (map[string]any, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		return nil, err
	}
	return doc, nil
}

func writeProvenanceDoc(path string, doc map[string]any) error {
	raw, err := json.MarshalIndent(doc, "", "  ")
	if err != nil {
		return err
	}
	raw = append(raw, '\n')
	return os.WriteFile(path, raw, 0o644)
}

func copyDir(src, dst string) error {
	return filepath.WalkDir(src, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(src, path)
		if err != nil {
			return err
		}
		target := filepath.Join(dst, rel)
		if d.IsDir() {
			return os.MkdirAll(target, 0o755)
		}
		data, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
			return err
		}
		return os.WriteFile(target, data, 0o644)
	})
}
