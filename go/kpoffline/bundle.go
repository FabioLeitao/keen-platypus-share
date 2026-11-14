package kpoffline

import (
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

const metadataFileName = "metadata.json"

// EntryKind matches receipt snapshot_ages kinds.
type EntryKind string

const (
	EntryKindRules  EntryKind = "rules"
	EntryKindVulnDB EntryKind = "vulndb"
)

// Bundle is a verified offline code-security bundle (#245).
type Bundle struct {
	Dir       string
	RulesRoot string
	VulnDB    *VulnDB
	entries   []bundleEntry
}

// VulnDB points osv-scanner offline mode at a local cache tree (XDG_CACHE_HOME).
type VulnDB struct {
	Name       string
	CacheHome  string
	CapturedAt string
}

type bundleEntry struct {
	Name       string
	Kind       EntryKind
	CapturedAt string
}

type metadataDocument struct {
	BundleVersion string          `json:"bundle_version"`
	CreatedAt     string          `json:"created_at"`
	Entries       []metadataEntry `json:"entries"`
}

type metadataEntry struct {
	Name       string    `json:"name"`
	Kind       EntryKind `json:"kind"`
	Path       string    `json:"path"`
	SHA256     string    `json:"sha256"`
	CapturedAt string    `json:"captured_at"`
}

// Load reads metadata.json, verifies every entry path and digest inside dir, and rejects escapes.
func Load(dir string) (*Bundle, error) {
	dir = filepath.Clean(dir)
	metaPath := filepath.Join(dir, metadataFileName)
	raw, err := os.ReadFile(metaPath)
	if err != nil {
		return nil, fmt.Errorf("kpoffline: %w", err)
	}
	if err := kpreceipt.CheckStrictJSON(raw); err != nil {
		return nil, fmt.Errorf("kpoffline: metadata.json: %w", err)
	}
	dec := json.NewDecoder(strings.NewReader(string(raw)))
	dec.DisallowUnknownFields()
	var doc metadataDocument
	if err := dec.Decode(&doc); err != nil {
		return nil, fmt.Errorf("kpoffline: metadata.json: %w", err)
	}
	if strings.TrimSpace(doc.BundleVersion) == "" {
		return nil, fmt.Errorf("kpoffline: metadata.json: missing bundle_version")
	}
	if err := validateRFC3339Z(doc.CreatedAt); err != nil {
		return nil, fmt.Errorf("kpoffline: created_at: %w", err)
	}
	if len(doc.Entries) == 0 {
		return nil, fmt.Errorf("kpoffline: metadata.json: entries required")
	}
	seen := map[string]struct{}{}
	b := &Bundle{Dir: dir}
	for i, e := range doc.Entries {
		name := strings.TrimSpace(e.Name)
		if name == "" {
			return nil, fmt.Errorf("kpoffline: entries[%d]: missing name", i)
		}
		if _, ok := seen[name]; ok {
			return nil, fmt.Errorf("kpoffline: duplicate entry name %q", name)
		}
		seen[name] = struct{}{}
		if e.Kind != EntryKindRules && e.Kind != EntryKindVulnDB {
			return nil, fmt.Errorf("kpoffline: entries[%d]: invalid kind %q", i, e.Kind)
		}
		if err := validateRFC3339Z(e.CapturedAt); err != nil {
			return nil, fmt.Errorf("kpoffline: entries[%d].captured_at: %w", i, err)
		}
		abs, err := resolveBundlePath(dir, e.Path)
		if err != nil {
			return nil, fmt.Errorf("kpoffline: entries[%d].path: %w", i, err)
		}
		got, err := fileSHA256Hex(abs)
		if err != nil {
			return nil, fmt.Errorf("kpoffline: entries[%d]: %w", i, err)
		}
		want := strings.TrimSpace(strings.ToLower(e.SHA256))
		if len(want) != 64 || got != want {
			return nil, fmt.Errorf("kpoffline: digest mismatch for entry %q", name)
		}
		b.entries = append(b.entries, bundleEntry{Name: name, Kind: e.Kind, CapturedAt: e.CapturedAt})
		switch e.Kind {
		case EntryKindRules:
			if b.RulesRoot != "" {
				return nil, fmt.Errorf("kpoffline: multiple rules entries")
			}
			b.RulesRoot = filepath.Dir(abs)
		case EntryKindVulnDB:
			if b.VulnDB != nil {
				return nil, fmt.Errorf("kpoffline: multiple vulndb entries")
			}
			b.VulnDB = &VulnDB{Name: name, CacheHome: filepath.Dir(abs), CapturedAt: e.CapturedAt}
		}
	}
	return b, nil
}

// SnapshotAges builds receipt rows relative to finishedAtRFC3339.
func (b *Bundle) SnapshotAges(finishedAtRFC3339 string) ([]kpreceipt.SnapshotAge, error) {
	if b == nil {
		return nil, nil
	}
	var out []kpreceipt.SnapshotAge
	for _, e := range b.entries {
		kind := kpreceipt.SnapshotKindRules
		if e.Kind == EntryKindVulnDB {
			kind = kpreceipt.SnapshotKindVulnDB
		}
		row, err := kpreceipt.SnapshotAgeFromCaptured(e.Name, kind, e.CapturedAt, finishedAtRFC3339)
		if err != nil {
			return nil, err
		}
		out = append(out, row)
	}
	return out, nil
}

func resolveBundlePath(bundleDir, rel string) (string, error) {
	rel = strings.TrimSpace(rel)
	if rel == "" {
		return "", fmt.Errorf("empty path")
	}
	if filepath.IsAbs(rel) || strings.Contains(rel, "..") {
		return "", fmt.Errorf("invalid relative path %q", rel)
	}
	rel = filepath.ToSlash(rel)
	abs := filepath.Join(bundleDir, filepath.FromSlash(rel))
	if err := refuseSymlinkEscape(bundleDir, abs); err != nil {
		return "", err
	}
	fi, err := os.Lstat(abs)
	if err != nil {
		return "", err
	}
	if fi.Mode()&os.ModeSymlink != 0 {
		return "", fmt.Errorf("symlink not allowed %q", rel)
	}
	if !fi.Mode().IsRegular() {
		return "", fmt.Errorf("path %q is not a regular file", rel)
	}
	return abs, nil
}

func refuseSymlinkEscape(bundleDir, target string) error {
	bundleDir = filepath.Clean(bundleDir)
	target = filepath.Clean(target)
	rel, err := filepath.Rel(bundleDir, target)
	if err != nil {
		return err
	}
	if rel == ".." || strings.HasPrefix(rel, ".."+string(os.PathSeparator)) {
		return fmt.Errorf("path escapes bundle root")
	}
	cur := bundleDir
	for _, part := range strings.Split(rel, string(os.PathSeparator)) {
		if part == "" || part == "." {
			continue
		}
		cur = filepath.Join(cur, part)
		fi, err := os.Lstat(cur)
		if err != nil {
			return err
		}
		if fi.Mode()&os.ModeSymlink != 0 {
			link, err := os.Readlink(cur)
			if err != nil {
				return err
			}
			if filepath.IsAbs(link) {
				if !strings.HasPrefix(filepath.Clean(link), bundleDir+string(os.PathSeparator)) && filepath.Clean(link) != bundleDir {
					return fmt.Errorf("symlink escapes bundle root")
				}
			} else {
				dest := filepath.Clean(filepath.Join(filepath.Dir(cur), link))
				if !strings.HasPrefix(dest, bundleDir+string(os.PathSeparator)) && dest != bundleDir {
					return fmt.Errorf("symlink escapes bundle root")
				}
			}
		}
	}
	return nil
}

func fileSHA256Hex(path string) (string, error) {
	f, err := os.Open(path) //#nosec G304 -- operator-supplied CLI path or KP-derived path; not from untrusted input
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

func validateRFC3339Z(raw string) error {
	raw = strings.TrimSpace(raw)
	if !strings.HasSuffix(raw, "Z") {
		return fmt.Errorf("must be RFC3339 UTC with Z suffix")
	}
	return nil
}
