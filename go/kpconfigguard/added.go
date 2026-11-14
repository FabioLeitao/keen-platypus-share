package kpconfigguard

import (
	"strconv"
	"strings"
)

// ParseUnifiedAdded reads a unified diff and returns lines that start with '+'.
// A hunk header of the form @@ -old +start,count @@ sets the next line number.
func ParseUnifiedAdded(diff string) []AddedLine {
	var out []AddedLine
	path := ""
	next := 0
	for _, line := range strings.Split(diff, "\n") {
		switch {
		case strings.HasPrefix(line, "diff --git "):
			path = ""
		case strings.HasPrefix(line, "+++ "):
			name := strings.TrimPrefix(line, "+++ ")
			if name == "/dev/null" {
				path = ""
				continue
			}
			path = strings.TrimPrefix(name, "b/")
		case strings.HasPrefix(line, "@@ "):
			next = hunkNewStart(line)
		case path != "" && strings.HasPrefix(line, "+") && !strings.HasPrefix(line, "+++"):
			out = append(out, AddedLine{Path: path, Line: next, Text: line[1:]})
			next++
		}
	}
	return out
}

func hunkNewStart(header string) int {
	plus := strings.Index(header, "+")
	if plus < 0 {
		return 0
	}
	rest := header[plus+1:]
	if sp := strings.IndexByte(rest, ' '); sp >= 0 {
		rest = rest[:sp]
	}
	if comma := strings.IndexByte(rest, ','); comma >= 0 {
		rest = rest[:comma]
	}
	n, err := strconv.Atoi(rest)
	if err != nil {
		return 0
	}
	return n
}
