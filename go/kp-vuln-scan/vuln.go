package main

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpscan"
)

const usageText = `uso: kp-vuln-scan <target-único> [--nmap-output <arquivo>] [--tshark-tls-verify]

  --tshark-tls-verify   opt-in (#77): captura/dissecção TLS via tshark só na sessão que
                        este scan abre (BPF host+porta). Requer CAP_NET_RAW/grupo wireshark.
                        Também: KP_VULN_SCAN_TSHARK=1|true|yes. Nunca ligado por default.
`

type vulnOpts struct {
	help            bool
	usage           string
	target          string
	nmapOutput      string
	tsharkTLSVerify bool
	nmapNeedsValue  bool
}

func parseVulnArgs(args []string) vulnOpts {
	var opt vulnOpts
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "-h", "--help":
			opt.help = true
			return opt
		case "--nmap-output":
			if i+1 >= len(args) {
				opt.usage = "kp-vuln-scan: --nmap-output exige um valor"
				return opt
			}
			opt.nmapOutput = args[i+1]
			i++
		case "--tshark-tls-verify":
			opt.tsharkTLSVerify = true
		default:
			if strings.HasPrefix(args[i], "-") {
				opt.usage = "kp-vuln-scan: opção desconhecida: " + args[i]
				return opt
			}
			opt.target = args[i]
		}
	}
	return opt
}

