package kpinventory

import (
	"io"
	"os"
	"path/filepath"
	"unicode/utf8"
)

// ReadTextFile returns an inventoried file's content. ok is false when the file is unreadable,
// is not UTF-8, or is larger than MaxFileReadBytes.
func ReadTextFile(root, rel string) (data []byte, ok bool) {
	return readSniffUTF8(root, rel)
}

// readSniffUTF8 reads up to MaxFileReadBytes for content sniffing (LF-normalized checks use raw bytes).
func readSniffUTF8(root, rel string) ([]byte, bool) {
	rootAbs, err := filepath.Abs(filepath.Clean(root))
	if err != nil {
		return nil, false
	}
	path := filepath.Join(rootAbs, filepath.FromSlash(rel))
	f, err := os.Open(path) //#nosec G304 -- path from walking the operator-specified scan target; file content handled as untrusted data downstream
	if err != nil {
		return nil, false
	}
	defer f.Close()
	data, truncated, err := readFileCapped(f)
	if err != nil || truncated {
		return nil, false
	}
	if !utf8.Valid(data) {
		return nil, false
	}
	return data, true
}

func readFileCapped(f *os.File) ([]byte, bool, error) {
	limited := io.LimitReader(f, int64(MaxFileReadBytes)+1)
	data, err := io.ReadAll(limited)
	if err != nil {
		return nil, false, err
	}
	if len(data) > MaxFileReadBytes {
		return data[:MaxFileReadBytes], true, nil
	}
	return data, false, nil
}
