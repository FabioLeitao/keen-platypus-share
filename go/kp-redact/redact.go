package main

import (
	"bufio"
	"io"
	"regexp"
	"strings"
)

// Patterns match bin/kp-redact (Python) byte-for-byte in meaning.
// Each replacement keeps a short reason suffix for the audit trail.
var (
	rAuthHdr   = regexp.MustCompile(`(?im)^((?:proxy-)?authorization\s*:)[^\r\n]*`)
	rCookieHdr = regexp.MustCompile(`(?im)^((?:set-)?cookie\s*:\s*)(.*)$`)
	rBearer    = regexp.MustCompile(`\bBearer\s+[A-Za-z0-9\-._~+/=]+`)
	rBasic     = regexp.MustCompile(`\bBasic\s+[A-Za-z0-9+/=]{8,}`)
	// rKVKey: the key (with a prefix and a suffix joined by _ or -: DB_PASSWORD, aws_secret_access_key,
	// x-api-key), the key's closing quote and the separator. The value after it is read by kvValue.
	rKVKey = regexp.MustCompile(
		`(?i)\b((?:[a-z0-9]+[_-])*(?:api[_-]?key|apikey|secret|passwd|password|pwd|token` +
			`|access[_-]?token|auth[_-]?token|client[_-]?secret|authorization|private[_-]?key)` +
			`(?:[_-](?:access[_-]?)?key)?)\b(["']?)` +
			`(\s*(?:=>|==|:=|[:=])\s*)`,
	)
	// rTypeAnn: a type annotation between the key's ':' and the '=' of the value (Python, TS, Kotlin)
	// (identifiers only, inside brackets too; each name is checked by typeAnnName)
	rTypeAnn = regexp.MustCompile(
		`^[A-Za-z_][\w.]*(?:\[[\w., ]*\]|<[\w., ]*>)?\??(?:\s*\|\s*[A-Za-z_][\w.]*(?:\[[\w., ]*\]|<[\w., ]*>)?\??)*\s+=\s*`)
	rAnnName    = regexp.MustCompile(`[A-Za-z_][\w.]*`)
	rMarkerHead = regexp.MustCompile(`^\[REDACTED:[a-z-]+\]`)
	// a strict boundary at column 0 that ends a string opened by a secret (continueOpenString)
	rBoundary  = regexp.MustCompile("^(?:@@ -\\d+(?:,\\d+)? \\+\\d+(?:,\\d+)? @@|diff --git |~{3,}[A-Za-z]*\\s*$|`{3,}[A-Za-z]*\\s*$)")
	rStrPrefix = regexp.MustCompile(`^(?i:rb|br|fr|rf|[rbfu])["'\x60]`)
	// a value that is already a marker stays as it is (redacting twice gives the same text)
	rMarkerValue = regexp.MustCompile(`^(?:(?:Bearer|Basic) )?\[REDACTED:[a-z-]+\]$`)
	// the prefix a continuation line keeps: indentation, the "<n>|" of an excerpt, the diff mark
	rContPrefix  = regexp.MustCompile(`^\s*(?:\d+\|\s?)?[+\-]?\s*`)
	rKnownPrefix = regexp.MustCompile(
		`\b(?:AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}` +
			`|github_pat_[A-Za-z0-9_]{20,}|xox[bpas]-[A-Za-z0-9\-]+` +
			`|sk[-_](?:live|test)[-_][A-Za-z0-9]{16,})\b`,
	)
	rPEMBegin  = regexp.MustCompile(`-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----`)
	rPEMEnd    = regexp.MustCompile(`-----END [A-Z0-9 ]*PRIVATE KEY-----`)
	rNiktoEcho = regexp.MustCompile(
		`(?im)^(\s*\+\s*uncommon header\s+'[^']*'\s+found,\s+with\s+contents:\s*).*$`,
	)
)

// redactCookieValue splits on ';', keeps bare flags (HttpOnly, Secure),
// and redacts every name=value pair (including Path=/).
func redactCookieValue(value string) string {
	parts := make([]string, 0)
	for _, chunk := range strings.Split(value, ";") {
		chunk = strings.TrimSpace(chunk)
		if chunk == "" {
			continue
		}
		if strings.Contains(chunk, "=") {
			name, _, _ := strings.Cut(chunk, "=")
			parts = append(parts, strings.TrimSpace(name)+"=[REDACTED:cookie]")
		} else {
			parts = append(parts, chunk)
		}
	}
	return strings.Join(parts, "; ")
}

const secretMark = "[REDACTED:secret]"

func redactLine(line string, st *lineState) string {
	line = rAuthHdr.ReplaceAllString(line, "${1} [REDACTED:auth]")
	if m := rCookieHdr.FindStringSubmatch(line); m != nil {
		line = m[1] + redactCookieValue(m[2])
	}
	line = rBearer.ReplaceAllString(line, "Bearer [REDACTED:auth]")
	line = rBasic.ReplaceAllString(line, "Basic [REDACTED:auth]")
	line = redactKVSecrets(line, st)
	line = rKnownPrefix.ReplaceAllString(line, "[REDACTED:token]")
	line = rNiktoEcho.ReplaceAllString(line, "${1}[REDACTED:nikto-echo]")
	return line
}

func redactStream(in io.Reader, out io.Writer) error {
	reader := bufio.NewReader(in)
	var st lineState
	for {
		raw, err := reader.ReadString('\n')
		if raw != "" {
			line := strings.TrimSuffix(raw, "\n")
			if werr := writeRedactedLine(out, line, &st); werr != nil {
				return werr
			}
		}
		if err == io.EOF {
			return nil
		}
		if err != nil {
			return err
		}
	}
}

func writeRedactedLine(out io.Writer, line string, st *lineState) error {
	if st.inKey {
		if rPEMEnd.FindStringIndex(line) != nil {
			st.inKey = false
		}
		return nil
	}
	if st.openQ != "" {
		if head, rest, ok := continueOpenString(line, st); ok {
			if rest != "" {
				head += redactLine(rest, st)
			}
			return writeOut(out, head+"\n")
		}
	}
	if rPEMBegin.FindStringIndex(line) != nil {
		if err := writeOut(out, "[REDACTED:key-block]\n"); err != nil {
			return err
		}
		st.inKey = true
		return nil
	}
	return writeOut(out, redactLine(line, st)+"\n")
}

func writeOut(out io.Writer, s string) error {
	_, err := io.WriteString(out, s)
	return err
}