func runVulnScan(args []string, argv0 string, stdout, stderr io.Writer) int {
	opt := parseVulnArgs(args)
	if opt.help {
		fmt.Fprint(stdout, usageText)
		return 0
	}
	if opt.usage != "" {
		fmt.Fprintln(stderr, opt.usage)
		fmt.Fprint(stderr, usageText)
		return 2
	}
	if opt.target == "" {
		fmt.Fprintln(stderr, "uso: kp-vuln-scan <target-único> [--nmap-output <arquivo>] [--tshark-tls-verify]")
		return 1
	}
	if kpscan.Truthy(os.Getenv("KP_VULN_SCAN_TSHARK")) {
		opt.tsharkTLSVerify = true
	}
	if os.Getenv("KP_ZERO_VULN_SCAN_WHATWEB_TIMEOUT") != "" {
		fmt.Fprintln(stderr, "kp-vuln-scan: aviso — KP_ZERO_VULN_SCAN_WHATWEB_TIMEOUT está deprecated, use KP_VULN_SCAN_WHATWEB_TIMEOUT")
	}
	if os.Getenv("KP_ZERO_VULN_SCAN_CURL_TIMEOUT") != "" {
		fmt.Fprintln(stderr, "kp-vuln-scan: aviso — KP_ZERO_VULN_SCAN_CURL_TIMEOUT está deprecated, use KP_VULN_SCAN_CURL_TIMEOUT")
	}
	if os.Getenv("KP_ZERO_VULN_SCAN_NIKTO_TIMEOUT") != "" {
		fmt.Fprintln(stderr, "kp-vuln-scan: aviso — KP_ZERO_VULN_SCAN_NIKTO_TIMEOUT está deprecated, use KP_VULN_SCAN_NIKTO_TIMEOUT")
	}
	whatwebTO := kpscan.EnvInt([]string{"KP_VULN_SCAN_WHATWEB_TIMEOUT", "KP_ZERO_VULN_SCAN_WHATWEB_TIMEOUT"}, 20)
	curlTO := kpscan.EnvInt([]string{"KP_VULN_SCAN_CURL_TIMEOUT", "KP_ZERO_VULN_SCAN_CURL_TIMEOUT"}, 8)
	niktoTO := kpscan.EnvInt([]string{"KP_VULN_SCAN_NIKTO_TIMEOUT", "KP_ZERO_VULN_SCAN_NIKTO_TIMEOUT"}, 120)
	panelTO := kpscan.EnvInt([]string{"KP_VULN_SCAN_PANEL_TIMEOUT"}, 5)
	tlsTO := kpscan.EnvInt([]string{"KP_VULN_SCAN_TLS_TIMEOUT"}, 180)

	if ok, msg := kpscan.ValidateSingleTarget("kp-vuln-scan", opt.target); !ok {
		fmt.Fprint(stderr, msg)
		return 1
	}

	ports := []int{}
	if opt.nmapOutput != "" {
		f, err := os.Open(opt.nmapOutput)
		if err != nil {
			fmt.Fprintf(stderr, "kp-vuln-scan: --nmap-output %q não legível, caindo pra portas padrão\n", opt.nmapOutput)
		} else {
			ports = kpscan.ExtractOpenPorts(f)
			_ = f.Close()
		}
	} else if kpscan.StdinIsPipe() {
		ports = kpscan.ExtractOpenPorts(os.Stdin)
	}
	if len(ports) == 0 {
		fmt.Fprintf(stderr, "kp-vuln-scan: sem saída do kp-recon disponível — usando portas web padrão (%s)\n", kpscan.JoinPorts(kpscan.DefaultWebPorts))
		ports = append([]int{}, kpscan.DefaultWebPorts...)
	}
	ports = kpscan.UniqueSortedPorts(ports)

	fmt.Fprintf(stderr, "kp-vuln-scan: alvo validado = %s (único, sem CIDR/wildcard/lista)\n", opt.target)
	fmt.Fprintf(stderr, "kp-vuln-scan: portas candidatas = %s \n", kpscan.JoinPorts(ports))

	redactBin, err := kpscan.ResolveRedactBin("kp-vuln-scan", argv0)
	if err != nil {
		fmt.Fprintln(stderr, err.Error())
		return 1
	}

	fmt.Fprintf(stdout, "=== kp-vuln-scan (purple-team): %s ===\n\n", opt.target)

	httpFound := 0
	tlsScanned := map[int]struct{}{}
	for _, port := range ports {
		tlsEligible := kpscan.ConfirmHTTPS(opt.target, port, curlTO)
		url := kpscan.ConfirmHTTPURL(opt.target, port, curlTO, false)
		if url == "" {
			continue
		}
		httpFound++
		fmt.Fprintf(stdout, "--- porta %d: HTTP(S) confirmado em %s ---\n", port, url)

		fmt.Fprintln(stdout, "  [curl -I]")
		curlOut, _ := kpscan.RunArgv([]string{
			"curl", "-sS", "-k", "-I", "--max-time", strconv.Itoa(curlTO), url,
		}, curlTO, nil)
		if err := kpscan.RedactBytesPrefixed(redactBin, curlOut, "    ", stdout); err != nil {
			fmt.Fprintln(stderr, "    [!] kp-redact falhou ao processar saída curl — metadados omitidos")
		}
		fmt.Fprintln(stdout)

		if kpscan.Which("whatweb") != "" {
			fmt.Fprintln(stdout, "  [whatweb]")
			ww, st := kpscan.RunArgv([]string{"whatweb", url}, whatwebTO, strings.NewReader(""))
			if err := kpscan.RedactBytesPrefixed(redactBin, ww, "    ", stdout); err != nil {
				fmt.Fprintln(stderr, "    [!] kp-redact falhou")
			}
			if st != 0 {
				fmt.Fprintln(stdout, "    [!] whatweb: timeout/erro")
			}
			fmt.Fprintln(stdout)
		} else {
			fmt.Fprintln(stdout, "  [!] whatweb não instalado — pulando (sudo apt install whatweb pra ativar)")
			fmt.Fprintln(stdout)
		}

		runPanelProbes(url, panelTO, redactBin, stdout)

		if tlsEligible {
			if _, done := tlsScanned[port]; !done {
				runTLSPosture(opt.target, port, tlsTO, opt.tsharkTLSVerify, redactBin, stdout, stderr)
				tlsScanned[port] = struct{}{}
			}
		}

		fmt.Fprintf(stdout, "  [nikto -p %d]\n", port)
		if kpscan.Which("nikto") != "" {
			nik, st := kpscan.RunArgv([]string{
				"nikto", "-h", opt.target, "-p", strconv.Itoa(port),
				"-maxtime", strconv.Itoa(niktoTO) + "s",
			}, niktoTO, strings.NewReader(""))
			if err := kpscan.RedactBytesPrefixed(redactBin, nik, "    ", stdout); err != nil {
				fmt.Fprintln(stderr, "    [!] kp-redact falhou")
			}
			if st != 0 {
				fmt.Fprintf(stdout, "    [!] nikto: timeout (%ds) ou erro\n", niktoTO)
			}
		} else {
			fmt.Fprintln(stdout, "    [!] nikto não instalado — pulando")
		}
		fmt.Fprintln(stdout)
	}

	if httpFound == 0 {
		fmt.Fprintf(stdout, "Nenhuma porta respondeu HTTP/HTTPS entre as candidatas testadas (%s ) — sem serviço web pra fazer fingerprint/scan nesta rodada.\n", kpscan.JoinPorts(ports))
	}
	fmt.Fprintf(stdout, "=== kp-vuln-scan: fim (alvo único: %s) ===\n", opt.target)
	return 0
}

