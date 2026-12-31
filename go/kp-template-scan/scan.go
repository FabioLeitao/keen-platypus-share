package main

import (
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpscan"
)

const usageText = `uso: kp-template-scan <target-único> [--nmap-output <arquivo>] [--templates <dir>]
                    [--allow-intrusive-tags] [--confirmo-tags-intrusivas]

Wrapper Go de scanner por templates YAML (função, não marca de terceiro).
Guardrails fixos: -no-interactsh, sem update de templates, um só host, saída via kp-redact.
Catálogo YAML: allowlist estrutural (http/dns/ssl/tcp; sem code/javascript/headless/exec).

  --allow-intrusive-tags     opt-in nomeado para default-login/intrusive/fuzz/dos
  --confirmo-tags-intrusivas confirmação (camada 2; ou KP_TEMPLATE_SCAN_CONFIRM_INTRUSIVE=1)
`

type scanOpts struct {
	help             bool
	usage            string
	target           string
	nmapOutput       string
	templatesDir     string
	allowIntrusive   bool
	confirmIntrusive bool
}

func parseScanArgs(args []string) scanOpts {
	var opt scanOpts
	for i := 0; i < len(args); i++ {
		a := args[i]
		if forbiddenNucleiFlag(a) {
			opt.usage = "kp-template-scan: REJEITADO — flag que enfraquece guardrail: " + a
			return opt
		}
		switch a {
		case "-h", "--help":
			opt.help = true
			return opt
		case "--nmap-output":
			if i+1 >= len(args) {
				opt.usage = "kp-template-scan: --nmap-output exige um valor"
				return opt
			}
			opt.nmapOutput = args[i+1]
			i++
		case "--templates":
			if i+1 >= len(args) {
				opt.usage = "kp-template-scan: --templates exige um valor"
				return opt
			}
			opt.templatesDir = args[i+1]
			i++
		case "--allow-intrusive-tags":
			opt.allowIntrusive = true
		case "--confirmo-tags-intrusivas":
			opt.confirmIntrusive = true
		default:
			if strings.HasPrefix(a, "-") {
				opt.usage = "kp-template-scan: opção desconhecida: " + a
				return opt
			}
			opt.target = a
		}
	}
	return opt
}

