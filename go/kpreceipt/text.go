package kpreceipt

import (
	"fmt"
	"unicode"
	"unicode/utf8"
)

// checkPlainText rejects Trojan Source / terminal-escape characters in receipt strings.
// When allowNewline is true (free-text fields), only \\n and \\t are allowed among controls.
func checkPlainText(field, s string, allowNewline bool) error {
	if !utf8.ValidString(s) {
		return fmt.Errorf("%s: invalid UTF-8", field)
	}
	for _, r := range s {
		if isForbiddenInvisible(r) {
			return fmt.Errorf("%s: forbidden invisible character U+%04X", field, r)
		}
		if isForbiddenBidi(r) {
			return fmt.Errorf("%s: forbidden bidi control U+%04X", field, r)
		}
		if r == '\u2028' || r == '\u2029' {
			return fmt.Errorf("%s: forbidden line/paragraph separator U+%04X", field, r)
		}
		if isDisallowedControl(r, allowNewline) {
			return fmt.Errorf("%s: forbidden control character U+%04X", field, r)
		}
		if isBidiFormat(r) {
			return fmt.Errorf("%s: forbidden bidi format character U+%04X", field, r)
		}
	}
	return nil
}

func isForbiddenBidi(r rune) bool {
	switch r {
	case '\u202a', '\u202b', '\u202c', '\u202d', '\u202e',
		'\u2066', '\u2067', '\u2068', '\u2069':
		return true
	default:
		return false
	}
}

func isDisallowedControl(r rune, allowNewline bool) bool {
	if allowNewline && (r == '\n' || r == '\t') {
		return false
	}
	if r < 0x20 {
		return true
	}
	if r >= 0x7f && r <= 0x9f {
		return true
	}
	return unicode.IsControl(r)
}

func isBidiFormat(r rune) bool {
	switch r {
	case '\u200e', '\u200f', '\u061c':
		return true
	default:
		return false
	}
}

func checkPrintableASCII(field, s string) error {
	for _, r := range s {
		if r < 0x20 || r > 0x7e {
			return fmt.Errorf("%s: must be printable ASCII (U+0020–U+007E), rejected U+%04X", field, r)
		}
	}
	return nil
}

func checkIdentifierText(field, s string) error {
	if err := checkPrintableASCII(field, s); err != nil {
		return err
	}
	return nil
}

// checkLocationPathText allows non-ASCII letters in repo-relative paths but rejects invisibles and controls.
func checkLocationPathText(field, s string) error {
	if !utf8.ValidString(s) {
		return fmt.Errorf("%s: invalid UTF-8", field)
	}
	for _, r := range s {
		if isForbiddenInvisible(r) {
			return fmt.Errorf("%s: forbidden invisible character U+%04X", field, r)
		}
		if isForbiddenBidi(r) {
			return fmt.Errorf("%s: forbidden bidi control U+%04X", field, r)
		}
		if r == '\u2028' || r == '\u2029' {
			return fmt.Errorf("%s: forbidden line/paragraph separator U+%04X", field, r)
		}
		if isDisallowedControl(r, false) {
			return fmt.Errorf("%s: forbidden control character U+%04X", field, r)
		}
		if isBidiFormat(r) {
			return fmt.Errorf("%s: forbidden bidi format character U+%04X", field, r)
		}
	}
	return nil
}

func checkPathText(field, s string) error {
	return checkLocationPathText(field, s)
}

func checkToolPathHygiene(field, s string) error {
	return checkLocationPathText(field, s)
}

func checkTimestampText(field, s string) error {
	return checkIdentifierText(field, s)
}