func runPanelProbes(baseURL string, timeout int, redactBin string, stdout io.Writer) {
	fmt.Fprintln(stdout, "  [panel-probe]")
	var buf strings.Builder
	for _, sig := range kpscan.PanelSignatures() {
		full := strings.TrimRight(baseURL, "/") + sig.Path
		resp, _ := kpscan.RunArgv([]string{
			"curl", "-sS", "-k", "-D", "-", "--max-time", strconv.Itoa(timeout), full,
		}, timeout, strings.NewReader(""))
		if len(resp) > 32768 {
			resp = resp[:32768]
		}
		if len(bytesTrim(resp)) == 0 {
			continue
		}
		text := string(resp)
		code := kpscan.HTTPStatusCode(text)
		surf, ok := kpscan.PanelMatchSurface(text, code)
		if !ok || surf == "" {
			continue
		}
		if sig.Pattern == nil || !sig.Pattern.MatchString(surf) {
			continue
		}
		snippet := ""
		for _, line := range strings.Split(surf, "\n") {
			if sig.Pattern.MatchString(line) {
				snippet = strings.Trim(strings.ReplaceAll(line, "\r", ""), "")
				if len(snippet) > 120 {
					snippet = snippet[:120]
				}
				break
			}
		}
		if snippet == "" {
			snippet = "(assinatura no corpo/cabeçalho)"
		}
		fmt.Fprintf(&buf, "%s → HTTP %s — possível %s\n", sig.Path, code, sig.Label)
		fmt.Fprintf(&buf, "  match: %s\n", snippet)
	}
	if buf.Len() > 0 {
		_ = kpscan.RedactBytesPrefixed(redactBin, []byte(buf.String()), "    ", stdout)
	}
	fmt.Fprintln(stdout)
}

func bytesTrim(b []byte) []byte {
	return []byte(strings.TrimSpace(string(b)))
}

func resolveTLSScanner(tsharkVerify bool) string {
	for _, n := range []string{"testssl.sh", "testssl", "sslyze"} {
		if kpscan.Which(n) != "" {
			return n
		}
	}
	if tsharkVerify && kpscan.Which("openssl") != "" {
		return "openssl"
	}
	return ""
}

func resolveCaptureIface(target string) string {
	out, _ := kpscan.RunArgv([]string{"ip", "-o", "route", "get", target}, 5, nil)
	fields := strings.Fields(string(out))
	for i, f := range fields {
		if f == "dev" && i+1 < len(fields) {
			return fields[i+1]
		}
	}
	return "any"
}

func tsharkCaptureUsable() bool {
	if kpscan.Which("tshark") == "" {
		return false
	}
	probe, err := os.CreateTemp("", "kp-tshark-probe-*.pcap")
	if err != nil {
		return false
	}
	path := probe.Name()
	_ = probe.Close()
	defer os.Remove(path)
	_, st := kpscan.RunArgv([]string{
		"tshark", "-i", "lo", "-f", "tcp port 0", "-w", path, "-a", "duration:1", "-q",
	}, 3, nil)
	return st == 0
}

