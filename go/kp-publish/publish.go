package main

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpgit"
)

const (
	exitOK    = 0
	exitFail  = 1
	exitUsage = 2
	exitEnv   = 3
)

var (
	nameRE    = regexp.MustCompile(`^[A-Za-z0-9._-]+$`)
	commentRE = regexp.MustCompile(`^(pr|issue):([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+)#([0-9]+)$`)
	cveRE     = regexp.MustCompile(`^CVE-\d{4}-\d+$`)
)

type sevInfo struct {
	label string
	rank  int
}

var sev = map[string]sevInfo{
	"error":   {label: "Alta", rank: 0},
	"warning": {label: "Média", rank: 1},
	"note":    {label: "Baixa", rank: 2},
	"none":    {label: "Informativa", rank: 3},
}

type options struct {
	help      bool
	usage     string
	srcFile   string
	outDir    string
	name      string
	audience  string
	format    string
	commentTo string
	dryRun    bool
}

func parsePublishArgs(args []string) options {
	opt := options{outDir: "./kp-publish-out", name: "run", audience: "all", format: "all"}
	take := func(i int) (string, bool) {
		if i+1 >= len(args) {
			return "", true
		}
		return args[i+1], true
	}
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "-h", "--help":
			opt.help = true
			return opt
		case "--findings":
			v, ok := take(i)
			if !ok {
				return opt
			}
			opt.srcFile = v
			i++
		case "--out-dir":
			v, _ := take(i)
			opt.outDir = v
			i++
		case "--name":
			v, _ := take(i)
			opt.name = v
			i++
		case "--audience":
			v, _ := take(i)
			opt.audience = v
			i++
		case "--format":
			v, _ := take(i)
			opt.format = v
			i++
		case "--comment-to":
			v, _ := take(i)
			opt.commentTo = v
			i++
		case "--dry-run":
			opt.dryRun = true
		default:
			opt.usage = "kp-publish: opção desconhecida: " + args[i]
			return opt
		}
	}
	return opt
}

func usageLine() string {
	return "uso: kp-publish --findings envelope.json [--out-dir D] [--name slug] [--audience dev|pmo|ciso|all] [--format md|pdf|docx|jsonl|all] [--comment-to pr|issue:OWNER/REPO#NUM] [--dry-run]\n" +
		"  jsonl: export bruto (JSON-lines, um achado por linha) pra ingestão em SIEM (ex.: Wazuh via Logcollector) — independente de --audience\n"
}

func failEnv(stderr io.Writer, msg string) int {
	fmt.Fprintf(stderr, "kp-publish: envelope inválido — %s\n", msg)
	return exitEnv
}

func nvdLink(ruleID string) string {
	if cveRE.MatchString(ruleID) {
		return "https://nvd.nist.gov/vuln/detail/" + ruleID
	}
	return ""
}

func locDisplay(finding map[string]any) string {
	locs, _ := finding["locations"].([]any)
	if len(locs) == 0 {
		return "não informado"
	}
	first, _ := locs[0].(map[string]any)
	if first == nil {
		return "não informado"
	}
	uri, _ := first["uri"].(string)
	if uri == "" {
		uri = "?"
	}
	if line, ok := first["line"]; ok && line != nil {
		switch v := line.(type) {
		case float64:
			return fmt.Sprintf("%s:%d", uri, int(v))
		case json.Number:
			return fmt.Sprintf("%s:%s", uri, v.String())
		default:
			return fmt.Sprintf("%s:%v", uri, line)
		}
	}
	return uri
}

func firstURI(finding map[string]any) any {
	locs, _ := finding["locations"].([]any)
	if len(locs) == 0 {
		return nil
	}
	first, _ := locs[0].(map[string]any)
	if first == nil {
		return nil
	}
	if u, ok := first["uri"]; ok {
		return u
	}
	return nil
}

