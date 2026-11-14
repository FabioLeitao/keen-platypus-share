package kpfilesafe

import (
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// WriteAtomic writes data to path using O_EXCL temp + rename; path must stay within baseDir (#236, #244).
func WriteAtomic(baseDir, path string, data []byte) error {
	if !pathWithinBase(baseDir, path) {
		return fmt.Errorf("kpfilesafe: refuse to write outside base: %s", path)
	}
	if err := refuseSymlinkParents(baseDir, path); err != nil {
		return err
	}
	dir := filepath.Dir(path)
	if err := ensureRegularDirectory(dir); err != nil {
		return err
	}
	if err := refuseWriteTargetDirectory(path); err != nil {
		return err
	}
	tmp, err := tempFileInDir(dir)
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	wrote := false
	defer func() {
		_ = tmp.Close() // cleanup no defer; erro de fechamento do tmp é irrelevante (write/rename já checados)
		if !wrote {
			_ = os.Remove(tmpName) // best-effort cleanup do tmp abandonado
		}
	}()
	if _, err := tmp.Write(data); err != nil {
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	wrote = true
	if err := os.Rename(tmpName, path); err != nil {
		return err
	}
	return nil
}

// PrepareDirectory ensures baseDir exists and is not a symlink.
func PrepareDirectory(baseDir string) error {
	fi, err := os.Lstat(baseDir)
	if err != nil {
		if os.IsNotExist(err) {
			return os.MkdirAll(baseDir, 0o700)
		}
		return err
	}
	if fi.Mode()&os.ModeSymlink != 0 {
		return fmt.Errorf("kpfilesafe: base must not be a symlink")
	}
	if !fi.IsDir() {
		return fmt.Errorf("kpfilesafe: base exists and is not a directory")
	}
	return nil
}

func refuseSymlinkParents(baseDir, path string) error {
	baseDir = filepath.Clean(baseDir)
	path = filepath.Clean(path)
	rel, err := filepath.Rel(baseDir, path)
	if err != nil {
		return fmt.Errorf("kpfilesafe: path outside base")
	}
	segments := splitPathSegments(rel)
	cur := baseDir
	for i := 0; i < len(segments)-1; i++ {
		cur = filepath.Join(cur, segments[i])
		fi, err := os.Lstat(cur)
		if err != nil {
			if os.IsNotExist(err) {
				continue
			}
			return err
		}
		if fi.Mode()&os.ModeSymlink != 0 {
			return fmt.Errorf("kpfilesafe: refuse symlink in path: %s", cur)
		}
		if !fi.IsDir() {
			return fmt.Errorf("kpfilesafe: path blocked by non-directory: %s", cur)
		}
	}
	return nil
}

func splitPathSegments(rel string) []string {
	rel = filepath.ToSlash(rel)
	var segs []string
	for _, p := range strings.Split(rel, "/") {
		if p != "" && p != "." {
			segs = append(segs, p)
		}
	}
	return segs
}

func ensureRegularDirectory(dir string) error {
	fi, err := os.Lstat(dir)
	if err != nil {
		return err
	}
	if fi.Mode()&os.ModeSymlink != 0 {
		return fmt.Errorf("kpfilesafe: refuse symlink directory: %s", dir)
	}
	if !fi.IsDir() {
		return fmt.Errorf("kpfilesafe: parent is not a directory: %s", dir)
	}
	return nil
}

func refuseWriteTargetDirectory(path string) error {
	fi, err := os.Lstat(path)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	if fi.IsDir() {
		return fmt.Errorf("kpfilesafe: refuse to write over directory: %s", path)
	}
	return nil
}

func tempFileInDir(dir string) (*os.File, error) {
	var rnd [16]byte
	if _, err := rand.Read(rnd[:]); err != nil {
		return nil, err
	}
	name := filepath.Join(dir, ".kp-write-"+hex.EncodeToString(rnd[:])+".tmp")
	return os.OpenFile(name, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600) //#nosec G304 -- KP-derived state/output path (XDG_STATE_HOME or CLI --out); operator-private
}

func pathWithinBase(baseDir, path string) bool {
	baseDir = filepath.Clean(baseDir)
	path = filepath.Clean(path)
	rel, err := filepath.Rel(baseDir, path)
	if err != nil {
		return false
	}
	if rel == ".." || stringsHasPrefixDotDot(rel) {
		return false
	}
	return true
}

func stringsHasPrefixDotDot(rel string) bool {
	return rel == ".." || len(rel) >= 3 && rel[:3] == ".."+string(filepath.Separator)
}