func runTLSPosture(target string, port, tlsTO int, tsharkVerify bool, redactBin string, stdout, stderr io.Writer) {
	fmt.Fprintf(stdout, "  [TLS posture — porta %d]\n", port)
	tlsFile, err := os.CreateTemp("", "kp-tls-out-*")
	if err != nil {
		return
	}
	tlsPath := tlsFile.Name()
	_ = tlsFile.Close()
	defer os.Remove(tlsPath)

	doTshark := false
	if tsharkVerify {
		if kpscan.Which("tshark") != "" {
			if tsharkCaptureUsable() {
				doTshark = true
			} else {
				fmt.Fprintln(stdout, "    [!] tshark TLS verify: sem permissão de captura (CAP_NET_RAW / grupo wireshark) — pulando wire verify")
			}
		} else {
			fmt.Fprintln(stdout, "    [!] tshark TLS verify: tshark não instalado — pulando wire verify")
		}
	}

	var pcapPath string
	var capCmd *exec.Cmd
	if doTshark {
		iface := resolveCaptureIface(target)
		bpf := fmt.Sprintf("host %s and tcp port %d", target, port)
		pcap, err := os.CreateTemp("", "kp-tls-*.pcap")
		if err == nil {
			pcapPath = pcap.Name()
			_ = pcap.Close()
			capSec := kpscan.EnvInt([]string{"KP_VULN_SCAN_TSHARK_CAPTURE_SEC"}, 10)
			capCmd = exec.Command("tshark", "-i", iface, "-f", bpf, "-w", pcapPath, "-a", "duration:"+strconv.Itoa(capSec), "-q") //#nosec G204 -- tshark/read with KP-built args + KP temp pcap/tls path; exec.Command, no shell
			capCmd.Stdout = io.Discard
			capCmd.Stderr = io.Discard
			if err := capCmd.Start(); err != nil {
				doTshark = false
				_ = os.Remove(pcapPath) // best-effort cleanup; capture já falhou
				pcapPath = ""
			} else {
				time.Sleep(200 * time.Millisecond)
			}
		}
	}

	scanner := resolveTLSScanner(tsharkVerify)
	tlsStatus := 0
	hostport := target + ":" + strconv.Itoa(port)
	if scanner != "" {
		var argv []string
		switch scanner {
		case "testssl.sh", "testssl":
			argv = []string{scanner, "--quiet", "--warnings", "off", "--fast", hostport}
		case "sslyze":
			argv = []string{"sslyze", "--regular", hostport}
		case "openssl":
			argv = []string{"openssl", "s_client", "-connect", hostport, "-servername", target}
		}
		out, st := kpscan.RunArgv(argv, tlsTO, strings.NewReader(""))
		tlsStatus = st
		_ = os.WriteFile(tlsPath, out, 0o600)
		if len(out) > 0 {
			if err := kpscan.RedactBytesPrefixed(redactBin, out, "    ", stdout); err != nil {
				fmt.Fprintln(stderr, "    [!] kp-redact falhou ao processar saída TLS — metadados omitidos")
			}
		}
		if tlsStatus != 0 {
			fmt.Fprintf(stdout, "    [!] %s: timeout (%ds) ou exit %d (alvo %s)\n", scanner, tlsTO, tlsStatus, hostport)
		}
	} else {
		fmt.Fprintln(stdout, "    [!] testssl.sh/sslyze não instalados — pulando postura TLS")
		fmt.Fprintln(stdout, "        (testssl: https://testssl.sh/ · sslyze: pip/ apt install sslyze)")
	}

	if capCmd != nil && capCmd.Process != nil {
		stopTshark(capCmd.Process.Pid)
		_ = capCmd.Wait()
	}

	if doTshark {
		tlsBytes, _ := os.ReadFile(tlsPath) //#nosec G304 -- tshark/read with KP-built args + KP temp pcap/tls path; exec.Command, no shell
		if scanner != "" && len(tlsBytes) > 0 {
			runTsharkTLSVerify(port, scanner, string(tlsBytes), pcapPath, stdout)
		} else {
			fmt.Fprintf(stdout, "  [TLS tshark verify — porta %d]\n", port)
			fmt.Fprintln(stdout, "    [!] sem saída do scanner TLS — pulando comparação wire")
			fmt.Fprintln(stdout)
		}
		if pcapPath != "" {
			_ = os.Remove(pcapPath)
		}
	}
	fmt.Fprintln(stdout)
}

func runTsharkTLSVerify(port int, scanner, tlsOut, pcap string, stdout io.Writer) {
	fmt.Fprintf(stdout, "  [TLS tshark verify — porta %d]\n", port)
	st, err := os.Stat(pcap)
	if err != nil || st.Size() == 0 {
		fmt.Fprintln(stdout, "    [!] tshark: pcap vazio — pulando comparação")
		fmt.Fprintln(stdout)
		return
	}
	hello := kpscan.CountPcapServerHellos(pcap)
	scanCipher := kpscan.ExtractScannerCipher(scanner, tlsOut)
	wireCipher := kpscan.ExtractPcapCipher(pcap)
	scanCN := kpscan.ExtractScannerCertCN(scanner, tlsOut)
	wireCN := kpscan.ExtractPcapCertCN(pcap)
	if hello > 1 {
		fmt.Fprintf(stdout, "    [!] %d handshakes TLS no pcap (BPF filtra só host+porta) — dado ambíguo, sem verdict\n", hello)
		fmt.Fprintln(stdout, "    cipher: INCONCLUSIVE (ambíguo — múltiplos handshakes no pcap)")
		fmt.Fprintln(stdout, "    cert CN: INCONCLUSIVE (ambíguo — múltiplos handshakes no pcap)")
	} else if hello == 0 {
		fmt.Fprintln(stdout, "    [!] nenhum ServerHello TLS completo no pcap — dado inconclusivo, sem verdict")
		fmt.Fprintln(stdout, "    cipher: INCONCLUSIVE (nenhum handshake completo no pcap)")
		fmt.Fprintln(stdout, "    cert CN: INCONCLUSIVE (nenhum handshake completo no pcap)")
	} else {
		fmt.Fprintln(stdout, kpscan.CompareFieldVerdict("cipher", scanCipher, wireCipher))
		fmt.Fprintln(stdout, kpscan.CompareFieldVerdict("cert CN", scanCN, wireCN))
	}
	fmt.Fprintln(stdout)
}
