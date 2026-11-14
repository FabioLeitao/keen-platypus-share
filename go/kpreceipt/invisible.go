package kpreceipt

import "unicode"

// isForbiddenInvisible reports characters that must not appear in any receipt string class.
func isForbiddenInvisible(r rune) bool {
	if unicode.In(r, unicode.Cf, unicode.Co, unicode.Cs, unicode.Zl, unicode.Zp) {
		return true
	}
	if r >= 0xe0000 && r <= 0xe007f {
		return true
	}
	if (r >= 0xfe00 && r <= 0xfe0f) || (r >= 0xe0100 && r <= 0xe01ef) {
		return true
	}
	return false
}