func evidenceLines(finding map[string]any) []string {
	ev, _ := finding["evidence"].(map[string]any)
	if ev == nil {
		return []string{"- (sem evidência agregada)"}
	}
	order := []string{"observed_version", "affected_range", "header_observed", "port_observed", "tool", "observed_at"}
	var lines []string
	for _, key := range order {
		if val, ok := ev[key]; ok {
			s := fmt.Sprint(val)
			if b, ok := val.(bool); ok {
				if b {
					s = "sim"
				} else {
					s = "não"
				}
			}
			lines = append(lines, fmt.Sprintf("- %s: %s", key, s))
		}
	}
	if len(lines) == 0 {
		return []string{"- (sem evidência agregada)"}
	}
	return lines
}

func ferretStatus(finding map[string]any) string {
	ref, _ := finding["ferret_ref"].(map[string]any)
	if ref == nil {
		return "NÃO VERIFICADO (sem Ferret)"
	}
	if st, ok := ref["status"].(string); ok && st != "" {
		return st
	}
	return "NÃO VERIFICADO (sem Ferret)"
}

func asMap(v any) map[string]any {
	m, _ := v.(map[string]any)
	return m
}

func asString(v any) string {
	s, _ := v.(string)
	return s
}

func which(name string) string {
	p, err := exec.LookPath(name)
	if err != nil {
		return ""
	}
	return p
}

// publishGH resolves gh to an absolute path outside root. A gh that LookPath
// finds inside root is refused and is not executed.
func publishGH(root string) (string, error) {
	if strings.TrimSpace(root) == "" {
		wd, err := os.Getwd()
		if err != nil {
			return "", err
		}
		root = wd
	}
	return kpgit.TrustedTool(root, "gh")
}

// publishRepoAllowed fails closed. An empty KP_PUBLISH_REPO_ALLOWLIST refuses
// every destination. The error names the repo, never the comment body.
func publishRepoAllowed(repo string) error {
	raw := strings.TrimSpace(os.Getenv("KP_PUBLISH_REPO_ALLOWLIST"))
	if raw == "" {
		return fmt.Errorf("kp-publish: destino recusado (KP_PUBLISH_REPO_ALLOWLIST vazia)")
	}
	for _, item := range strings.Split(raw, ",") {
		if strings.TrimSpace(item) == repo {
			return nil
		}
	}
	return fmt.Errorf("kp-publish: destino recusado: %s", repo)
}

// postGHComment posts with the trusted gh binary. It returns before exec when
// the binary or the destination is refused.
func postGHComment(root, repo, kind, num, bodyFile string) error {
	if err := publishRepoAllowed(repo); err != nil {
		return err
	}
	bin, err := publishGH(root)
	if err != nil {
		return fmt.Errorf("kp-publish: gh recusado")
	}
	if err := exec.Command(bin, "auth", "status").Run(); err != nil { //#nosec G204 -- bin is TrustedTool, outside root; argv is fixed
		return fmt.Errorf("kp-publish: gh sem auth")
	}
	cmd := exec.Command(bin, kind, "comment", num, "--repo", repo, "--body-file", bodyFile) //#nosec G204 -- bin is TrustedTool, outside root; repo passed the allowlist; no shell
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("kp-publish: FALHOU postar comentário")
	}
	return nil
}

