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
	rKVSecret  = regexp.MustCompile(
		`(?i)\b(api[_-]?key|apikey|secret|passwd|password|pwd|token` +
			`|access[_-]?token|auth[_-]?token|client[_-]?secret)\b["']?` +
			`(\s*[:=]\s*)["']?\S+`,
	)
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

func redactLine(line string) string {
	line = rAuthHdr.ReplaceAllString(line, "${1} [REDACTED:auth]")
	if m := rCookieHdr.FindStringSubmatch(line); m != nil {
		line = m[1] + redactCookieValue(m[2])
	}
	line = rBearer.ReplaceAllString(line, "Bearer [REDACTED:auth]")
	line = rBasic.ReplaceAllString(line, "Basic [REDACTED:auth]")
	line = rKVSecret.ReplaceAllString(line, "${1}${2}[REDACTED:secret]")
	line = rKnownPrefix.ReplaceAllString(line, "[REDACTED:token]")
	line = rNiktoEcho.ReplaceAllString(line, "${1}[REDACTED:nikto-echo]")
	return line
}

func redactStream(in io.Reader, out io.Writer) error {
	reader := bufio.NewReader(in)
	inKey := false
	for {
		raw, err := reader.ReadString('\n')
		if raw != "" {
			line := strings.TrimSuffix(raw, "\n")
			if werr := writeRedactedLine(out, line, &inKey); werr != nil {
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

func writeRedactedLine(out io.Writer, line string, inKey *bool) error {
	if *inKey {
		if rPEMEnd.FindStringIndex(line) != nil {
			*inKey = false
		}
		return nil
	}
	if rPEMBegin.FindStringIndex(line) != nil {
		if err := writeOut(out, "[REDACTED:key-block]\n"); err != nil {
			return err
		}
		*inKey = true
		return nil
	}
	return writeOut(out, redactLine(line)+"\n")
}

func writeOut(out io.Writer, s string) error {
	_, err := io.WriteString(out, s)
	return err
}