func runTemplateScan(args []string, argv0 string, stdout, stderr io.Writer) int {
	opt := parseScanArgs(args)
	if opt.help {
		fmt.Fprint(stdout, usageText)
		return 0
	}
	if opt.usage != "" {
		fmt.Fprintln(stderr, opt.usage)
		return 2
	}
	if opt.target == "" {
		fmt.Fprintln(stderr, "uso: kp-template-scan <target-único> [--nmap-output <arquivo>]")
		return 1
	}
	if ok, msg := kpscan.ValidateSingleTarget("kp-template-scan", opt.target); !ok {
		fmt.Fprint(stderr, msg)
		return 1
	}

	if kpscan.Truthy(os.Getenv("KP_TEMPLATE_SCAN_CONFIRM_INTRUSIVE")) {
		opt.confirmIntrusive = true
	}

	tags := append([]string{}, defaultTags...)
	exclude := append([]string{}, sensitiveTags...)
	if opt.allowIntrusive {
		if !opt.confirmIntrusive {
			fmt.Fprintln(stderr, "kp-template-scan: RECUSADO — tags intrusive/default-login/fuzz/dos exigem dupla confirmação.")
			fmt.Fprintln(stderr, "kp-template-scan: PREVIEW (nenhum scanner foi invocado)")
			fmt.Fprintf(stderr, "  alvo: %s\n", opt.target)
			fmt.Fprintln(stderr, "Confirme com --confirmo-tags-intrusivas ou KP_TEMPLATE_SCAN_CONFIRM_INTRUSIVE=1")
			return 1
		}
		tags = append(tags, sensitiveTags...)
		exclude = nil
	}

	curlTO := kpscan.EnvInt([]string{"KP_VULN_SCAN_CURL_TIMEOUT", "KP_TEMPLATE_SCAN_CURL_TIMEOUT"}, 8)
	rate := kpscan.EnvInt([]string{"KP_TEMPLATE_SCAN_RATE_LIMIT"}, 10)
	conc := kpscan.EnvInt([]string{"KP_TEMPLATE_SCAN_CONCURRENCY"}, 5)
	nTO := kpscan.EnvInt([]string{"KP_TEMPLATE_SCAN_TIMEOUT"}, 8)
	retries := 0

	ports := []int{}
	if opt.nmapOutput != "" {
		f, err := os.Open(opt.nmapOutput)
		if err != nil {
			fmt.Fprintf(stderr, "kp-template-scan: --nmap-output %q não legível, caindo pra portas padrão\n", opt.nmapOutput)
		} else {
			ports = kpscan.ExtractOpenPorts(f)
			_ = f.Close()
		}
	} else if kpscan.StdinIsPipe() {
		ports = kpscan.ExtractOpenPorts(os.Stdin)
	}
	if len(ports) == 0 {
		fmt.Fprintf(stderr, "kp-template-scan: sem saída do kp-recon disponível — usando portas web padrão (%s)\n", kpscan.JoinPorts(kpscan.DefaultWebPorts))
		ports = append([]int{}, kpscan.DefaultWebPorts...)
	}
	ports = kpscan.UniqueSortedPorts(ports)

	root := kpscan.RepoRoot(argv0)
	if root == "" {
		fmt.Fprintf(stderr, "kp-template-scan: raiz de instalação não identificada por %q (fora do PATH) — chame o binário pelo caminho\n", argv0)
		return 1
	}
	tmpl := opt.templatesDir
	if tmpl == "" {
		tmpl = os.Getenv("KP_TEMPLATE_SCAN_TEMPLATES")
	}
	if tmpl == "" {
		tmpl = filepath.Join(root, "templates", "kp-template-scan")
	}
	st, err := os.Stat(tmpl) //#nosec G703 -- path under KP-controlled pinned templates dir (never downloaded); tshark fixed BPF + KP iface
	if err != nil || !st.IsDir() {
		fmt.Fprintf(stderr, "kp-template-scan: diretório de templates ausente: %s (não baixar do GitHub)\n", tmpl)
		return 1
	}
	if countTemplateYAML(tmpl) == 0 {
		fmt.Fprintf(stderr, "kp-template-scan: catálogo de templates vazio em %s — recuse (não baixar silenciosamente)\n", tmpl)
		return 1
	}
	if err := validateTemplateDir(tmpl, opt.target); err != nil {
		fmt.Fprintln(stderr, err.Error())
		return 1
	}

	redactBin, err := kpscan.ResolveRedactBin("kp-template-scan", argv0)
	if err != nil {
		fmt.Fprintln(stderr, err.Error())
		return 1
	}

	nuclei, err := nucleiBinFromEnv()
	if err != nil {
		fmt.Fprintf(stderr, "kp-template-scan: %v — nenhum scanner foi executado\n", err)
		return 2
	}
	if nuclei == "" {
		nuclei = kpscan.Which("nuclei")
	}
	if nuclei == "" {
		fmt.Fprintln(stderr, "kp-template-scan: nuclei não encontrado no PATH — abortando (não baixar)")
		return 1
	}
	lockPath := filepath.Join(root, "go", "kp-template-scan", "nuclei.lock.json")
	if err := verifyNucleiPin(nuclei, lockPath); err != nil {
		fmt.Fprintln(stderr, err.Error())
		return 1
	}

	fmt.Fprintf(stderr, "kp-template-scan: alvo validado = %s (único, sem CIDR/wildcard/lista)\n", opt.target)
	fmt.Fprintf(stdout, "=== kp-template-scan: %s ===\n\n", opt.target)

	confirmed := kpscan.ConfirmWebPorts(opt.target, ports, curlTO)
	if len(confirmed) == 0 {
		fmt.Fprintf(stdout, "Nenhuma porta respondeu HTTP/HTTPS entre as candidatas testadas (%s ) — sem alvo HTTP para templates.\n", kpscan.JoinPorts(ports))
		fmt.Fprintf(stdout, "=== kp-template-scan: fim (alvo único: %s) ===\n", opt.target)
		return 0
	}

	for _, c := range confirmed {
		fmt.Fprintf(stdout, "--- porta %d: HTTP(S) confirmado em %s ---\n", c.Port, c.URL)
		argv := buildNucleiArgv(nuclei, tmpl, c.URL, rate, conc, nTO, retries, tags, exclude)
		if !argvHasNoInteractsh(argv) || argvLooksLikeExfil(argv) {
			fmt.Fprintln(stderr, "kp-template-scan: recusa interna — argv nuclei sem -no-interactsh ou com indicador de exfil")
			return 1
		}
		cap, pcapPath, captureActive := startExfilCapture()
		out, st := kpscan.RunArgv(argv, nTO+30, strings.NewReader(""))
		stopExfilCapture(cap, pcapPath, captureActive, stderr)
		if err := kpscan.RedactBytesPrefixed(redactBin, out, "    ", stdout); err != nil {
			fmt.Fprintln(stderr, "    [!] kp-redact falhou ao processar saída do scanner — metadados omitidos")
		}
		if st != 0 {
			fmt.Fprintf(stdout, "    [!] scanner de templates: timeout ou exit %d\n", st)
		}
		fmt.Fprintln(stdout)
	}
	fmt.Fprintf(stdout, "=== kp-template-scan: fim (alvo único: %s) ===\n", opt.target)
	return 0
}

func reportDNSExfil(pcap string, stderr io.Writer) {
	out, _ := kpscan.RunArgv([]string{
		"tshark", "-r", pcap, "-T", "fields", "-e", "dns.qry.name",
	}, 15, nil)
	for _, line := range formatDNSExfilSummary(parseDNSQueryNames(string(out))) {
		fmt.Fprintln(stderr, line)
	}
}
