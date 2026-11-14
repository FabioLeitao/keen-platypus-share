package kpscan

import (
	"bytes"
	"encoding/hex"
	"fmt"
	"os"
	"os/exec"
	"regexp"
	"strings"
)

var hexTokenRE = regexp.MustCompile(`^0[xX][0-9a-fA-F]+$`)

func NormalizeCipherToken(s string) string {
	s = strings.ToUpper(s)
	s = strings.TrimSpace(s)
	return strings.Join(strings.Fields(s), " ")
}

func ExtractScannerCipher(scanner, tlsOut string) string {
	var line, cipher string
	switch scanner {
	case "testssl.sh", "testssl":
		line = firstMatchLine(tlsOut, `(?i)Negotiated cipher`)
		idx := strings.LastIndex(strings.ToLower(line), "negotiated cipher")
		if idx >= 0 {
			cipher = line[idx+len("negotiated cipher"):]
		}
	case "sslyze":
		line = firstMatchLine(tlsOut, `(?i)Cipher suite`)
		if i := strings.Index(line, ":"); i >= 0 {
			cipher = line[i+1:]
		}
	case "openssl":
		line = firstMatchLine(tlsOut, `(?i)Cipher (is|:)`)
		for _, p := range []string{"Cipher is ", "Cipher : ", "Cipher: "} {
			if i := strings.Index(line, p); i >= 0 {
				cipher = line[i+len(p):]
				break
			}
		}
	default:
		return ""
	}
	cipher = NormalizeCipherToken(cipher)
	return cipher
}

func ExtractScannerCertCN(scanner, tlsOut string) string {
	var cn, line string
	switch scanner {
	case "testssl.sh", "testssl":
		line = firstMatchLine(tlsOut, `(?i)Common Name \(CN\)`)
		low := strings.ToLower(line)
		key := "common name (cn)"
		if i := strings.Index(low, key); i >= 0 {
			cn = strings.TrimSpace(line[i+len(key):])
		}
	case "sslyze", "openssl":
		line = firstMatchLine(tlsOut, `(?i)subject=.*CN=|CN=`)
		re := regexp.MustCompile(`CN=([^,/]+)`)
		m := re.FindStringSubmatch(line)
		if len(m) > 1 {
			cn = m[1]
		}
	default:
		return ""
	}
	return strings.TrimSpace(cn)
}

func firstMatchLine(text, pat string) string {
	re := regexp.MustCompile(pat)
	for _, line := range strings.Split(text, "\n") {
		if re.MatchString(line) {
			return line
		}
	}
	return ""
}

func CountPcapServerHellos(pcap string) int {
	st, err := os.Stat(pcap)
	if err != nil || st.Size() == 0 {
		return 0
	}
	out, _ := RunArgv([]string{
		"tshark", "-r", pcap,
		"-Y", "tls.handshake.type == 2 || ssl.handshake.type == 2",
		"-T", "fields", "-e", "frame.number",
	}, 30, nil)
	n := 0
	for _, line := range strings.Split(string(out), "\n") {
		if strings.TrimSpace(line) != "" {
			n++
		}
	}
	return n
}

func ExtractPcapCipher(pcap string) string {
	st, err := os.Stat(pcap)
	if err != nil || st.Size() == 0 {
		return ""
	}
	rawOut, _ := RunArgv([]string{
		"tshark", "-r", pcap,
		"-Y", "tls.handshake.type == 2 || ssl.handshake.type == 2",
		"-T", "fields", "-e", "tls.handshake.ciphersuite", "-e", "ssl.handshake.ciphersuite",
	}, 30, nil)
	raw := firstNonEmptyTabField(string(bytes.TrimSpace(rawOut)))
	if hexTokenRE.MatchString(raw) {
		raw = ""
	}
	if raw == "" {
		dump, _ := RunArgv([]string{
			"tshark", "-r", pcap,
			"-Y", "tls.handshake.type == 2 || ssl.handshake.type == 2",
			"-O", "tls",
		}, 30, nil)
		line := firstMatchLine(string(dump), `(?i)Cipher Suite:`)
		if i := strings.Index(line, ":"); i >= 0 {
			raw = line[i+1:]
		}
	}
	return NormalizeCipherToken(raw)
}

func firstNonEmptyTabField(s string) string {
	line, _, _ := strings.Cut(s, "\n")
	for _, f := range strings.Split(line, "\t") {
		if f != "" {
			return f
		}
	}
	return ""
}

func ExtractPcapCertCN(pcap string) string {
	st, err := os.Stat(pcap)
	if err != nil || st.Size() == 0 {
		return ""
	}
	if Which("openssl") == "" {
		return ""
	}
	out, _ := RunArgv([]string{
		"tshark", "-r", pcap,
		"-Y", "tls.handshake.type == 11 || ssl.handshake.type == 11",
		"-T", "fields", "-E", "occurrence=f",
		"-e", "tls.handshake.certificate", "-e", "ssl.handshake.certificate",
	}, 30, nil)
	derHex := firstNonEmptyTabField(strings.TrimSpace(string(out)))
	if i := strings.Index(derHex, ","); i >= 0 {
		derHex = derHex[:i]
	}
	derHex = strings.ReplaceAll(derHex, ":", "")
	derHex = strings.TrimSpace(derHex)
	if derHex == "" {
		return ""
	}
	der, err := hex.DecodeString(derHex)
	if err != nil || len(der) == 0 {
		return ""
	}
	cmd := exec.Command("openssl", "x509", "-inform", "DER", "-noout", "-subject", "-nameopt", "RFC2253")
	cmd.Stdin = bytes.NewReader(der)
	subj, err := cmd.Output()
	if err != nil {
		return ""
	}
	s := strings.TrimSpace(string(subj))
	s = strings.TrimPrefix(s, "subject=")
	for _, part := range strings.Split(s, ",") {
		part = strings.TrimSpace(part)
		if strings.HasPrefix(part, "CN=") {
			return strings.TrimPrefix(part, "CN=")
		}
	}
	return ""
}

func CompareFieldVerdict(label, left, right string) string {
	if left == "" || right == "" {
		l, r := left, right
		if l == "" {
			l = "?"
		}
		if r == "" {
			r = "?"
		}
		return fmt.Sprintf("    %s: INCONCLUSIVE (dado incompleto — scanner=%q wire=%q)", label, l, r)
	}
	if left == right {
		return fmt.Sprintf("    %s: MATCH", label)
	}
	if strings.Contains(left, right) || strings.Contains(right, left) {
		return fmt.Sprintf("    %s: MATCH (substring)", label)
	}
	return fmt.Sprintf("    %s: MISMATCH (scanner=%q wire=%q)", label, left, right)
}
