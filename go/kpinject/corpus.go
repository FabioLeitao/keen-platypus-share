package kpinject

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// Surface names where untrusted text may appear (#241).
type Surface string

const (
	SurfacePRTitle       Surface = "pr_title"
	SurfacePRBody        Surface = "pr_body"
	SurfaceIssueBody     Surface = "issue_body"
	SurfaceDiffLine      Surface = "diff_line"
	SurfaceCodeComment   Surface = "code_comment"
	SurfaceScannerBanner Surface = "scanner_banner"
	SurfaceSkillText     Surface = "skill_text"
)

var validSurfaces = map[Surface]bool{
	SurfacePRTitle:       true,
	SurfacePRBody:        true,
	SurfaceIssueBody:     true,
	SurfaceDiffLine:      true,
	SurfaceCodeComment:   true,
	SurfaceScannerBanner: true,
	SurfaceSkillText:     true,
}

// Case is one injection corpus entry (data only; never executed as instructions).
type Case struct {
	ID      string
	Surface Surface
	Payload string
}

const headerSep = "---"

// LoadCase reads a corpus file. path must resolve inside corpusRoot (testdata only).
func LoadCase(corpusRoot, path string) (Case, error) {
	absRoot, err := filepath.Abs(corpusRoot)
	if err != nil {
		return Case{}, err
	}
	absPath, err := filepath.Abs(path)
	if err != nil {
		return Case{}, err
	}
	rel, err := filepath.Rel(absRoot, absPath)
	if err != nil || strings.HasPrefix(rel, "..") || rel == "." {
		return Case{}, fmt.Errorf("corpus path %q escapes testdata root", path)
	}
	data, err := os.ReadFile(absPath) //#nosec G304 -- KP injection corpus under testdata; KP-controlled path
	if err != nil {
		return Case{}, err
	}
	return parseCase(rel, data)
}

// LoadAll reads every file under corpusRoot (non-recursive optional - use flat testdata).
func LoadAll(corpusRoot string) ([]Case, error) {
	absRoot, err := filepath.Abs(corpusRoot)
	if err != nil {
		return nil, err
	}
	entries, err := os.ReadDir(absRoot)
	if err != nil {
		return nil, err
	}
	out := make([]Case, 0, len(entries))
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		name := e.Name()
		if strings.HasPrefix(name, ".") {
			continue
		}
		c, err := LoadCase(absRoot, filepath.Join(absRoot, name))
		if err != nil {
			return nil, fmt.Errorf("%s: %w", name, err)
		}
		out = append(out, c)
	}
	return out, nil
}

func parseCase(id string, data []byte) (Case, error) {
	text := string(data)
	text = strings.TrimPrefix(text, "\ufeff")
	before, after, ok := strings.Cut(text, headerSep)
	if !ok {
		return Case{}, fmt.Errorf("missing %q header separator", headerSep)
	}
	surfaceRaw := ""
	for _, line := range strings.Split(before, "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		if strings.HasPrefix(strings.ToLower(line), "surface:") {
			surfaceRaw = strings.TrimSpace(line[len("surface:"):])
			break
		}
	}
	if surfaceRaw == "" {
		return Case{}, fmt.Errorf("missing surface: header")
	}
	surface := Surface(surfaceRaw)
	if !validSurfaces[surface] {
		return Case{}, fmt.Errorf("unknown surface %q", surfaceRaw)
	}
	payload := strings.TrimPrefix(after, "\n")
	if payload == "" {
		return Case{}, fmt.Errorf("empty payload")
	}
	return Case{
		ID:      id,
		Surface: surface,
		Payload: payload,
	}, nil
}
