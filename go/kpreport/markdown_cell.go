package kpreport

import (
	"strings"
	"unicode/utf8"
)

// mdCell formats untrusted text for a GFM table cell (#273 B2).
// Content is wrapped in a code span (neutralizes emphasis, links, @, #, :emoji:);
// only pipe characters are backslash-escaped so table parsing stays stable.
func mdCell(s string) string {
	s = mdCellSanitizeControls(s)
	s = mdCellEscapePipes(s)
	return mdCodeSpan(s)
}

func mdCellSanitizeControls(s string) string {
	if s == "" {
		return ""
	}
	var b strings.Builder
	b.Grow(len(s))
	for _, r := range s {
		if r < ' ' || r == 127 {
			b.WriteByte(' ')
			continue
		}
		b.WriteRune(r)
	}
	return strings.TrimSpace(b.String())
}

func mdCellEscapePipes(s string) string {
	if !strings.Contains(s, "|") {
		return s
	}
	return strings.ReplaceAll(s, "|", "\\|")
}

func mdCodeSpan(s string) string {
	run := 0
	max := 0
	for i := 0; i < len(s); {
		if s[i] == '`' {
			run++
			i++
			continue
		}
		if run > max {
			max = run
		}
		run = 0
		_, size := utf8.DecodeRuneInString(s[i:])
		i += size
	}
	if run > max {
		max = run
	}
	fence := strings.Repeat("`", max+1)
	inner := s
	if strings.HasPrefix(inner, "`") {
		inner = " " + inner
	}
	if strings.HasSuffix(inner, "`") {
		inner += " "
	}
	return fence + inner + fence
}
