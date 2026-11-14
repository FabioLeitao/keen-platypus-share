package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const schemaLocalProvenance = "keen-platypus.local-provenance.v1"

var forbiddenSubstrings = []string{
	"sample_value",
	"BEGIN PRIVATE",
	"/home/",
	"C:\\Users\\",
	"/Users/",
}

type localProvenance struct {
	Schema         string               `json:"schema"`
	SourceCommit   string               `json:"source_commit"`
	Version        string               `json:"version"`
	Toolchain      map[string]string    `json:"toolchain"`
	WorkflowInputs workflowInputs       `json:"workflow_inputs"`
	Artifacts      []provenanceArtifact `json:"artifacts"`
	SBOM           sbomBlock            `json:"sbom"`
	Attestation    attestationBlock     `json:"attestation"`
	SignedSLSA     bool                 `json:"signed_slsa"`
	Privacy        string               `json:"privacy"`
}

type workflowInputs struct {
	Recorded bool              `json:"recorded"`
	Github   map[string]string `json:"github"`
}

type attestationBlock struct {
	Status string `json:"status"`
	Kind   string `json:"kind"`
	Reason string `json:"reason"`
}

type provenanceArtifact struct {
	PathRole string `json:"path_role"`
	Present  bool   `json:"present"`
	SHA256   string `json:"sha256"`
}

type sbomBlock struct {
	Application sbomRef `json:"application"`
	Runtime     sbomRef `json:"runtime"`
}

type sbomRef struct {
	Path   string `json:"path"`
	SHA256 string `json:"sha256"`
}

// VerifyInstallDir checks release artifacts under installDir against provenanceJSON.
// No network; provenance and files are untrusted input.
func VerifyInstallDir(installDir, provenancePath string) error {
	installDir = filepath.Clean(installDir)
	raw, err := os.ReadFile(provenancePath) //#nosec G304,G703 -- operator-supplied CLI release-artifact path (provenance/subject); not from untrusted input
	if err != nil {
		return fmt.Errorf("kp-release-verify: provenance: %w", err)
	}
	if err := checkForbidden(raw); err != nil {
		return err
	}
	doc, err := parseLocalProvenance(raw)
	if err != nil {
		return err
	}
	if doc.Schema != schemaLocalProvenance {
		return fmt.Errorf("kp-release-verify: unknown schema %q", doc.Schema)
	}
	if doc.SignedSLSA {
		return fmt.Errorf("kp-release-verify: local provenance must not set signed_slsa true")
	}
	if len(doc.Artifacts) == 0 {
		return fmt.Errorf("kp-release-verify: artifacts: at least one artifact required")
	}
	if err := verifyDigestFile(installDir, doc.SBOM.Application.Path, doc.SBOM.Application.SHA256, "application SBOM"); err != nil {
		return err
	}
	if err := verifyDigestFile(installDir, doc.SBOM.Runtime.Path, doc.SBOM.Runtime.SHA256, "runtime SBOM"); err != nil {
		return err
	}
	for i, art := range doc.Artifacts {
		if strings.TrimSpace(art.PathRole) == "" {
			return fmt.Errorf("kp-release-verify: artifacts[%d]: missing path_role", i)
		}
		if !art.Present {
			return fmt.Errorf("kp-release-verify: listed artifact %q is not present", art.PathRole)
		}
		if err := verifyDigestFile(installDir, art.PathRole, art.SHA256, art.PathRole); err != nil {
			return err
		}
	}
	return nil
}

func parseLocalProvenance(raw []byte) (localProvenance, error) {
	if err := kpreceipt.CheckStrictJSON(raw); err != nil {
		return localProvenance{}, fmt.Errorf("kp-release-verify: provenance JSON: %w", err)
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	var doc localProvenance
	if err := dec.Decode(&doc); err != nil {
		return localProvenance{}, fmt.Errorf("kp-release-verify: provenance JSON: %w", err)
	}
	return doc, nil
}

func checkForbidden(raw []byte) error {
	s := string(raw)
	for _, needle := range forbiddenSubstrings {
		if strings.Contains(s, needle) {
			return fmt.Errorf("kp-release-verify: forbidden substring %q in provenance", needle)
		}
	}
	return nil
}

func verifyDigestFile(installDir, rel, wantHex, label string) error {
	rel = strings.TrimSpace(rel)
	if rel == "" {
		return fmt.Errorf("kp-release-verify: %s: empty path", label)
	}
	relSlash := filepath.ToSlash(rel)
	if filepath.IsAbs(rel) || kpreceipt.PathHasDotDotSegment(relSlash) {
		return fmt.Errorf("kp-release-verify: %s: invalid path %q", label, rel)
	}
	path := filepath.Join(installDir, filepath.FromSlash(rel))
	got, err := fileSHA256Hex(path)
	if err != nil {
		if os.IsNotExist(err) {
			return fmt.Errorf("kp-release-verify: missing subject %q", rel)
		}
		return fmt.Errorf("kp-release-verify: %s: %w", label, err)
	}
	wantHex = strings.TrimSpace(strings.ToLower(wantHex))
	if len(wantHex) != 64 {
		return fmt.Errorf("kp-release-verify: %s: invalid digest length", label)
	}
	if got != wantHex {
		return fmt.Errorf("kp-release-verify: digest mismatch for %q", rel)
	}
	return nil
}

func fileSHA256Hex(path string) (string, error) {
	fi, err := os.Lstat(path) //#nosec G703 -- operator-supplied CLI release-artifact path (provenance/subject); not from untrusted input
	if err != nil {
		return "", err
	}
	if fi.Mode()&os.ModeSymlink != 0 {
		return "", fmt.Errorf("symlink not allowed")
	}
	if fi.IsDir() {
		return "", fmt.Errorf("directory not allowed")
	}
	if !fi.Mode().IsRegular() {
		return "", fmt.Errorf("not a regular file")
	}
	f, err := os.Open(path) //#nosec G304,G703 -- operator-supplied CLI release-artifact path (provenance/subject); not from untrusted input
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