func runPublish(args []string, argv0 string, stdout, stderr io.Writer) int {
	opt := parsePublishArgs(args)
	if opt.help {
		fmt.Fprint(stdout, usageLine())
		return exitOK
	}
	if opt.usage != "" {
		fmt.Fprintln(stderr, opt.usage)
		return exitUsage
	}
	switch opt.audience {
	case "dev", "pmo", "ciso", "all":
	default:
		fmt.Fprintf(stderr, "kp-publish: --audience inválido: %s\n", opt.audience)
		return exitUsage
	}
	switch opt.format {
	case "md", "pdf", "docx", "jsonl", "all":
	default:
		fmt.Fprintf(stderr, "kp-publish: --format inválido: %s\n", opt.format)
		return exitUsage
	}
	if !nameRE.MatchString(opt.name) {
		fmt.Fprintf(stderr, "kp-publish: --name inválido (só letras/números/./-/_): %s\n", opt.name)
		return exitUsage
	}
	if opt.srcFile != "" {
		if _, err := os.Stat(opt.srcFile); err != nil {
			fmt.Fprintf(stderr, "kp-publish: --findings ilegível: %s\n", opt.srcFile)
			return exitUsage
		}
	}
	var commentKind, commentRepo, commentNum string
	if opt.commentTo != "" {
		m := commentRE.FindStringSubmatch(opt.commentTo)
		if m == nil {
			fmt.Fprintln(stderr, "kp-publish: --comment-to inválido (use pr|issue:OWNER/REPO#NUM): "+opt.commentTo)
			return exitUsage
		}
		commentKind, commentRepo, commentNum = m[1], m[2]+"/"+m[3], m[4]
	}
	if opt.dryRun && opt.commentTo == "" {
		fmt.Fprintln(stderr, "kp-publish: --dry-run exige --comment-to")
		return exitUsage
	}
	if opt.format == "jsonl" && opt.commentTo != "" {
		fmt.Fprintln(stderr, "kp-publish: --comment-to não combina com --format jsonl (comentário resume MD/PDF/DOCX)")
		return exitUsage
	}
	if opt.format != "jsonl" {
		if which("pandoc") == "" {
			fmt.Fprintln(stderr, "kp-publish: pandoc não instalado — sem compilador, sem publicação")
			return exitFail
		}
	}

	if err := os.MkdirAll(opt.outDir, 0o700); err != nil {
		fmt.Fprintf(stderr, "kp-publish: não foi possível criar --out-dir: %v\n", err)
		return exitFail
	}
	date := time.Now().Format("2006-01-02")
	commentFile := filepath.Join(opt.outDir, date+"_"+opt.name+"_publ-comment.md")

	var raw []byte
	var err error
	if opt.srcFile != "" {
		raw, err = os.ReadFile(opt.srcFile)
	} else {
		raw, err = io.ReadAll(os.Stdin)
	}
	if err != nil {
		return failEnv(stderr, "JSON ilegível: "+err.Error())
	}

	var env map[string]any
	if err := json.Unmarshal(raw, &env); err != nil {
		return failEnv(stderr, "JSON ilegível: "+err.Error())
	}
	for _, key := range []string{"contract_version", "kind", "sarif_version", "producer", "findings"} {
		if _, ok := env[key]; !ok {
			return failEnv(stderr, "chave obrigatória ausente: "+key)
		}
	}
	if asString(env["kind"]) != "security-finding" {
		return failEnv(stderr, fmt.Sprintf("kind != security-finding: %q", asString(env["kind"])))
	}
	findingsRaw, ok := env["findings"].([]any)
	if !ok || len(findingsRaw) == 0 {
		return failEnv(stderr, "findings deve ser lista não-vazia")
	}
	findings := make([]map[string]any, 0, len(findingsRaw))
	for pos, item := range findingsRaw {
		f := asMap(item)
		if f == nil {
			return failEnv(stderr, fmt.Sprintf("findings[%d] sem objeto", pos))
		}
		for _, key := range []string{"finding_id", "rule_id", "level", "message"} {
			if _, ok := f[key]; !ok {
				return failEnv(stderr, fmt.Sprintf("findings[%d] sem %s", pos, key))
			}
		}
		if _, ok := sev[asString(f["level"])]; !ok {
			return failEnv(stderr, fmt.Sprintf("findings[%d] level fora do enum SARIF: %q", pos, asString(f["level"])))
		}
		findings = append(findings, f)
	}

	ordered := append([]map[string]any(nil), findings...)
	sort.SliceStable(ordered, func(i, j int) bool {
		ri, rj := sev[asString(ordered[i]["level"])].rank, sev[asString(ordered[j]["level"])].rank
		if ri != rj {
			return ri < rj
		}
		return asString(ordered[i]["rule_id"]) < asString(ordered[j]["rule_id"])
	})

	producer := asMap(env["producer"])
	if producer == nil {
		producer = map[string]any{}
	}

	if opt.format == "jsonl" {
		exportedAt := time.Now().Format("2006-01-02T15:04:05-07:00")
		path := filepath.Join(opt.outDir, date+"_"+opt.name+".jsonl")
		fh, err := os.Create(path) //#nosec G304 -- gh argv from operator/pipeline env (repo/number/kind); exec.Command no shell; out-dir paths operator-supplied
		if err != nil {
			fmt.Fprintf(stderr, "kp-publish: não foi possível escrever jsonl: %v\n", err)
			return exitFail
		}
		enc := json.NewEncoder(fh)
		enc.SetEscapeHTML(false)
		for _, finding := range ordered {
			ev, _ := finding["evidence"].(map[string]any)
			if ev == nil {
				ev = map[string]any{}
			}
			obj := map[string]any{
				"finding_id":     finding["finding_id"],
				"rule_id":        finding["rule_id"],
				"level":          finding["level"],
				"severity_label": sev[asString(finding["level"])].label,
				"message":        finding["message"],
				"target":         firstURI(finding),
				"tool":           producer["tool"],
				"pipeline_stage": producer["pipeline_stage"],
				"bestial":        producer["bestial"],
				"evidence":       finding["evidence"],
				"observed_at":    ev["observed_at"],
				"exported_at":    exportedAt,
			}
			if finding["evidence"] == nil {
				obj["evidence"] = map[string]any{}
			}
			if err := enc.Encode(obj); err != nil {
				_ = fh.Close()
				return exitFail
			}
		}
		_ = fh.Close()
		fmt.Fprintf(stdout, "JSONL: %s\n", path)
		fmt.Fprintln(stdout, "kp-publish: pronto (jsonl)")
		return exitOK
	}

	counts := map[string]int{"Alta": 0, "Média": 0, "Baixa": 0, "Informativa": 0}
	for _, f := range findings {
		counts[sev[asString(f["level"])].label]++
	}
	headerMeta := fmt.Sprintf(
		"gerado em %s · envelope %v · produtor %v/%v (%v) · %d achado(s)",
		date, env["contract_version"], strOr(producer, "bestial", "?"), strOr(producer, "tool", "?"),
		strOr(producer, "pipeline_stage", "?"), len(findings),
	)
	countLine := fmt.Sprintf("%d alto(s), %d médio(s), %d baixo(s), %d informativo(s)",
		counts["Alta"], counts["Média"], counts["Baixa"], counts["Informativa"])

	var dev []string
	dev = append(dev, "# Relatório técnico (dev) — "+opt.name, "", headerMeta, "")
	for _, label := range []string{"Alta", "Média", "Baixa", "Informativa"} {
		var group []map[string]any
		for _, f := range ordered {
			if sev[asString(f["level"])].label == label {
				group = append(group, f)
			}
		}
		if len(group) == 0 {
			continue
		}
		dev = append(dev, fmt.Sprintf("## %s (%d)", label, len(group)), "")
		for _, finding := range group {
			dev = append(dev, fmt.Sprintf("### %s — %s", asString(finding["rule_id"]), asString(finding["finding_id"])), "")
			dev = append(dev, fmt.Sprintf("- **Onde:** %s", locDisplay(finding)))
			dev = append(dev, fmt.Sprintf("- **Mensagem:** %s", asString(finding["message"])))
			dev = append(dev, "- **Evidência:**")
			for _, line := range evidenceLines(finding) {
				dev = append(dev, "  "+line)
			}
			if link := nvdLink(asString(finding["rule_id"])); link != "" {
				dev = append(dev, "- **NVD:** "+link)
			}
			dev = append(dev, "- **Veredito:** "+ferretStatus(finding), "")
		}
	}

	var pmo []string
	pmo = append(pmo, "# Resumo executivo (PMO) — "+opt.name, "", headerMeta, "", "**"+countLine+".**", "")
	pmo = append(pmo, "## Achados por severidade", "", "| Severidade | Achado | Onde | Estado |", "|---|---|---|---|")
	for _, finding := range ordered {
		pmo = append(pmo, fmt.Sprintf("| %s | %s (%s) | %s | %s |",
			sev[asString(finding["level"])].label, asString(finding["rule_id"]),
			asString(finding["finding_id"]), locDisplay(finding), ferretStatus(finding)))
	}
	pmo = append(pmo, "")
	var pmoTop []map[string]any
	for _, f := range ordered {
		lab := sev[asString(f["level"])].label
		if lab == "Alta" || lab == "Média" {
			pmoTop = append(pmoTop, f)
		}
	}
	if len(pmoTop) > 0 {
		pmo = append(pmo, "## O que dizem os achados relevantes (texto-fonte do laudo, sem edição)", "")
		for _, finding := range pmoTop {
			pmo = append(pmo, fmt.Sprintf("> **%s:** %s", asString(finding["rule_id"]), asString(finding["message"])), "")
		}
	}
	pmo = append(pmo, "Detalhes técnicos completos (file:line, evidência, NVD) no relatório dev.", "")

	var ciso []string
	ciso = append(ciso, "# Registro de risco (CISO) — "+opt.name, "", headerMeta, "",
		"**Cobertura:** "+countLine+".", "", "## Registro", "",
		"| ID | Regra | Severidade | Local | Estado | Evidência em |", "|---|---|---|---|---|---|")
	for _, finding := range ordered {
		ev, _ := finding["evidence"].(map[string]any)
		obs := "—"
		tool := strOr(producer, "tool", "?")
		if ev != nil {
			if v, ok := ev["observed_at"]; ok && v != nil {
				obs = fmt.Sprint(v)
			}
			if v, ok := ev["tool"]; ok && v != nil && fmt.Sprint(v) != "" {
				tool = fmt.Sprint(v)
			}
		}
		ciso = append(ciso, fmt.Sprintf("| %s | %s | %s | %s | %s | %s via %s |",
			asString(finding["finding_id"]), asString(finding["rule_id"]),
			sev[asString(finding["level"])].label, locDisplay(finding), ferretStatus(finding), obs, tool))
	}
	ciso = append(ciso, "", "## Linhagem (auditoria)", "",
		fmt.Sprintf("- Envelope: contract `%v`, kind `%v`, SARIF %v", env["contract_version"], env["kind"], env["sarif_version"]),
		fmt.Sprintf("- Produtor: %v/%v (%v)", strOr(producer, "bestial", "?"), strOr(producer, "tool", "?"), strOr(producer, "pipeline_stage", "?")),
		"- Severidade acima = mapeamento determinístico do SARIF `level` (error→Alta, warning→Média, note→Baixa, none→Informativa); não é cálculo CVSS.",
		"")

	docs := map[string]string{"dev": strings.Join(dev, "\n"), "pmo": strings.Join(pmo, "\n"), "ciso": strings.Join(ciso, "\n")}
	want := []string{"dev", "pmo", "ciso"}
	if opt.audience != "all" {
		want = []string{opt.audience}
	}
	for _, aud := range want {
		path := filepath.Join(opt.outDir, fmt.Sprintf("%s_%s_publ-%s.md", date, opt.name, aud))
		if err := os.WriteFile(path, []byte(docs[aud]+"\n"), 0o600); err != nil {
			return exitFail
		}
		fmt.Fprintf(stdout, "MD %s: %s\n", aud, path)
	}

	if opt.commentTo != "" {
		var cl []string
		cl = append(cl, fmt.Sprintf("## KP publish — %s (%s)", opt.name, date), "", countLine+".", "",
			"| Severidade | Achado | Onde |", "|---|---|---|")
		for _, finding := range ordered {
			cl = append(cl, fmt.Sprintf("| %s | %s (%s) | %s |",
				sev[asString(finding["level"])].label, asString(finding["rule_id"]),
				asString(finding["finding_id"]), locDisplay(finding)))
		}
		cl = append(cl, "",
			fmt.Sprintf("**Artefatos:** `%s_%s_publ-dev.md`, `%s_%s_publ-pmo.md`, `%s_%s_publ-ciso.md` (+ PDF/DOCX no mesmo dir: `%s`)",
				date, opt.name, date, opt.name, date, opt.name, opt.outDir),
			fmt.Sprintf("**Linhagem:** %v/%v (%v) · envelope %v",
				strOr(producer, "bestial", "?"), strOr(producer, "tool", "?"),
				strOr(producer, "pipeline_stage", "?"), env["contract_version"]))
		if err := os.WriteFile(commentFile, []byte(strings.Join(cl, "\n")+"\n"), 0o600); err != nil {
			return exitFail
		}
		fmt.Fprintf(stdout, "COMMENT: %s\n", commentFile)
	}

	pandocTimeout := 120
	if t := os.Getenv("KP_PUBLISH_PANDOC_TIMEOUT"); t != "" {
		if n, err := strconv.Atoi(t); err == nil && n > 0 {
			pandocTimeout = n
		}
	}
	compileOne := func(md, pdf, docx string) bool {
		ok := true
		if opt.format == "all" || opt.format == "pdf" {
			if !runPandoc(pandocTimeout, "pdf", pdf, md, stderr) {
				fmt.Fprintf(stderr, "kp-publish: pandoc PDF falhou: %s\n", md)
				ok = false
			} else {
				fmt.Fprintf(stdout, "PDF: %s\n", pdf)
			}
		}
		if opt.format == "all" || opt.format == "docx" {
			if !runPandoc(pandocTimeout, "docx", docx, md, stderr) {
				fmt.Fprintf(stderr, "kp-publish: pandoc DOCX falhou: %s\n", md)
				ok = false
			} else {
				fmt.Fprintf(stdout, "DOCX: %s\n", docx)
			}
		}
		return ok
	}
	fail := false
	for _, aud := range want {
		base := filepath.Join(opt.outDir, fmt.Sprintf("%s_%s_publ-%s", date, opt.name, aud))
		if !compileOne(base+".md", base+".pdf", base+".docx") {
			fail = true
		}
	}
	if fail {
		fmt.Fprintln(stderr, "kp-publish: FALHA em >=1 compilação")
		return exitFail
	}

	if opt.commentTo != "" {
		if opt.dryRun {
			fmt.Fprintf(stdout, "--- kp-publish dry-run: corpo que seria postado em %s %s#%s ---\n", commentKind, commentRepo, commentNum)
			body, _ := os.ReadFile(commentFile) //#nosec G304 -- gh argv from operator/pipeline env (repo/number/kind); exec.Command no shell; out-dir paths operator-supplied
			fmt.Fprint(stdout, string(body))
		} else {
			wd, wdErr := os.Getwd()
			if wdErr != nil {
				fmt.Fprintf(stderr, "kp-publish: cwd ilegível — sem comentar, artefatos preservados em %s\n", opt.outDir)
				return exitFail
			}
			if err := postGHComment(wd, commentRepo, commentKind, commentNum, commentFile); err != nil {
				fmt.Fprintf(stderr, "%s — sem comentar, artefatos preservados em %s\n", err.Error(), opt.outDir)
				return exitFail
			}
			fmt.Fprintf(stdout, "kp-publish: comentário postado em %s %s#%s\n", commentKind, commentRepo, commentNum)
		}
	}
	fmt.Fprintf(stdout, "kp-publish: pronto (%s/%s)\n", opt.audience, opt.format)
	_ = argv0
	return exitOK
}

func strOr(m map[string]any, key, fallback string) string {
	if m == nil {
		return fallback
	}
	if v, ok := m[key]; ok && v != nil {
		s := fmt.Sprint(v)
		if s != "" && s != "<nil>" {
			return s
		}
	}
	return fallback
}

func runPandoc(timeoutSec int, to, out, md string, stderr io.Writer) bool {
	args := []string{"pandoc", "--from", "gfm", "--to", to, "-o", out, md}
	if which("timeout") != "" {
		args = append([]string{"timeout", strconv.Itoa(timeoutSec) + "s"}, args...)
	}
	cmd := exec.Command(args[0], args[1:]...) //#nosec G702,G204 -- gh argv from operator/pipeline env (repo/number/kind); exec.Command no shell; out-dir paths operator-supplied
	cmd.Stderr = stderr
	return cmd.Run() == nil
}
