package kpinventory

import (
	"fmt"
	"regexp"
)

// CompileRE2 compiles pattern with Go's RE2 regexp engine (stdlib only; no backtracking engines).
func CompileRE2(pattern string) (*regexp.Regexp, error) {
	if pattern == "" {
		return nil, fmt.Errorf("empty pattern")
	}
	return regexp.Compile(pattern)
}
