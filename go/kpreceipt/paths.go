package kpreceipt

import (
	"fmt"
	"strings"
)

// isAbsoluteToolPath reports whether tools[].path is absolute using OS-independent rules (P6/P11).
// Absolute: POSIX leading "/", Windows drive (X:\ or X:/), or UNC (\\).
func isAbsoluteToolPath(path string) bool {
	if path == "" {
		return false
	}
	if strings.HasPrefix(path, "/") {
		return true
	}
	if strings.HasPrefix(path, "\\\\") {
		return true
	}
	return hasWindowsDrivePrefix(path)
}

func hasWindowsDrivePrefix(path string) bool {
	if len(path) < 3 || path[1] != ':' {
		return false
	}
	r := path[0]
	if (r < 'a' || r > 'z') && (r < 'A' || r > 'Z') {
		return false
	}
	return path[2] == '\\' || path[2] == '/'
}

func pathHasDotDotSegment(path string) bool {
	for _, seg := range strings.Split(path, "/") {
		if seg == ".." {
			return true
		}
	}
	return false
}

// PathHasDotDotSegment reports whether a slash-separated path contains a .. segment (#273 C5).
func PathHasDotDotSegment(path string) bool {
	return pathHasDotDotSegment(path)
}

func pathHasDotDotAny(path string) bool {
	if pathHasDotDotSegment(path) {
		return true
	}
	for _, seg := range strings.Split(path, "\\") {
		if seg == ".." {
			return true
		}
	}
	return false
}

// ValidateRepoRelativeLocationPath enforces repo-relative finding path rules (schema parity).
func ValidateRepoRelativeLocationPath(path string) error {
	return validateRepoRelativeLocationPath(path)
}

// locationPathSchemaPattern is kp-finding.v1.schema.json location.path (parity-tested).
const locationPathSchemaPattern = `^(?!/)(?!.*/$)(?!.*//)(?!.*\\)(?![A-Za-z]:/)(?!(.*/)?\.\.(/|$))(?!.*/\.(/|$))([^/]+)(/[^/]+)*$`

func validateRepoRelativeLocationPath(path string) error {
	if strings.HasPrefix(path, "/") {
		return fmt.Errorf("must be repo-relative")
	}
	if strings.Contains(path, "\\") {
		return fmt.Errorf("must not contain backslash")
	}
	if hasWindowsDrivePrefix(path) {
		return fmt.Errorf("must not use a drive-letter path")
	}
	if pathHasDotDotSegment(path) {
		return fmt.Errorf("must not contain .. segment")
	}
	if err := validateCanonicalSlashPath(path); err != nil {
		return err
	}
	return nil
}

func validateCanonicalSlashPath(path string) error {
	if strings.HasSuffix(path, "/") {
		return fmt.Errorf("must not end with /")
	}
	if strings.Contains(path, "//") {
		return fmt.Errorf("must not contain empty segment")
	}
	for _, seg := range strings.Split(path, "/") {
		if seg == "." {
			return fmt.Errorf("must not contain . segment")
		}
	}
	return nil
}

func validateCanonicalToolPath(path string) error {
	if err := checkToolPathHygiene("tools[].path", path); err != nil {
		return err
	}
	if pathHasDotDotAny(path) {
		return fmt.Errorf("must not contain .. segment")
	}
	if toolPathIsRootOnly(path) {
		return fmt.Errorf("must name a file, not a directory root")
	}
	if toolPathHasTrailingSep(path) {
		return fmt.Errorf("must not end with path separator")
	}
	if err := toolPathNoEmptySegment(path); err != nil {
		return err
	}
	return nil
}

func toolPathHasTrailingSep(path string) bool {
	return strings.HasSuffix(path, "/") || strings.HasSuffix(path, "\\")
}

func toolPathIsRootOnly(path string) bool {
	if path == "/" {
		return true
	}
	if len(path) == 3 && hasWindowsDrivePrefix(path) {
		return true
	}
	if strings.HasPrefix(path, "\\\\") {
		rest := strings.TrimPrefix(path, "\\\\")
		segs := strings.Split(rest, "\\")
		if len(segs) == 2 && segs[0] != "" && segs[1] != "" {
			return true
		}
	}
	return false
}

func toolPathNoEmptySegment(path string) error {
	if strings.HasPrefix(path, "\\\\") {
		rest := path[2:]
		if rest == "" {
			return fmt.Errorf("must not contain empty segment")
		}
		for _, seg := range strings.Split(rest, "\\") {
			if seg == "" {
				return fmt.Errorf("must not contain empty segment")
			}
		}
		return nil
	}
	if strings.Contains(path, "/") {
		segs := strings.Split(path, "/")
		for i, seg := range segs {
			if seg == "" && i > 0 {
				return fmt.Errorf("must not contain empty segment")
			}
		}
	}
	if strings.Contains(path, "\\") {
		rest := path
		if hasWindowsDrivePrefix(path) {
			rest = path[3:]
		}
		for _, seg := range strings.Split(rest, "\\") {
			if seg == "" {
				return fmt.Errorf("must not contain empty segment")
			}
		}
	}
	return nil
}
