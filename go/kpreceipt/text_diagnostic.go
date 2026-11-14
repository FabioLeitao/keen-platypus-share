package kpreceipt

import (
	"strings"
	"unicode/utf8"
)

const maxDiagnosticFieldRunes = 120

// boundedDiagnosticIdentifier shortens receipt identifier-class strings for validation errors.
func boundedDiagnosticIdentifier(s string) string {
	return boundedDiagnosticText(s, maxDiagnosticFieldRunes)
}

// boundedDiagnosticPath shortens repo path strings for validation errors.
func boundedDiagnosticPath(s string) string {
	return boundedDiagnosticText(s, maxDiagnosticFieldRunes)
}

func boundedDiagnosticText(s string, maxRunes int) string {
	if maxRunes <= 0 {
		return ""
	}
	if !utf8.ValidString(s) {
		s = strings.ToValidUTF8(s, "?")
	}
	var b strings.Builder
	for _, r := range s {
		if r < 0x20 || r > 0x7e {
			b.WriteByte('?')
			continue
		}
		b.WriteRune(r)
	}
	out := b.String()
	if out == "" {
		return ""
	}
	if utf8.RuneCountInString(out) <= maxRunes {
		return out
	}
	n := 0
	for i := range out {
		if n == maxRunes-1 {
			return out[:i] + "..."
		}
		n++
	}
	return out
}

// SanitizeIdentifierField coerces arbitrary text into printable ASCII for identifier-class receipt fields.
func SanitizeIdentifierField(s string) string {
	s = strings.TrimSpace(s)
	if s == "" {
		return ""
	}
	out := boundedDiagnosticText(s, MaxLenCoverageReason)
	if len(out) > MaxLenCoverageReason {
		out = out[:MaxLenCoverageReason]
	}
	return out
}
