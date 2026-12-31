package baseimage

import (
	"regexp"
	"strings"
)

type instruction struct {
	name  string
	words []string
	line  int // 1-based line where the instruction starts
}

var (
	reEscapeDirective = regexp.MustCompile("(?i)^#\\s*escape\\s*=\\s*([\\\\`])\\s*$")
	reDirective       = regexp.MustCompile(`^#\s*\w+\s*=`)
	reHeredoc         = regexp.MustCompile(`(?:^|\s)\d*<<(-?)["']?([A-Za-z_][\w.]*)["']?`)
)

// parseInstructions splits a Dockerfile into instructions. It joins continuations, drops
// comments and skips heredoc bodies, so text that only looks like FROM is not read as one.
func parseInstructions(src string) []instruction {
	src = strings.TrimPrefix(src, "\ufeff")
	lines := strings.Split(strings.ReplaceAll(src, "\r\n", "\n"), "\n")
	escape := escapeChar(lines)
	var out []instruction
	for i := 0; i < len(lines); i++ {
		if isBlankOrComment(lines[i]) {
			continue
		}
		start := i
		text, more := cutContinuation(lines[i], escape)
		for more && i+1 < len(lines) {
			i++
			if isBlankOrComment(lines[i]) {
				continue
			}
			var part string
			part, more = cutContinuation(lines[i], escape)
			text += part
		}
		words := strings.Fields(text)
		if len(words) == 0 {
			continue
		}
		ins := instruction{name: strings.ToUpper(words[0]), words: words[1:], line: start + 1}
		out = append(out, ins)
		switch ins.name {
		case "RUN", "COPY", "ADD":
			i = skipHeredocs(lines, i, text)
		}
	}
	return out
}

func isBlankOrComment(line string) bool {
	t := strings.TrimSpace(line)
	return t == "" || t[0] == '#'
}

// escapeChar reads the parser directives, which are only valid at the very top.
func escapeChar(lines []string) string {
	for _, line := range lines {
		line = strings.TrimSpace(line)
		if m := reEscapeDirective.FindStringSubmatch(line); m != nil {
			return m[1]
		}
		if !reDirective.MatchString(line) {
			break
		}
	}
	return `\`
}

func cutContinuation(line, escape string) (string, bool) {
	return strings.CutSuffix(strings.TrimRight(line, " \t"), escape)
}

// skipHeredocs returns the index of the last heredoc terminator. When a terminator is missing
// the marker was plain text, and nothing is skipped: hiding a later FROM would be worse.
func skipHeredocs(lines []string, last int, text string) int {
	at := last
	for _, m := range reHeredoc.FindAllStringSubmatch(text, -1) {
		end := -1
		for j := at + 1; j < len(lines); j++ {
			line := lines[j]
			if m[1] == "-" {
				line = strings.TrimLeft(line, "\t")
			}
			if line == m[2] {
				end = j
				break
			}
		}
		if end < 0 {
			return last
		}
		at = end
	}
	return at
}
