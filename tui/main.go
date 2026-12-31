// kp-tui — spike/protótipo real do TUI do Keen Platypus (missão security-recon).
//
// Primeira implementação de código de verdade (não mockup HTML) — segue o desenho
// já aprovado em keen-platypus#103: fases navegáveis + painel dividido evidência
// determinística vs. contrato de skill sob julgamento (mesmo paradigma do Carrion
// Crow). Dados reais: recon de 2026-09-14 contra grafana.local.homelan
// (192.168.40.47) e as respostas reais do kp-validate-phased v2 (lfm2.5:latest,
// regras da skill security-recon lidas do disco, não digitadas à mão) — ver
// kp-validate-out/grafana.local.homelan-phased-lfm2.5-v2-2026-09-14.md.
//
// Escopo real desta versão (verificado rodando, não assumido):
//   - Alvo é digitado pelo operador numa tela real de input (bubbles/textinput)
//     antes do pipeline começar — nunca mais fixo em string literal.
//   - Stage 1 roda de verdade após o alvo confirmado: chama bin/kp-recon via
//     subprocess contra o alvo, parseia a saída real (mesmo regex do
//     kp-validate-phased) — os achados exibidos vêm da execução, não de string
//     literal. Validação de alvo (CIDR/wildcard/lista) é feita pelo próprio
//     kp-recon, nunca duplicada aqui — erro real do wrapper aparece como está.
//   - Stage 3 (cve-lookup) dispara ao navegar pra fase 3 pela primeira vez:
//     extrai produto+versão SÓ quando inequívoco nos achados do Stage 1,
//     chama bin/kp-cve-lookup --batch (NVD real) — nunca chuta produto/versão.
//   - Stage 5 (deep-test) NUNCA dispara na navegação — só após tela de
//     confirmação opt-in real (parâmetros editáveis) + tecla S maiúscula explícita;
//     chama bin/kp-deep-test (motor externo opcional). Ao entrar na fase deep-test, a TUI
//     consulta bin/kp-sage-triage (timeout curto) e mostra a recomendação só como texto
//     informativo na confirmação — nunca pré-preenche budget/turnos nem pula opt-in (#148).
//     Também consulta bin/kp-lynx-query (--top-k 3) e, só quando available=true com hits,
//     mostra bloco separado de histórico/retrieval — nunca confirma nada (#151).
//   - Stage 6 (publish) dispara ao navegar pra fase publish pela primeira vez:
//     monta frontmatter mínimo (title, date — severity/cve ficam no default),
//     corpo = saída real dos Stages 1–3 sem editar, chama kp-recon-export-audience
//     --format md (sem docx/pdf neste host).
//   - Julgamento (Stage 4) é sob demanda, tecla 'j' no achado ativo — chama o CLI
//     (kp-validate-phased <alvo> --finding <linha> --answer-only), que fala com o
//     harness por ACP com a skill carregada; a TUI não tem cliente de modelo próprio
//     (KP #247). Não roda automático pra não travar a UI (a espera é longa neste
//     hardware, issue #8): tela de progresso + timeout de 20 min.
//   - navegação de fase (←→) muda estado visual E conteúdo do painel direito.
//   - Tela inicial: seletor de 2 missões Keen Platypus (security-recon / code-review) —
//     escolha direta, sem roteador Herding Vicuna (issue #142).
//   - Fluxo code-review (tripartição de produto):
//     · code-review — path local → kp-code-review → kp-review-clj-tier0 (#211); tecla 'j' aponta ao faseado.
//     · strong PR review / --base — kp-review-phased (ladder, tier externo só com Ctrl+E).
//     · deep-test — só missão security-recon, fase red opt-in (kp-deep-test); não mistura com review.
//     PR comment (kp-code-review-pr-comment) = opt-in manual fora desta TUI.
package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode"

	"github.com/DataBoar/keen-platypus/go/kpreview"
	"github.com/charmbracelet/bubbles/textinput"
	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
)

// Tokens de design (data-boar-design-system/tui/LAYOUTS.md) — mesmos valores,
// não reinventados.
const (
	colCanvas  = lipgloss.Color("#0d1117")
	colRaised  = lipgloss.Color("#161b22")
	colBorder  = lipgloss.Color("#30363d")
	colPrimary = lipgloss.Color("#58a6ff")
	colSuccess = lipgloss.Color("#3fb950")
	colWarn    = lipgloss.Color("#d29922")
	colHotkey  = lipgloss.Color("#e3b341")
	colMuted   = lipgloss.Color("#8b949e")
	colText    = lipgloss.Color("#c9d1d9")
)

type phaseState int

const (
	phasePending phaseState = iota
	phaseDone
	phaseActive
	phaseOptIn
)

type phaseInfo struct {
	label string
	state phaseState
}

type finding struct {
	port   string
	answer string
}

type missionKind int

const (
	missionUnset missionKind = iota
	missionSecurityRecon
	missionCodeReview
)

type model struct {
	mission                  missionKind
	missionSelected          bool
	missionChoice            int
	phases                   []phaseInfo
	activePhase              int
	findings                 []finding
	activeFind               int
	width                    int
	target                   string
	targetSet                bool
	targetInput              textinput.Model
	reconLoading             bool
	reconErr                 error
	reconRaw                 string
	scanDuration             string
	judging                  bool
	vulnScanLoading          bool
	vulnScanDone             bool
	vulnScanErr              error
	vulnScanOutput           string
	cveLookupLoading         bool
	cveLookupDone            bool
	cveLookupErr             error
	cveLookupOutput          string
	deepTestLoading          bool
	deepTestDone             bool
	deepTestErr              error
	deepTestStdout           string
	deepTestStderr           string
	deepTestConfirmErr       string
	sageTriageStarted        bool
	sageTriageLoading        bool
	sageTriageDisplay        string
	lynxQueryStarted         bool
	lynxQueryLoading         bool
	lynxQueryDisplay         string
	deepTestFocus            int
	deepTestScopeInput       textinput.Model
	deepTestBudgetInput      textinput.Model
	deepTestTurnsInput       textinput.Model
	deepTestInstructionInput textinput.Model
	publishLoading           bool
	publishDone              bool
	publishErr               error
	publishOutput            string
	reviewEntryConfirmed     bool
	reviewEntryChoice        int
	reviewStrongPR           bool
	reviewBaseMode           bool
	reviewPRField            int
	reviewFormErr            string
	reviewAllowExternal      bool
	reviewRepoInput          textinput.Model
	reviewPRInput            textinput.Model
	reviewBaseRefInput       textinput.Model
	reviewPathInput          textinput.Model
	reviewStreamRunning      bool
	reviewStreamElapsed      time.Duration
	reviewStreamStage        string
	reviewStreamTail         []string
	reviewStreamProgress     phasedProgress
	reviewRunScroll          int
	reviewStreamCh           chan tea.Msg
	reviewStreamHandle       *reviewStreamHandle
	reviewExitCode           int
	reviewTotalLines         int
	reviewLogPath            string
	reviewPath               string
	reviewStarted            bool
	reviewLoading            bool
	reviewTier0Loading       bool
	reviewDone               bool
	reviewErr                error
	reviewOutput             string
	reviewTier0Escalate      bool
	reviewTier0Source        string
	reviewTier0Summary       string
	reviewTier0Report        string
	reviewTier0Err           error
	reviewTier0StrictBlocked bool
	reviewJudging            bool
	reviewJudgeAnswer        string
	reviewJudgeErr           error
	reviewInferenceFooter    string
	reviewPhasedJSONOut      string
	reviewReportPath         string
	phasedResult             phasedResultState
	phasedPost               phasedPostState
	phasedPostStatus         string
}

var kpExecutable = os.Executable

func kpBinDir() (string, error) {
	if v, ok := os.LookupEnv("KP_BIN"); ok && strings.TrimSpace(v) != "" {
		if !filepath.IsAbs(v) {
			return "", fmt.Errorf("KP_BIN must be an absolute path, got %q", v)
		}
		return filepath.Clean(v), nil
	}
	// Worktree / checkout: binary lives at tui/kp-tui → shims in ../bin (see tui-stage5-*.sh).
	exe, err := kpExecutable()
	if err == nil {
		candidate := filepath.Clean(filepath.Join(filepath.Dir(exe), "..", "bin"))
		if kpBinShimPresent(candidate) {
			if !filepath.IsAbs(candidate) {
				return "", fmt.Errorf("resolved kp bin directory is not absolute: %q", candidate)
			}
			return candidate, nil
		}
	}
	return "", fmt.Errorf(
		"cannot resolve KP bin directory: set KP_BIN to the absolute path of bin/ or install kp-tui next to ../bin with kp shims present",
	)
}

func kpBinShimPresent(binDir string) bool {
	for _, name := range []string{"kp-recon", "kp-health", "kp-code-review"} {
		st, err := os.Stat(filepath.Join(binDir, name))
		if err == nil && !st.IsDir() {
			return true
		}
	}
	return false
}

func kpRepoRoot() (string, error) {
	bin, err := kpBinDir()
	if err != nil {
		return "", err
	}
	return filepath.Clean(filepath.Join(bin, "..")), nil
}

func resolveReviewPath(raw string) (string, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return "", nil
	}
	if filepath.IsAbs(raw) {
		return raw, nil
	}
	root, err := kpRepoRoot()
	if err != nil {
		return "", err
	}
	return filepath.Clean(filepath.Join(root, raw)), nil
}

// codeReviewDoneMsg carrega stdout real de bin/kp-code-review.
type codeReviewDoneMsg struct {
	output string
	err    error
}

type reviewTier0DoneMsg struct {
	escalateLLM   bool
	source        string
	summary       string
	report        string
	strictBlocked bool
	err           error
}

type codeReviewJudgeDoneMsg struct {
	answer string
	err    error
}

func runCodeReview(path string) tea.Cmd {
	return func() tea.Msg {
		cmd, err := resolveKpTool("kp-code-review", path)
		if err != nil {
			return codeReviewDoneMsg{err: err}
		}
		out, err := cmd.CombinedOutput()
		outStr := stripANSI(string(out))
		if err != nil {
			return codeReviewDoneMsg{
				output: outStr,
				err:    fmt.Errorf("kp-code-review: %w — %s", err, outStr),
			}
		}
		return codeReviewDoneMsg{output: outStr}
	}
}

func (m model) beginReviewPhasedStream(toolArgs []string, mission string) (model, tea.Cmd) {
	m.reviewStreamRunning = true
	m.reviewStreamStage = ""
	m.reviewStreamTail = nil
	m.reviewStreamProgress = newPhasedProgress()
	m.reviewRunScroll = 0
	m.reviewLogPath = ""
	m.reviewStreamElapsed = 0
	m.reviewPhasedJSONOut = ""
	jsonPath, err := preparePhasedJSONOutPath()
	if err != nil {
		m.reviewStarted = true
		m.reviewLoading = false
		m.reviewDone = true
		m.reviewErr = err
		return m, nil
	}
	m.reviewPhasedJSONOut = jsonPath
	toolArgs = appendPhasedJSONOutArg(toolArgs, jsonPath)
	cmd, h, ch := startReviewPhasedStream("kp-review-phased", toolArgs, mission)
	m.reviewStreamHandle = h
	m.reviewStreamCh = ch
	return m, cmd
}

func runReviewCljTier0(path, scannerText string) tea.Cmd {
	return func() tea.Msg {
		strict := os.Getenv("KP_REVIEW_CLJ_REQUIRED") == "1"
		payload := map[string]string{
			"scanner_text": scannerText,
			"target_path":  path,
		}
		body, err := json.Marshal(payload)
		if err != nil {
			if strict {
				return reviewTier0DoneMsg{escalateLLM: true, strictBlocked: true, err: err}
			}
			return reviewTier0DoneMsg{escalateLLM: true, err: err}
		}
		cmd, cmdErr := resolveKpTool("kp-review-clj-tier0")
		if cmdErr != nil {
			if strict {
				return reviewTier0DoneMsg{escalateLLM: true, strictBlocked: true, err: cmdErr}
			}
			return reviewTier0DoneMsg{escalateLLM: true, err: cmdErr}
		}
		cmd.Stdin = bytes.NewReader(body)
		var outBuf, errBuf bytes.Buffer
		cmd.Stdout = &outBuf
		cmd.Stderr = &errBuf
		runErr := cmd.Run()
		if runErr != nil {
			escalate, blocked, ierr := kpreview.InterpretReviewCljTier0Exit(runErr, strict, outBuf.Bytes())
			if blocked {
				return reviewTier0DoneMsg{
					escalateLLM:   escalate,
					strictBlocked: true,
					err:           ierr,
				}
			}
			if outBuf.Len() == 0 {
				return reviewTier0DoneMsg{escalateLLM: escalate, err: ierr}
			}
		}
		escalate, source, summary, report, jerr := parseReviewCljTier0JSON(outBuf.Bytes())
		if jerr != nil {
			if strict {
				return reviewTier0DoneMsg{escalateLLM: true, strictBlocked: true, err: jerr}
			}
			return reviewTier0DoneMsg{escalateLLM: true, err: jerr}
		}
		return reviewTier0DoneMsg{
			escalateLLM: escalate,
			source:      source,
			summary:     summary,
			report:      report,
		}
	}
}

func parseReviewCljTier0JSON(out []byte) (escalateLLM bool, source, summary, report string, err error) {
	escalateLLM = true
	var parsed struct {
		EscalateLLM    bool   `json:"escalate_llm"`
		Tier0Source    string `json:"tier0_source"`
		Summary        string `json:"summary"`
		ReportMarkdown string `json:"report_markdown"`
	}
	if jerr := json.Unmarshal(out, &parsed); jerr != nil {
		return true, "", "", "", jerr
	}
	return parsed.EscalateLLM, parsed.Tier0Source, parsed.Summary, parsed.ReportMarkdown, nil
}

// reconDoneMsg carrega o resultado real de rodar bin/kp-recon.
type reconDoneMsg struct {
	findings []finding
	duration string
	raw      string
	err      error
}

// findingLineRE é o mesmo regex do kp-validate-phased — extração determinística
// de porta/serviço aberto, nunca via LLM.
var findingLineRE = regexp.MustCompile(`^[0-9]+/tcp\s+open.*$`)

// judgedFindingRE is what the judge sends to kp-validate-phased: the state is exactly "open" (not "open|filtered"), the
// same rule as IsOpenPortLine in the binary.
var judgedFindingRE = regexp.MustCompile(`^[0-9]+/tcp\s+open(\s.*)?$`)
var durationRE = regexp.MustCompile(`scanned in ([0-9.]+) seconds`)

// ansiEscapeRE remove sequências SGR do terminal (ex.: whatweb colorido) antes
// de armazenar ou publicar — bytes crus viram lixo visual em .md.
var ansiEscapeRE = regexp.MustCompile(`\x1b\[[0-9;]*m`)

func stripANSI(s string) string {
	return ansiEscapeRE.ReplaceAllString(s, "")
}

// nmapVersionFieldRE captura o campo de versão do nmap -sV (tudo após
// PORT/STATE/SERVICE). productVersionRE exige produto + token de versão que
// começa com dígito — rejeita linhas ambíguas (ex.: "Caddy httpd").
var nmapVersionFieldRE = regexp.MustCompile(`^\d+/tcp\s+open\s+\S+\s*(.*)$`)
var productVersionRE = regexp.MustCompile(`^([A-Za-z][A-Za-z0-9._-]*)\s+(?:v)?(\d[\d.a-zA-Z+~-]*)`)

const cveSkipReason = "sem versão suficiente pra CVE lookup"

type cveExtract struct {
	product string
	version string
	ok      bool
}

// extractProductVersion devolve produto+versão só quando a linha nmap -sV é
// inequívoca — nunca chuta quando falta versão numérica ou produto claro.
func extractProductVersion(nmapLine string) cveExtract {
	m := nmapVersionFieldRE.FindStringSubmatch(strings.TrimSpace(nmapLine))
	if m == nil || strings.TrimSpace(m[1]) == "" {
		return cveExtract{}
	}
	pm := productVersionRE.FindStringSubmatch(strings.TrimSpace(m[1]))
	if pm == nil {
		return cveExtract{}
	}
	return cveExtract{
		product: strings.ToLower(pm[1]),
		version: pm[2],
		ok:      true,
	}
}

func runRecon(target string) tea.Cmd {
	return func() tea.Msg {
		cmd, err := resolveKpTool("kp-recon", target)
		if err != nil {
			return reconDoneMsg{err: err}
		}
		out, err := cmd.CombinedOutput()
		outStr := stripANSI(string(out))
		if err != nil {
			return reconDoneMsg{err: fmt.Errorf("kp-recon: %w — %s", err, outStr)}
		}
		var findings []finding
		duration := "?"
		for _, line := range strings.Split(outStr, "\n") {
			trimmed := strings.TrimRight(line, " \r")
			if findingLineRE.MatchString(trimmed) {
				findings = append(findings, finding{port: trimmed, answer: ""})
			}
			if m := durationRE.FindStringSubmatch(trimmed); m != nil {
				duration = m[1] + "s"
			}
		}
		return reconDoneMsg{findings: findings, duration: duration, raw: outStr}
	}
}

// vulnScanDoneMsg carrega o resultado real de rodar bin/kp-vuln-scan — recebe
// a saída crua do kp-recon via stdin (mesmo pipe Unix documentado no próprio
// script: "kp-recon <alvo> | kp-vuln-scan <alvo>"), sem re-rodar nmap.
type vulnScanDoneMsg struct {
	output string
	err    error
}

func runVulnScan(target, reconRaw string) tea.Cmd {
	return func() tea.Msg {
		cmd, err := resolveKpTool("kp-vuln-scan", target)
		if err != nil {
			return vulnScanDoneMsg{err: err}
		}
		cmd.Stdin = strings.NewReader(reconRaw)
		out, err := cmd.CombinedOutput()
		outStr := stripANSI(string(out))
		if err != nil {
			return vulnScanDoneMsg{err: fmt.Errorf("kp-vuln-scan: %w — %s", err, outStr)}
		}
		return vulnScanDoneMsg{output: outStr}
	}
}

// cveLookupDoneMsg carrega o resultado real de kp-cve-lookup --batch (NVD).
type cveLookupDoneMsg struct {
	output string
	err    error
}

func runCVELookup(findings []finding) tea.Cmd {
	return func() tea.Msg {
		var report strings.Builder
		var batchLines []string

		for _, f := range findings {
			ex := extractProductVersion(f.port)
			if !ex.ok {
				report.WriteString(fmt.Sprintf("[%s]\n%s\n\n", f.port, cveSkipReason))
				continue
			}
			batchLines = append(batchLines, fmt.Sprintf("%s|%s", ex.product, ex.version))
			report.WriteString(fmt.Sprintf("[%s]\nproduto=%s versao=%s\n\n",
				f.port, ex.product, ex.version))
		}

		if len(batchLines) == 0 {
			report.WriteString("(nenhum achado com produto+versão extraível — kp-cve-lookup não foi chamado)\n")
			return cveLookupDoneMsg{output: report.String()}
		}

		cmd, cmdErr := resolveKpTool("kp-cve-lookup", "--batch")
		if cmdErr != nil {
			return cveLookupDoneMsg{err: cmdErr}
		}
		cmd.Stdin = strings.NewReader(strings.Join(batchLines, "\n") + "\n")
		out, err := cmd.CombinedOutput()
		outStr := stripANSI(string(out))
		full := stripANSI(report.String() + "\n--- kp-cve-lookup --batch ---\n" + outStr)
		if err != nil {
			return cveLookupDoneMsg{
				output: full,
				err:    fmt.Errorf("kp-cve-lookup: %w — %s", err, outStr),
			}
		}
		return cveLookupDoneMsg{output: full}
	}
}

// deepTestDoneMsg carrega stdout (SARIF) + stderr (status kp-deep-test) reais.
type deepTestDoneMsg struct {
	stdout string
	stderr string
	err    error
}

func runDeepTest(target, scope, budget, turns, instruction string) tea.Cmd {
	return func() tea.Msg {
		args := []string{
			"--target", target,
			"--scope", scope,
			"--budget-usd", budget,
			"--max-turns", turns,
		}
		if instruction != "" {
			args = append(args, "--instruction", instruction)
		}
		cmd, cmdErr := resolveKpTool("kp-deep-test", args...)
		if cmdErr != nil {
			return deepTestDoneMsg{err: cmdErr}
		}
		var stdout, stderr bytes.Buffer
		cmd.Stdout = &stdout
		cmd.Stderr = &stderr
		err := cmd.Run()
		outStr := stripANSI(stdout.String())
		errStr := stripANSI(stderr.String())
		if err != nil {
			return deepTestDoneMsg{
				stdout: outStr,
				stderr: errStr,
				err:    fmt.Errorf("kp-deep-test: %w — %s", err, errStr),
			}
		}
		return deepTestDoneMsg{stdout: outStr, stderr: errStr}
	}
}

func newDeepTestField(value, placeholder string, width int) textinput.Model {
	ti := textinput.New()
	ti.SetValue(value)
	ti.Placeholder = placeholder
	ti.Width = width
	ti.CharLimit = 120
	return ti
}

func (m model) focusDeepTestField(idx int) model {
	fields := []*textinput.Model{
		&m.deepTestScopeInput,
		&m.deepTestBudgetInput,
		&m.deepTestTurnsInput,
		&m.deepTestInstructionInput,
	}
	for i, f := range fields {
		if i == idx {
			f.Focus()
		} else {
			f.Blur()
		}
	}
	m.deepTestFocus = idx
	return m
}

func (m model) initDeepTestInputs() model {
	m.deepTestScopeInput = newDeepTestField("diff", "diff|full", 14)
	m.deepTestBudgetInput = newDeepTestField("", "USD — obrigatório", 10)
	m.deepTestTurnsInput = newDeepTestField("", "turnos — obrigatório", 8)
	m.deepTestInstructionInput = newDeepTestField("", "opcional", 28)
	return m.focusDeepTestField(1)
}

func (m model) cycleDeepTestFocus() model {
	return m.focusDeepTestField((m.deepTestFocus + 1) % 4)
}

func (m model) updateDeepTestInput(msg tea.KeyMsg) (model, tea.Cmd) {
	var cmd tea.Cmd
	switch m.deepTestFocus {
	case 0:
		m.deepTestScopeInput, cmd = m.deepTestScopeInput.Update(msg)
	case 1:
		m.deepTestBudgetInput, cmd = m.deepTestBudgetInput.Update(msg)
	case 2:
		m.deepTestTurnsInput, cmd = m.deepTestTurnsInput.Update(msg)
	default:
		m.deepTestInstructionInput, cmd = m.deepTestInstructionInput.Update(msg)
	}
	m.deepTestConfirmErr = ""
	return m, cmd
}

func (m model) tryStartDeepTest() (model, tea.Cmd) {
	scope := strings.TrimSpace(m.deepTestScopeInput.Value())
	budget := strings.TrimSpace(m.deepTestBudgetInput.Value())
	turns := strings.TrimSpace(m.deepTestTurnsInput.Value())
	instruction := strings.TrimSpace(m.deepTestInstructionInput.Value())

	if budget == "" || turns == "" {
		m.deepTestConfirmErr = "preencha --budget-usd e --max-turns antes de confirmar com S"
		return m, nil
	}
	if scope == "" {
		scope = "diff"
	}
	if scope != "diff" && scope != "full" {
		m.deepTestConfirmErr = "--scope deve ser diff ou full"
		return m, nil
	}
	m.deepTestLoading = true
	m.deepTestConfirmErr = ""
	return m, runDeepTest(m.target, scope, budget, turns, instruction)
}

func (m model) deepTestPanelBody() string {
	var b strings.Builder
	if m.deepTestStderr != "" {
		b.WriteString(m.deepTestStderr)
		if !strings.HasSuffix(m.deepTestStderr, "\n") {
			b.WriteString("\n")
		}
		b.WriteString("\n")
	}
	if m.deepTestStdout != "" {
		b.WriteString(m.deepTestStdout)
	}
	return b.String()
}

// publishDoneMsg carrega stdout de kp-recon-export-audience (paths .md gerados).
type publishDoneMsg struct {
	output string
	err    error
}

func buildPublishDocument(target, date, reconRaw, vulnOut, cveOut string) string {
	var b strings.Builder
	b.WriteString("---\n")
	b.WriteString(fmt.Sprintf("title: Recon -- %s\n", target))
	b.WriteString(fmt.Sprintf("date: %s\n", date))
	b.WriteString("---\n\n")
	b.WriteString(reconRaw)
	if !strings.HasSuffix(reconRaw, "\n") {
		b.WriteString("\n")
	}
	b.WriteString("\n")
	b.WriteString(vulnOut)
	if !strings.HasSuffix(vulnOut, "\n") {
		b.WriteString("\n")
	}
	b.WriteString("\n")
	b.WriteString(cveOut)
	return b.String()
}

func runPublish(target, date, duration, reconRaw, vulnOut, cveOut string) tea.Cmd {
	return func() tea.Msg {
		doc := buildPublishDocument(target, date, reconRaw, vulnOut, cveOut)
		cmd, err := resolveKpTool(
			"kp-recon-export-audience",
			"--target", target,
			"--format", "md",
			"--duration", duration,
			"--tool", "kp-recon | kp-vuln-scan | kp-cve-lookup",
		)
		if err != nil {
			return publishDoneMsg{err: err}
		}
		cmd.Stdin = strings.NewReader(doc)
		out, err := cmd.CombinedOutput()
		if err != nil {
			return publishDoneMsg{
				output: string(out),
				err:    fmt.Errorf("kp-recon-export-audience: %w — %s", err, string(out)),
			}
		}
		return publishDoneMsg{output: string(out)}
	}
}

func (m model) publishInputsReady() bool {
	return !m.reconLoading && m.reconErr == nil && m.reconRaw != "" &&
		m.vulnScanDone && m.cveLookupDone
}

// judgeDoneMsg carrega o resultado de julgar UM achado. O julgamento passa pelo CLI do KP
// (kp-validate-phased), que fala com o harness: a TUI não tem cliente de modelo próprio.
type judgeDoneMsg struct {
	index  int
	answer string
	err    error
}

// judgeTimeout limits one judge run (the CLI enforces its own per-question timeout too).
const judgeTimeout = 20 * time.Minute

// runKPAnswer runs an allowlisted KP tool and returns what it printed on stdout. Its stderr
// (progress and diagnostics) only appears in the error.
func runKPAnswer(name string, args ...string) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), judgeTimeout)
	defer cancel()
	cmd, err := resolveKpToolContext(ctx, name, args...)
	if err != nil {
		return "", err
	}
	var stdout, stderr bytes.Buffer
	cmd.Stdout, cmd.Stderr = &stdout, &stderr
	if err := cmd.Run(); err != nil {
		return "", fmt.Errorf("%s: %w — %s", name, err, strings.TrimSpace(stripANSI(stderr.String())))
	}
	answer := strings.TrimSpace(stripANSI(stdout.String()))
	if answer == "" {
		return "", fmt.Errorf("%s: resposta vazia", name)
	}
	return answer, nil
}

// flagShaped: the two judge tools take the operator's target/path as the first positional and
// their parsers do not accept "--", so a value shaped like a flag is refused here (#218).
func flagShaped(name, value string) error {
	if strings.HasPrefix(strings.TrimSpace(value), "-") {
		return fmt.Errorf("%s recusado: valor com forma de opção (%q)", name, value)
	}
	return nil
}

// runJudge asks whether ONE finding is a security concern. It is the same tool the CLI uses
// (kp-validate-phased) with the finding the TUI already has: no second recon, no model call
// of its own, and the skill, the rules and the tools are loaded by the harness.
func runJudge(target string, index int, f finding) tea.Cmd {
	return func() tea.Msg {
		if err := flagShaped("alvo", target); err != nil {
			return judgeDoneMsg{index: index, err: err}
		}
		// the finding travels inside a fenced block of the prompt: it is ONE open-port line, nothing else
		if !judgedFindingRE.MatchString(f.port) || strings.ContainsFunc(f.port, func(r rune) bool { return r != '\t' && unicode.IsControl(r) }) {
			return judgeDoneMsg{index: index, err: fmt.Errorf("achado recusado: não é uma única linha de porta aberta")}
		}
		answer, err := runKPAnswer("kp-validate-phased", target, "--finding", f.port, "--answer-only")
		if err != nil {
			return judgeDoneMsg{index: index, err: err}
		}
		return judgeDoneMsg{index: index, answer: answer}
	}
}

const codeReviewPhasedHint = "LLM faseado: use strong PR review ou revisão antes do PR (--base); a TUI não chama kp-review."

func initialModel() model {
	ti := textinput.New()
	ti.Placeholder = "grafana.local.homelan"
	ti.CharLimit = 253 // max DNS name length — kp-recon does the real validation, this just bounds input
	ti.Width = 40
	ti.Focus()

	rpi := textinput.New()
	rpi.Placeholder = "bin/kp-health ou tui/main.go"
	rpi.CharLimit = 512
	rpi.Width = 50

	placeholderStyle := lipgloss.NewStyle().Foreground(colMuted)

	rri := textinput.New()
	rri.Placeholder = "ex.: owner/repo"
	rri.PlaceholderStyle = placeholderStyle
	rri.CharLimit = 128
	rri.Width = 40

	rpiNum := textinput.New()
	rpiNum.Placeholder = "ex.: 42"
	rpiNum.PlaceholderStyle = placeholderStyle
	rpiNum.CharLimit = 12
	rpiNum.Width = 12

	rbr := textinput.New()
	rbr.Placeholder = "ex.: origin/main"
	rbr.PlaceholderStyle = placeholderStyle
	rbr.CharLimit = 256
	rbr.Width = 40

	return model{
		width:              100,
		missionChoice:      0,
		targetInput:        ti,
		reviewRepoInput:    rri,
		reviewPRInput:      rpiNum,
		reviewBaseRefInput: rbr,
		reviewPathInput:    rpi,
		phases: []phaseInfo{
			{"health", phaseDone},
			{"recon", phasePending},
			{"vuln-scan", phasePending},
			{"cve-lookup", phasePending},
			{"correlação", phasePending},
			{"deep-test", phaseOptIn},
			{"publish", phasePending},
		},
	}.initDeepTestInputs()
}

func (m model) Init() tea.Cmd {
	return textinput.Blink
}

func (m model) selectMission() model {
	switch m.missionChoice {
	case 1:
		m.mission = missionCodeReview
		m.reviewEntryConfirmed = false
		m.reviewEntryChoice = 0
	default:
		m.mission = missionSecurityRecon
		m.targetInput.Focus()
	}
	m.missionSelected = true
	return m
}

func (m model) confirmReviewEntry() model {
	m.reviewEntryConfirmed = true
	m.reviewStrongPR = m.reviewEntryChoice == 1
	m.reviewBaseMode = m.reviewEntryChoice == 2
	m.reviewFormErr = ""
	switch {
	case m.reviewStrongPR:
		m.reviewPRField = 0
		m.reviewRepoInput.Focus()
		m.reviewPathInput.Blur()
		m.reviewBaseRefInput.Blur()
	case m.reviewBaseMode:
		m.reviewBaseRefInput.Focus()
		m.reviewRepoInput.Blur()
		m.reviewPRInput.Blur()
		m.reviewPathInput.Blur()
	default:
		m.reviewPathInput.Focus()
		m.reviewRepoInput.Blur()
		m.reviewPRInput.Blur()
		m.reviewBaseRefInput.Blur()
	}
	return m
}

func (m model) startCodeReview() (model, tea.Cmd) {
	path, err := resolveReviewPath(m.reviewPathInput.Value())
	if err != nil {
		m.reviewStarted = true
		m.reviewLoading = false
		m.reviewErr = err
		return m, nil
	}
	if path == "" {
		return m, nil
	}
	m.reviewPath = path
	m.reviewStrongPR = false
	m.reviewStarted = true
	m.reviewLoading = true
	return m, runCodeReview(path)
}

// repoSlugRE is OWNER/REPO as GitHub allows it. kp-review-phased checks the same rule (IsRepoSlug); the
// TUI checks first so the operator gets the error on screen instead of a usage line from a child process.
var repoSlugRE = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9._-]+$`)

// checkStrongPRInput validates what the operator typed before it becomes argv (#218). The value is
// concatenated into an API path by the child, so a second slash, "..", "?" or a leading "-" must not pass.
func checkStrongPRInput(repo, pr string) error {
	slash := strings.Index(repo, "/")
	if !repoSlugRE.MatchString(repo) || (slash >= 0 && (repo[slash+1:] == "." || repo[slash+1:] == "..")) {
		return fmt.Errorf("repo deve ser OWNER/REPO (letras, dígitos, ., _ e -): %q", repo)
	}
	if n, err := strconv.Atoi(pr); err != nil || n < 1 || strconv.Itoa(n) != pr {
		return fmt.Errorf("PR deve ser um número positivo: %q", pr)
	}
	return nil
}

func (m model) startStrongPRReview() (model, tea.Cmd) {
	m.reviewFormErr = ""
	repo := strings.TrimSpace(m.reviewRepoInput.Value())
	pr := strings.TrimSpace(m.reviewPRInput.Value())
	if formErr := strongPRFormError(repo, pr); formErr != "" {
		m.reviewFormErr = formErr
		return m, nil
	}
	args, err := BuildReviewPhasedPRArgv(repo, pr, m.reviewAllowExternal)
	if err != nil {
		m.reviewFormErr = err.Error()
		return m, nil
	}
	m.reviewPath = repo + "#" + pr
	m.reviewStrongPR = true
	m.reviewBaseMode = false
	m.reviewStarted = true
	m.reviewLoading = true
	return m.beginReviewPhasedStream(args, "strong-pr-"+repo+"-"+pr)
}

func (m model) startBaseReview() (model, tea.Cmd) {
	m.reviewFormErr = ""
	ref := strings.TrimSpace(m.reviewBaseRefInput.Value())
	args, err := BuildReviewPhasedBaseArgv(ref, m.reviewAllowExternal)
	if err != nil {
		m.reviewFormErr = err.Error()
		return m, nil
	}
	m.reviewPath = ref
	m.reviewStrongPR = false
	m.reviewBaseMode = true
	m.reviewStarted = true
	m.reviewLoading = true
	return m.beginReviewPhasedStream(args, "base-"+ref)
}

func (m model) cancelReviewStream() model {
	if m.reviewStreamHandle != nil {
		m.reviewStreamHandle.Cancel()
	}
	return m
}

func (m model) startRecon() (model, tea.Cmd) {
	target := strings.TrimSpace(m.targetInput.Value())
	if target == "" {
		return m, nil
	}
	m.target = target
	m.targetSet = true
	m.reconLoading = true
	m.activePhase = 1
	m.phases[1].state = phaseActive
	return m, runRecon(m.target)
}

func (m model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	if !m.missionSelected {
		switch msg := msg.(type) {
		case tea.WindowSizeMsg:
			m.width = msg.Width
			return m, nil
		case tea.KeyMsg:
			switch msg.String() {
			case "ctrl+c", "esc":
				return m, tea.Quit
			case "left", "h", "up", "k":
				if m.missionChoice > 0 {
					m.missionChoice--
				}
				return m, nil
			case "right", "l", "down", "j", "tab":
				if m.missionChoice < 1 {
					m.missionChoice++
				}
				return m, nil
			case "enter":
				return m.selectMission(), textinput.Blink
			}
		}
		return m, nil
	}

	if m.mission == missionCodeReview && !m.reviewEntryConfirmed {
		switch msg := msg.(type) {
		case tea.WindowSizeMsg:
			m.width = msg.Width
			return m, nil
		case tea.KeyMsg:
			switch msg.String() {
			case "ctrl+c", "esc":
				return m, tea.Quit
			case "left", "h", "up", "k":
				if m.reviewEntryChoice > 0 {
					m.reviewEntryChoice--
				}
				return m, nil
			case "right", "l", "down", "j", "tab":
				if m.reviewEntryChoice < 2 {
					m.reviewEntryChoice++
				}
				return m, nil
			case "enter":
				return m.confirmReviewEntry(), textinput.Blink
			}
		}
		return m, nil
	}

	if m.mission == missionCodeReview && m.reviewEntryConfirmed && !m.reviewStarted {
		if m.reviewEntryChoice == 2 {
			switch msg := msg.(type) {
			case tea.WindowSizeMsg:
				m.width = msg.Width
				return m, nil
			case tea.KeyMsg:
				switch msg.String() {
				case "ctrl+c", "esc":
					return m, tea.Quit
				case "ctrl+e":
					m.reviewAllowExternal = !m.reviewAllowExternal
					return m, nil
				case "enter":
					return m.startBaseReview()
				}
			}
			var cmd tea.Cmd
			m.reviewBaseRefInput, cmd = m.reviewBaseRefInput.Update(msg)
			m.reviewFormErr = ""
			return m, cmd
		}
		if m.reviewEntryChoice == 1 {
			switch msg := msg.(type) {
			case tea.WindowSizeMsg:
				m.width = msg.Width
				return m, nil
			case tea.KeyMsg:
				switch msg.String() {
				case "ctrl+c", "esc":
					return m, tea.Quit
				case "ctrl+e":
					m.reviewAllowExternal = !m.reviewAllowExternal
					return m, nil
				case "tab":
					if m.reviewPRField == 0 {
						m.reviewPRField = 1
						m.reviewRepoInput.Blur()
						m.reviewPRInput.Focus()
					} else {
						m.reviewPRField = 0
						m.reviewPRInput.Blur()
						m.reviewRepoInput.Focus()
					}
					return m, textinput.Blink
				case "enter":
					return m.startStrongPRReview()
				}
			}
			var cmd tea.Cmd
			m.reviewFormErr = ""
			if m.reviewPRField == 0 {
				m.reviewRepoInput, cmd = m.reviewRepoInput.Update(msg)
			} else {
				m.reviewPRInput, cmd = m.reviewPRInput.Update(msg)
			}
			return m, cmd
		}
		switch msg := msg.(type) {
		case tea.WindowSizeMsg:
			m.width = msg.Width
			return m, nil
		case tea.KeyMsg:
			switch msg.String() {
			case "ctrl+c", "esc":
				return m, tea.Quit
			case "enter":
				return m.startCodeReview()
			}
		}
		var cmd tea.Cmd
		m.reviewPathInput, cmd = m.reviewPathInput.Update(msg)
		return m, cmd
	}

	if m.mission == missionCodeReview && m.reviewStarted {
		switch msg := msg.(type) {
		case tea.WindowSizeMsg:
			m.width = msg.Width
			return m, nil
		case tea.KeyMsg:
			if m.reviewStreamRunning && (m.reviewStrongPR || m.reviewBaseMode) {
				if m2, handled, cmd := m.handlePhasedRunScrollKeys(msg); handled {
					return m2, cmd
				}
			}
			if m.reviewDone && (m.reviewStrongPR || m.reviewBaseMode) {
				if m2, handled, cmd := m.handlePhasedResultKeys(msg); handled {
					return m2, cmd
				}
				if m2, handled, cmd := m.handlePhasedPostKeys(msg); handled {
					return m2, cmd
				}
			}
			switch msg.String() {
			case "q", "ctrl+c", "esc":
				if m.reviewStreamRunning {
					m = m.cancelReviewStream()
				}
				return m, tea.Quit
			case "j":
				if m.reviewStrongPR || m.reviewBaseMode {
					break
				}
				if m.reviewDone && !m.reviewTier0Loading && !m.reviewLoading && m.reviewErr == nil &&
					!m.reviewTier0StrictBlocked {
					m.reviewJudgeAnswer = codeReviewPhasedHint
					m.reviewJudgeErr = nil
					m.reviewInferenceFooter = "substrato consultando…"
					return m, probeInferenceFooter
				}
			}
		}
		switch msg := msg.(type) {
		case inferenceFooterMsg:
			if msg.err != nil || msg.line == "" {
				m.reviewInferenceFooter = "substrato indisponível"
				return m, nil
			}
			m.reviewInferenceFooter = msg.line
			return m, nil
		case reviewStreamTickMsg:
			m.reviewStreamRunning = msg.running
			m.reviewStreamElapsed = msg.elapsed
			m.reviewStreamStage = msg.stageLine
			m.reviewStreamTail = msg.tail
			m.reviewStreamProgress = msg.progress
			if msg.logPath != "" {
				m.reviewLogPath = msg.logPath
			}
			if m.reviewStreamCh != nil {
				return m, listenReviewStream(m.reviewStreamCh)
			}
			return m, nil
		case phasedPostPreviewMsg:
			if msg.err != nil {
				m.phasedPostStatus = msg.err.Error()
				return m, nil
			}
			m.phasedPost = phasedPostState{kind: msg.kind, target: msg.target, body: msg.body, findingID: msg.findingID}
			m.phasedPostStatus = ""
			return m, nil
		case phasedPostDoneMsg:
			if msg.err != nil {
				m.phasedPostStatus = msg.err.Error()
			} else {
				m.phasedPostStatus = msg.output
				if m.reviewLogPath != "" {
					_ = appendPhasedPostLog(m.reviewLogPath, msg.output)
				}
			}
			return m, nil
		case reviewStreamDoneMsg:
			m.reviewStreamRunning = false
			m.reviewLoading = false
			m.reviewOutput = msg.output
			m.reviewExitCode = msg.exitCode
			m.reviewTotalLines = msg.totalLines
			m.reviewLogPath = msg.logPath
			if msg.err != nil {
				m.reviewErr = msg.err
			}
			if m.reviewStrongPR || m.reviewBaseMode {
				var report *kpreview.PhasedReviewReport
				var parseErr error
				if m.reviewPhasedJSONOut != "" {
					report, parseErr = loadPhasedReviewReport(m.reviewPhasedJSONOut)
					m.reviewReportPath = m.reviewPhasedJSONOut
					m.reviewPhasedJSONOut = ""
				} else {
					parseErr = fmt.Errorf("relatório JSON não solicitado")
				}
				elapsed := m.reviewStreamElapsed.Round(time.Second).String()
				m.phasedResult = newPhasedResultState(report, msg.output, msg.err, parseErr, elapsed)
				m.reviewDone = true
				return m, nil
			}
			m.reviewTier0Loading = true
			return m, runReviewCljTier0(m.reviewPath, msg.output)
		case codeReviewDoneMsg:
			m.reviewLoading = false
			m.reviewOutput = msg.output
			if msg.err != nil {
				m.reviewErr = msg.err
				m.reviewDone = true
				return m, nil
			}
			m.reviewTier0Loading = true
			return m, runReviewCljTier0(m.reviewPath, msg.output)
		case reviewTier0DoneMsg:
			m.reviewTier0Loading = false
			m.reviewDone = true
			m.reviewTier0Escalate = msg.escalateLLM
			m.reviewTier0Source = msg.source
			m.reviewTier0Summary = msg.summary
			m.reviewTier0Report = msg.report
			m.reviewTier0StrictBlocked = msg.strictBlocked
			if msg.err != nil {
				m.reviewTier0Err = msg.err
			}
		}
		return m, nil
	}

	if !m.targetSet {
		switch msg := msg.(type) {
		case tea.WindowSizeMsg:
			m.width = msg.Width
			return m, nil
		case tea.KeyMsg:
			switch msg.String() {
			case "ctrl+c", "esc":
				return m, tea.Quit
			case "enter":
				return m.startRecon()
			}
		}
		var cmd tea.Cmd
		m.targetInput, cmd = m.targetInput.Update(msg)
		return m, cmd
	}

	switch msg := msg.(type) {
	case reconDoneMsg:
		m.reconLoading = false
		if msg.err != nil {
			m.reconErr = msg.err
			return m, nil
		}
		m.findings = msg.findings
		m.scanDuration = msg.duration
		m.reconRaw = msg.raw
		m.phases[1].state = phaseDone
		if len(m.findings) > 0 {
			m.activeFind = 0
		}
	case vulnScanDoneMsg:
		m.vulnScanLoading = false
		m.vulnScanDone = true
		if msg.err != nil {
			m.vulnScanErr = msg.err
		} else {
			m.vulnScanOutput = msg.output
			m.phases[2].state = phaseDone
		}
	case cveLookupDoneMsg:
		m.cveLookupLoading = false
		m.cveLookupDone = true
		m.cveLookupOutput = msg.output
		if msg.err != nil {
			m.cveLookupErr = msg.err
		} else {
			m.phases[3].state = phaseDone
		}
	case publishDoneMsg:
		m.publishLoading = false
		m.publishDone = true
		m.publishOutput = msg.output
		if msg.err != nil {
			m.publishErr = msg.err
		} else {
			m.phases[6].state = phaseDone
		}
	case deepTestDoneMsg:
		m.deepTestLoading = false
		m.deepTestDone = true
		m.deepTestStdout = msg.stdout
		m.deepTestStderr = msg.stderr
		if msg.err != nil {
			m.deepTestErr = msg.err
		} else {
			m.phases[5].state = phaseDone
		}
	case sageTriageDoneMsg:
		m.sageTriageLoading = false
		m.sageTriageDisplay = formatSageRecommendationLine(msg.result)
	case lynxQueryDoneMsg:
		m.lynxQueryLoading = false
		m.lynxQueryDisplay = formatLynxRecommendationBlock(msg.result)
	case judgeDoneMsg:
		m.judging = false
		if msg.index >= 0 && msg.index < len(m.findings) {
			if msg.err != nil {
				m.findings[msg.index].answer = "erro: " + msg.err.Error()
			} else {
				m.findings[msg.index].answer = msg.answer
			}
		}
	case tea.WindowSizeMsg:
		m.width = msg.Width
	case tea.KeyMsg:
		if m.activePhase == 5 && !m.deepTestLoading && !m.deepTestDone {
			switch msg.String() {
			case "S":
				return m.tryStartDeepTest()
			case "tab":
				m = m.cycleDeepTestFocus()
				return m, textinput.Blink
			case "left", "h", "right", "l", "up", "k", "down", "j", "q", "ctrl+c", "esc":
				// navegação normal — nunca dispara deep-test
			default:
				var cmd tea.Cmd
				m, cmd = m.updateDeepTestInput(msg)
				return m, cmd
			}
		}
		switch msg.String() {
		case "q", "ctrl+c", "esc":
			return m, tea.Quit
		case "left", "h":
			if m.activePhase > 0 {
				m.activePhase--
				if m.activePhase == 5 {
					return m.enterDeepTestPhase()
				}
			}
		case "right", "l":
			if m.activePhase < len(m.phases)-1 {
				m.activePhase++
				if m.activePhase == 5 {
					return m.enterDeepTestPhase()
				}
				if m.activePhase == 2 && !m.reconLoading && !m.vulnScanLoading && !m.vulnScanDone {
					m.vulnScanLoading = true
					return m, runVulnScan(m.target, m.reconRaw)
				}
				if m.activePhase == 3 && !m.reconLoading && len(m.findings) > 0 &&
					!m.cveLookupLoading && !m.cveLookupDone {
					m.cveLookupLoading = true
					return m, runCVELookup(m.findings)
				}
				if m.activePhase == 6 && m.publishInputsReady() &&
					!m.publishLoading && !m.publishDone {
					m.publishLoading = true
					return m, runPublish(
						m.target,
						time.Now().Format("2006-01-02"),
						m.scanDuration,
						m.reconRaw,
						m.vulnScanOutput,
						m.cveLookupOutput,
					)
				}
			}
		case "up", "k":
			if m.activeFind > 0 {
				m.activeFind--
			}
		case "down":
			if m.activeFind < len(m.findings)-1 {
				m.activeFind++
			}
		case "j":
			if !m.judging && !m.reconLoading && m.activeFind < len(m.findings) &&
				m.findings[m.activeFind].answer == "" {
				m.judging = true
				return m, runJudge(m.target, m.activeFind, m.findings[m.activeFind])
			}
		}
	}
	return m, nil
}

func (m model) View() string {
	width := m.width
	if width < 60 {
		width = 60
	}

	if !m.missionSelected {
		return m.renderMissionSelect(width)
	}

	if m.mission == missionCodeReview && !m.reviewEntryConfirmed {
		return m.renderReviewEntrySelect(width)
	}

	if m.mission == missionCodeReview && m.reviewEntryConfirmed && !m.reviewStarted {
		if m.reviewEntryChoice == 1 {
			return m.renderStrongPRInput(width)
		}
		if m.reviewEntryChoice == 2 {
			return m.renderReviewBaseInput(width)
		}
		return m.renderReviewPathInput(width)
	}

	if m.mission == missionCodeReview && m.reviewStarted {
		return m.renderCodeReviewMain(width)
	}

	if !m.targetSet {
		return m.renderTargetInput(width)
	}

	colWidth := width/2 - 2

	title := lipgloss.NewStyle().
		Background(colRaised).Foreground(colMuted).
		Width(width).Align(lipgloss.Center).Padding(0, 1).
		Render(fmt.Sprintf("kp-tui — %s · security-recon", m.target))

	phasesRow := m.renderPhases(width)
	evidence := m.renderEvidence(colWidth)
	right := m.renderRightPanel(colWidth)
	panels := lipgloss.JoinHorizontal(lipgloss.Top, evidence, right)

	footer := lipgloss.NewStyle().
		Background(colRaised).Foreground(colMuted).
		Width(width).Padding(0, 1).
		Render(m.renderFooter())

	return lipgloss.JoinVertical(lipgloss.Left, title, phasesRow, panels, footer)
}

func (m model) renderTargetInput(width int) string {
	boxWidth := width
	if boxWidth > 80 {
		boxWidth = 80 // readable line length — a full 220-col terminal shouldn't stretch this
	}
	innerWidth := boxWidth - 2 // border adds exactly 1 column each side

	title := lipgloss.NewStyle().
		Background(colRaised).Foreground(colMuted).
		Width(innerWidth).Align(lipgloss.Center).Padding(0, 1).
		Render("kp-tui — security-recon")

	label := lipgloss.NewStyle().Foreground(colText).Render("Alvo (host/IP, um só):")
	hint := lipgloss.NewStyle().Foreground(colMuted).
		Render("Enter confirma · kp-recon valida de verdade (CIDR/lista/wildcard rejeitados lá, não aqui) · Esc sai")

	body := lipgloss.NewStyle().Width(innerWidth).Padding(2, 4).
		Render(lipgloss.JoinVertical(lipgloss.Left, label, "", m.targetInput.View(), "", hint))

	box := lipgloss.NewStyle().
		Border(lipgloss.NormalBorder()).BorderForeground(colBorder).
		Render(lipgloss.JoinVertical(lipgloss.Left, title, body))

	return lipgloss.Place(width, 14, lipgloss.Center, lipgloss.Center, box)
}

func (m model) renderMissionSelect(width int) string {
	boxWidth := width
	if boxWidth > 80 {
		boxWidth = 80
	}
	innerWidth := boxWidth - 2

	title := lipgloss.NewStyle().
		Background(colRaised).Foreground(colMuted).
		Width(innerWidth).Align(lipgloss.Center).Padding(0, 1).
		Render("kp-tui — escolha a missão")

	optStyle := lipgloss.NewStyle().Foreground(colText)
	activeStyle := lipgloss.NewStyle().Foreground(colPrimary).Bold(true)
	muted := lipgloss.NewStyle().Foreground(colMuted)

	opts := []string{
		"security-recon — alvo de rede, pipeline recon (+ deep-test red opt-in)",
		"code-review — path local ou strong PR review (GitHub)",
	}
	var lines []string
	for i, o := range opts {
		prefix := "  "
		style := optStyle
		if i == m.missionChoice {
			prefix = "▸ "
			style = activeStyle
		}
		lines = append(lines, style.Render(prefix+o))
	}

	hk := lipgloss.NewStyle().Foreground(colHotkey).Render
	hint := muted.Render(fmt.Sprintf("%s/%s alterna · Enter confirma · Esc sai",
		hk("←→"), hk("Tab")))

	body := lipgloss.NewStyle().Width(innerWidth).Padding(2, 4).
		Render(lipgloss.JoinVertical(lipgloss.Left,
			strings.Join(lines, "\n"), "", hint))

	box := lipgloss.NewStyle().
		Border(lipgloss.NormalBorder()).BorderForeground(colBorder).
		Render(lipgloss.JoinVertical(lipgloss.Left, title, body))

	return lipgloss.Place(width, 14, lipgloss.Center, lipgloss.Center, box)
}

func (m model) renderReviewEntrySelect(width int) string {
	boxWidth := width
	if boxWidth > 80 {
		boxWidth = 80
	}
	innerWidth := boxWidth - 2

	title := lipgloss.NewStyle().
		Background(colRaised).Foreground(colMuted).
		Width(innerWidth).Align(lipgloss.Center).Padding(0, 1).
		Render("kp-tui — code-review · escolha a entrada")

	optStyle := lipgloss.NewStyle().Foreground(colText)
	activeStyle := lipgloss.NewStyle().Foreground(colPrimary).Bold(true)
	muted := lipgloss.NewStyle().Foreground(colMuted)

	opts := []string{
		"code-review — path local (kp-code-review + tier-0; sem kp-review)",
		"strong PR review — GitHub PR (kp-review-phased, ladder)",
		"revisão antes do PR (--base REF, worktree atual)",
	}
	var lines []string
	for i, o := range opts {
		prefix := "  "
		style := optStyle
		if i == m.reviewEntryChoice {
			prefix = "▸ "
			style = activeStyle
		}
		lines = append(lines, style.Render(prefix+o))
	}

	hk := lipgloss.NewStyle().Foreground(colHotkey).Render
	hint := muted.Render(fmt.Sprintf("%s/%s alterna · Enter confirma · Esc sai · deep-test = missão security-recon",
		hk("←→"), hk("Tab")))

	body := lipgloss.NewStyle().Width(innerWidth).Padding(2, 4).
		Render(lipgloss.JoinVertical(lipgloss.Left,
			strings.Join(lines, "\n"), "", hint))

	box := lipgloss.NewStyle().
		Border(lipgloss.NormalBorder()).BorderForeground(colBorder).
		Render(lipgloss.JoinVertical(lipgloss.Left, title, body))

	return lipgloss.Place(width, 16, lipgloss.Center, lipgloss.Center, box)
}

func (m model) renderReviewPathInput(width int) string {
	boxWidth := width
	if boxWidth > 80 {
		boxWidth = 80
	}
	innerWidth := boxWidth - 2

	title := lipgloss.NewStyle().
		Background(colRaised).Foreground(colMuted).
		Width(innerWidth).Align(lipgloss.Center).Padding(0, 1).
		Render("kp-tui — code-review · path local")

	label := lipgloss.NewStyle().Foreground(colText).
		Render("Arquivo ou diretório (caminho real, não alvo de rede):")
	hint := lipgloss.NewStyle().Foreground(colMuted).
		Render("Enter confirma · kp-code-review → tier-0 CLJ · tecla j = dica LLM faseado · " +
			"PR = strong review ou --base · Esc sai")

	body := lipgloss.NewStyle().Width(innerWidth).Padding(2, 4).
		Render(lipgloss.JoinVertical(lipgloss.Left, label, "", m.reviewPathInput.View(), "", hint))

	box := lipgloss.NewStyle().
		Border(lipgloss.NormalBorder()).BorderForeground(colBorder).
		Render(lipgloss.JoinVertical(lipgloss.Left, title, body))

	return lipgloss.Place(width, 16, lipgloss.Center, lipgloss.Center, box)
}

func (m model) renderStrongPRInput(width int) string {
	boxWidth := width
	if boxWidth > 80 {
		boxWidth = 80
	}
	innerWidth := boxWidth - 2

	title := lipgloss.NewStyle().
		Background(colRaised).Foreground(colMuted).
		Width(innerWidth).Align(lipgloss.Center).Padding(0, 1).
		Render("kp-tui — strong PR review")

	repoLabel := lipgloss.NewStyle().Foreground(colText).Render("Repositório (owner/repo):")
	prLabel := lipgloss.NewStyle().Foreground(colText).Render("Pull request (#):")
	meta := m.renderPhasedReviewFormMeta()
	hint := lipgloss.NewStyle().Foreground(colMuted).
		Render("Tab repo/PR · Ctrl+E tier externo · Enter roda kp-review-phased · Esc sai")
	var errLine string
	if m.reviewFormErr != "" {
		errLine = lipgloss.NewStyle().Foreground(colWarn).Render(m.reviewFormErr)
	}
	lines := []string{repoLabel, "", m.reviewRepoInput.View(), "", prLabel, "", m.reviewPRInput.View(), "", meta, "", hint}
	if errLine != "" {
		lines = append(lines, "", errLine)
	}
	body := lipgloss.NewStyle().Width(innerWidth).Padding(2, 4).
		Render(lipgloss.JoinVertical(lipgloss.Left, lines...))

	box := lipgloss.NewStyle().
		Border(lipgloss.NormalBorder()).BorderForeground(colBorder).
		Render(lipgloss.JoinVertical(lipgloss.Left, title, body))

	return lipgloss.Place(width, 22, lipgloss.Center, lipgloss.Center, box)
}

func (m model) renderReviewBaseInput(width int) string {
	boxWidth := width
	if boxWidth > 80 {
		boxWidth = 80
	}
	innerWidth := boxWidth - 2

	title := lipgloss.NewStyle().
		Background(colRaised).Foreground(colMuted).
		Width(innerWidth).Align(lipgloss.Center).Padding(0, 1).
		Render("kp-tui — revisão antes do PR (--base)")

	refLabel := lipgloss.NewStyle().Foreground(colText).Render("Ref git (obrigatória):")
	meta := m.renderPhasedReviewFormMeta()
	hint := lipgloss.NewStyle().Foreground(colMuted).
		Render("Ctrl+E tier externo · Enter roda kp-review-phased --base · Esc sai")
	var errLine string
	if m.reviewFormErr != "" {
		errLine = lipgloss.NewStyle().Foreground(colWarn).Render(m.reviewFormErr)
	}
	lines := []string{refLabel, "", m.reviewBaseRefInput.View(), "", meta, "", hint}
	if errLine != "" {
		lines = append(lines, "", errLine)
	}
	body := lipgloss.NewStyle().Width(innerWidth).Padding(2, 4).
		Render(lipgloss.JoinVertical(lipgloss.Left, lines...))

	box := lipgloss.NewStyle().
		Border(lipgloss.NormalBorder()).BorderForeground(colBorder).
		Render(lipgloss.JoinVertical(lipgloss.Left, title, body))

	return lipgloss.Place(width, 20, lipgloss.Center, lipgloss.Center, box)
}

func (m model) renderPhasedReviewFormMeta() string {
	muted := lipgloss.NewStyle().Foreground(colMuted)
	return muted.Render(fmt.Sprintf("escada: %s\n tier externo: %s",
		ReviewPhasedLadderDisplay(), externalTierLabel(m.reviewAllowExternal)))
}

func (m model) renderPhasedRunBody(maxLines int) string {
	body := panelTailWithHeader(m.reviewExitCode, m.reviewTotalLines, m.reviewOutput, maxLines)
	if m.reviewErr != nil {
		body += "\n\n" + m.reviewErr.Error()
	}
	if m.reviewLogPath != "" {
		body += "\n\nLog completo: " + m.reviewLogPath
	}
	return body
}

func (m model) renderCodeReviewMain(width int) string {
	missionLabel := "code-review"
	if m.reviewStrongPR {
		missionLabel = "strong PR review"
	} else if m.reviewBaseMode {
		missionLabel = "revisão --base"
	}
	title := lipgloss.NewStyle().
		Background(colRaised).Foreground(colMuted).
		Width(width).Align(lipgloss.Center).Padding(0, 1).
		Render(fmt.Sprintf("kp-tui — %s · %s", m.reviewPath, missionLabel))

	panelWidth := width - 4
	if panelWidth < 40 {
		panelWidth = 40
	}
	var header, body string
	switch {
	case m.reviewStreamRunning || (m.reviewLoading && (m.reviewStrongPR || m.reviewBaseMode)):
		header = "REVISÃO FASEADA — EM PROGRESSO"
		elapsed := m.reviewStreamElapsed.Round(time.Second).String()
		panel := renderLiveProgressPanel(m.reviewStreamProgress, elapsed, m.reviewLogPath, m.reviewRunScroll, 16)
		body = panel + "\n\nq/Esc/Ctrl+C encerra o processo (SIGTERM → SIGKILL)"
	case m.reviewLoading:
		header = "CODE-REVIEW — STAGE 1 (SCANNER)"
		body = "⠋ kp-code-review rodando contra " + m.reviewPath + "..."
	case m.reviewTier0Loading:
		header = "CODE-REVIEW — STAGE 1.5 (TIER-0 CLJ)"
		body = "⠋ kp-review-clj-tier0 (Sage Remora externo) após scanner — sem LLM automático..."
	case m.reviewErr != nil && (m.reviewStrongPR || m.reviewBaseMode):
		if m.reviewStrongPR {
			header = "STRONG PR REVIEW — ERRO"
		} else {
			header = "REVISÃO --BASE — ERRO"
		}
		body = m.renderPhasedRunBody(18)
	case m.reviewErr != nil:
		header = "CODE-REVIEW — ERRO (SCANNER)"
		body = truncateForPanel(m.reviewOutput+"\n\n"+m.reviewErr.Error(), 18)
	case m.reviewDone && (m.reviewStrongPR || m.reviewBaseMode):
		if m.reviewStrongPR {
			header = "STRONG PR REVIEW — RESULTADO"
		} else {
			header = "REVISÃO --BASE — RESULTADO"
		}
		body = renderPhasedResultView(m.phasedResult, panelWidth, false)
		if prev := renderPhasedPostPreview(m.phasedPost); prev != "" {
			body += "\n\n" + prev
		}
		if m.phasedPostStatus != "" {
			body += "\n\n" + m.phasedPostStatus
		}
		if m.reviewLogPath != "" {
			body += "\n\nLog: " + m.reviewLogPath
		}
	case m.reviewDone && m.reviewTier0StrictBlocked:
		header = "CODE-REVIEW — BLOQUEADO (KP_REVIEW_CLJ_REQUIRED=1)"
		strictMsg := "tier-0 obrigatório indisponível"
		if m.reviewTier0Err != nil {
			strictMsg = m.reviewTier0Err.Error()
		}
		body = truncateForPanel(m.reviewOutput+"\n\n"+strictMsg+
			"\n\nJulgamento LLM (tecla j) desabilitado.", 20)
	case m.reviewDone:
		if !m.reviewTier0Escalate {
			header = "CODE-REVIEW — FECHADO TIER-0 (:monitor)"
		} else {
			header = "CODE-REVIEW — ESCALAR (tier-0 → LLM sob demanda)"
		}
		var b strings.Builder
		if m.reviewTier0Report != "" {
			b.WriteString(m.reviewTier0Report)
			b.WriteString("\n\n---\n\n")
		}
		b.WriteString("Scanner (kp-code-review):\n")
		b.WriteString(m.reviewOutput)
		if m.reviewTier0Summary != "" {
			b.WriteString("\n\n[tier-0 ")
			b.WriteString(m.reviewTier0Source)
			b.WriteString("] ")
			b.WriteString(m.reviewTier0Summary)
		}
		if m.reviewTier0Err != nil {
			b.WriteString("\n\n[tier-0 aviso] ")
			b.WriteString(m.reviewTier0Err.Error())
		}
		if m.reviewJudgeAnswer != "" {
			b.WriteString("\n\n--- " + codeReviewPhasedHint + " ---\n")
			if m.reviewJudgeAnswer != codeReviewPhasedHint {
				b.WriteString(m.reviewJudgeAnswer)
			}
		}
		if m.reviewJudgeErr != nil {
			b.WriteString("\n\n[julgamento erro] ")
			b.WriteString(m.reviewJudgeErr.Error())
		}
		if m.reviewTier0Escalate && m.reviewJudgeAnswer == "" {
			b.WriteString("\n\n(tecla j — " + codeReviewPhasedHint + ")")
		}
		if !m.reviewTier0Escalate && m.reviewJudgeAnswer == "" {
			b.WriteString("\n\n(tecla j — " + codeReviewPhasedHint + ")")
		}
		body = truncateForPanel(b.String(), 22)
	default:
		header = "CODE-REVIEW"
		body = "Aguardando..."
	}

	headerStyle := lipgloss.NewStyle().Background(colRaised).Foreground(colMuted).
		Width(panelWidth).Padding(0, 1).Render(header)
	bodyStyle := lipgloss.NewStyle().Width(panelWidth).Padding(1).Foreground(colText).
		Render(wrap(body, panelWidth-2))

	panel := lipgloss.NewStyle().
		Border(lipgloss.NormalBorder()).BorderForeground(colBorder).
		Render(lipgloss.JoinVertical(lipgloss.Left, headerStyle, bodyStyle))

	hk := lipgloss.NewStyle().Foreground(colHotkey).Render
	footerText := hk("q") + " sair · PR comment opt-in manual"
	if m.reviewStreamRunning && (m.reviewStrongPR || m.reviewBaseMode) {
		footerText = hk("↑↓") + " rolar · " + hk("q") + " encerrar execução"
	} else if m.reviewDone && (m.reviewStrongPR || m.reviewBaseMode) {
		footerText = renderPhasedResultFooterWithPost(m.phasedResult, m.phasedPost)
	} else if m.reviewDone && !m.reviewTier0StrictBlocked {
		footerText = hk("j") + " " + codeReviewPhasedHint + " · " + footerText
	}
	if m.reviewInferenceFooter != "" {
		footerText = m.reviewInferenceFooter + " · " + footerText
	}
	footer := lipgloss.NewStyle().
		Background(colRaised).Foreground(colMuted).
		Width(width).Padding(0, 1).
		Render(footerText)

	return lipgloss.JoinVertical(lipgloss.Left, title, panel, footer)
}

func (m model) renderPhases(width int) string {
	n := len(m.phases)
	each := width / n
	var b strings.Builder
	for i, p := range m.phases {
		style := lipgloss.NewStyle().Width(each).Align(lipgloss.Center).
			Background(colRaised).Foreground(colMuted)
		label := p.label
		switch p.state {
		case phaseDone:
			style = style.Foreground(colSuccess)
			label = "✓" + label
		case phaseOptIn:
			style = style.Foreground(colWarn)
		}
		if i == m.activePhase {
			style = style.Background(colCanvas).Foreground(colText).Bold(true)
		}
		b.WriteString(style.Render(label))
	}
	return b.String()
}

func (m model) renderEvidence(width int) string {
	header := lipgloss.NewStyle().Background(colRaised).Foreground(colMuted).
		Width(width).Padding(0, 1).Render("EVIDÊNCIA — DETERMINÍSTICO")

	var rows []string
	rows = append(rows, row(width, "alvo", m.target))

	switch {
	case m.reconLoading:
		rows = append(rows, "", lipgloss.NewStyle().Foreground(colWarn).
			Render("⠋ kp-recon rodando de verdade contra "+m.target+"..."))
	case m.reconErr != nil:
		rows = append(rows, "", lipgloss.NewStyle().Foreground(colWarn).
			Render("erro: "+m.reconErr.Error()))
	default:
		for i, f := range m.findings {
			label := f.port
			if i == m.activeFind {
				label = "▸ " + label
			} else {
				label = "  " + label
			}
			rows = append(rows, row(width, label, ""))
		}
		rows = append(rows, row(width, "scan duration", m.scanDuration))
	}

	body := lipgloss.NewStyle().Width(width).Padding(1).
		Render(strings.Join(rows, "\n"))

	return lipgloss.NewStyle().
		Border(lipgloss.NormalBorder()).BorderForeground(colBorder).
		Render(lipgloss.JoinVertical(lipgloss.Left, header, body))
}

// renderRightPanel escolhe o conteúdo do painel direito pela fase ativa. Só a
// fase 4 (correlação) tem julgamento de LLM de verdade rodado hoje — as outras
// fases concluídas mostram uma nota real do estágio mecânico que rodou, sem
// fabricar progresso "ao vivo" (isso é binário real, não mockup: não fingimos
// um scan em andamento que não está acontecendo).
func (m model) renderRightPanel(width int) string {
	var header, body string
	switch m.activePhase {
	case 0:
		header = "HEALTH — CONCLUÍDO"
		body = "kp-health rodou e confirmou pré-requisitos (nmap, gh, ferramentas de scan)."
	case 1:
		header = "RECON — CONCLUÍDO"
		body = fmt.Sprintf("kp-recon rodou de verdade contra %s, %s. Saída à esquerda é a "+
			"real, sem edição.", m.target, m.scanDuration)
	case 2:
		switch {
		case m.vulnScanLoading:
			header = "VULN-SCAN — RODANDO"
			body = "⠋ kp-vuln-scan rodando de verdade (whatweb/curl/nikto, cada um com timeout " +
				"próprio) contra " + m.target + "..."
		case m.vulnScanErr != nil:
			header = "VULN-SCAN — ERRO"
			body = m.vulnScanErr.Error()
		case m.vulnScanDone:
			header = "VULN-SCAN — CONCLUÍDO"
			body = truncateForPanel(m.vulnScanOutput, 12)
		default:
			header = "VULN-SCAN — PENDENTE"
			body = "Navegue pra esta fase (→) pra rodar de verdade — dispara uma vez só, " +
				"reusa o output real do Stage 1 via stdin, não roda nmap de novo."
		}
	case 3:
		switch {
		case m.reconLoading || len(m.findings) == 0:
			header = "CVE-LOOKUP — PENDENTE"
			body = "Conclua o recon (Stage 1) antes — precisa dos achados nmap reais à esquerda."
		case m.cveLookupLoading:
			header = "CVE-LOOKUP — RODANDO"
			body = "⠋ kp-cve-lookup rodando de verdade (NVD --batch, produto|versão só quando " +
				"inequívoco nos achados do Stage 1)..."
		case m.cveLookupErr != nil:
			header = "CVE-LOOKUP — ERRO"
			body = truncateForPanel(m.cveLookupOutput+"\n\n"+m.cveLookupErr.Error(), 12)
		case m.cveLookupDone:
			header = "CVE-LOOKUP — CONCLUÍDO"
			body = truncateForPanel(m.cveLookupOutput, 12)
		default:
			header = "CVE-LOOKUP — PENDENTE"
			body = "Navegue pra esta fase (→) pra rodar de verdade — dispara uma vez só, " +
				"extrai produto+versão só quando inequívoco, nunca chuta dado ausente."
		}
	case 4:
		return m.renderContract(width)
	case 5:
		switch {
		case m.deepTestLoading:
			header = "DEEP-TEST — RODANDO"
			body = "⠋ kp-deep-test rodando (motor externo opt-in via subprocess) — " +
				"sem progresso fabricado; aguarde stdout/stderr reais..."
		case m.deepTestErr != nil:
			header = "DEEP-TEST — ERRO"
			body = truncateForPanel(m.deepTestPanelBody()+"\n\n"+m.deepTestErr.Error(), 12)
		case m.deepTestDone:
			header = "DEEP-TEST — CONCLUÍDO"
			body = truncateForPanel(m.deepTestPanelBody(), 12)
		default:
			header = "DEEP-TEST — CONFIRMAÇÃO OPT-IN"
			body = m.renderDeepTestConfirm(width)
		}
	case 6:
		switch {
		case !m.publishInputsReady():
			header = "PUBLISH — PENDENTE"
			body = "Conclua os Stages 1–3 (recon, vuln-scan, cve-lookup) antes — o export " +
				"usa só saída real já coletada, sem inventar severity/CVE no frontmatter."
		case m.publishLoading:
			header = "PUBLISH — RODANDO"
			body = "⠋ kp-recon-export-audience rodando de verdade (--format md, três variantes " +
				"dev/PMO/CISO)..."
		case m.publishErr != nil:
			header = "PUBLISH — ERRO"
			body = truncateForPanel(m.publishOutput+"\n\n"+m.publishErr.Error(), 12)
		case m.publishDone:
			header = "PUBLISH — CONCLUÍDO"
			body = truncateForPanel(m.publishOutput, 12)
		default:
			header = "PUBLISH — PENDENTE"
			body = "Navegue pra esta fase (→) pra rodar de verdade — dispara uma vez só, " +
				"corpo = recon + vuln-scan + cve-lookup sem editar; severity/cve no default."
		}
	default:
		header = "FASE DESCONHECIDA"
		body = fmt.Sprintf("Índice de fase inválido: %d", m.activePhase)
	}

	headerStyle := lipgloss.NewStyle().Background(colRaised).Foreground(colMuted).
		Width(width).Padding(0, 1).Render(header)
	bodyStyle := lipgloss.NewStyle().Width(width).Padding(1).Foreground(colText).
		Render(wrap(body, width-2))

	return lipgloss.NewStyle().
		Border(lipgloss.NormalBorder()).BorderForeground(colBorder).
		Render(lipgloss.JoinVertical(lipgloss.Left, headerStyle, bodyStyle))
}

func (m model) renderContract(width int) string {
	header := lipgloss.NewStyle().Background(colRaised).Foreground(colMuted).
		Width(width).Padding(0, 1).Render("STAGE 4 — CONTRATO DE SKILL")

	rules := []string{
		"✓ um alvo só — nunca escala pra rede",
		"✓ recon apenas — nunca explora",
		"✓ nunca fabrica CVE/exploit/mitigação sem evidência",
		"✓ ausência de dado É o achado",
	}

	prose := "(sem achado — recon ainda não concluiu)"
	if m.activeFind < len(m.findings) {
		answer := m.findings[m.activeFind].answer
		switch {
		case m.judging:
			answer = "⠋ julgando pelo harness (kp-validate-phased)..."
		case answer == "":
			answer = "(não julgado — tecla 'j' pra julgar este achado)"
		}
		prose = wrap(answer, width-2)
	}

	content := strings.Join(rules, "\n") + "\n\n" + prose
	body := lipgloss.NewStyle().Width(width).Padding(1).Foreground(colText).
		Render(content)

	return lipgloss.NewStyle().
		Border(lipgloss.NormalBorder()).BorderForeground(colBorder).
		Render(lipgloss.JoinVertical(lipgloss.Left, header, body))
}

func (m model) renderDeepTestConfirm(width int) string {
	warn := lipgloss.NewStyle().Foreground(colWarn).Render(
		"⚠ deep-test (Stage 5) — navegar até aqui NÃO dispara nada. Revise e confirme.")
	lines := []string{
		warn,
		"",
		m.renderSageRecommendationBlock(width - 2),
	}
	if lynxBlock := m.renderLynxRecommendationBlock(width - 2); lynxBlock != "" {
		lines = append(lines, "", lynxBlock)
	}
	lines = append(lines, "",
		row(width-2, "alvo (--target)", m.target),
		"",
		"escopo (--scope):",
		m.deepTestScopeInput.View(),
		"budget USD (--budget-usd):",
		m.deepTestBudgetInput.View(),
		"max turnos (--max-turns):",
		m.deepTestTurnsInput.View(),
		"instrução (--instruction, opcional):",
		m.deepTestInstructionInput.View(),
	)
	if m.deepTestConfirmErr != "" {
		lines = append(lines, "", lipgloss.NewStyle().Foreground(colWarn).
			Render(m.deepTestConfirmErr))
	}
	hk := lipgloss.NewStyle().Foreground(colHotkey).Render
	lines = append(lines, "",
		lipgloss.NewStyle().Foreground(colMuted).Render(
			fmt.Sprintf("%s alterna campo · %s confirma kp-deep-test · ←→ só navega (nunca dispara)",
				hk("Tab"), hk("S"))))
	return strings.Join(lines, "\n")
}

func (m model) renderSageRecommendationBlock(width int) string {
	label := lipgloss.NewStyle().Foreground(colMuted).Render("recomendação de escalação (informativa):")
	var body string
	switch {
	case m.sageTriageLoading:
		body = lipgloss.NewStyle().Foreground(colMuted).
			Render("⠋ consultando kp-sage-triage (timeout curto, não bloqueia confirmação)...")
	case m.sageTriageDisplay != "":
		body = wrap(m.sageTriageDisplay, width)
	default:
		body = lipgloss.NewStyle().Foreground(colMuted).
			Render("sem recomendação disponível")
	}
	return label + "\n" + body
}

func (m model) renderLynxRecommendationBlock(width int) string {
	if m.lynxQueryDisplay == "" {
		return ""
	}
	label := lipgloss.NewStyle().Foreground(colMuted).
		Render("histórico / retrieval (informativo — não confirma nada):")
	return label + "\n" + wrap(m.lynxQueryDisplay, width)
}

func (m model) renderFooter() string {
	hk := lipgloss.NewStyle().Foreground(colHotkey).Render
	base := fmt.Sprintf("%s fases  %s achado  %s julgar  %s sair",
		hk("←→"), hk("↑↓"), hk("j"), hk("q"))
	if m.activePhase == 5 && !m.deepTestLoading && !m.deepTestDone {
		base += fmt.Sprintf("  %s campo  %s confirmar deep-test", hk("Tab"), hk("S"))
	}
	return base
}

func row(width int, label, value string) string {
	if value == "" {
		return lipgloss.NewStyle().Width(width - 2).Render(label)
	}
	l := lipgloss.NewStyle().Foreground(colMuted).Render(label)
	v := lipgloss.NewStyle().Foreground(colText).Render(value)
	pad := width - 2 - lipgloss.Width(label) - lipgloss.Width(value)
	if pad < 1 {
		pad = 1
	}
	return l + strings.Repeat(" ", pad) + v
}

// truncateForPanel caps a real, potentially long tool output to maxLines so
// it fits the fixed-height panel layout — never edits/summarizes the kept
// lines, only cuts and says so with the real total count (nunca fabrica
// progresso, mesma disciplina do resto da TUI).
func truncateForPanel(s string, maxLines int) string {
	lines := strings.Split(strings.TrimRight(s, "\n"), "\n")
	if len(lines) <= maxLines {
		return s
	}
	kept := strings.Join(lines[:maxLines], "\n")
	return fmt.Sprintf("%s\n\n(saída truncada pra caber no painel — %d linhas reais no total, "+
		"conteúdo mostrado acima não foi editado)", kept, len(lines))
}

func wrap(s string, width int) string {
	if width < 20 {
		width = 20
	}
	words := strings.Fields(s)
	var lines []string
	var line string
	for _, w := range words {
		if len(line)+len(w)+1 > width {
			lines = append(lines, line)
			line = w
		} else if line == "" {
			line = w
		} else {
			line += " " + w
		}
	}
	if line != "" {
		lines = append(lines, line)
	}
	return strings.Join(lines, "\n")
}

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	os.Exit(runCLI(os.Args[1:], os.Stderr, func() error {
		_, err := tea.NewProgram(initialModel(), tea.WithAltScreen()).Run()
		return err
	}))
}
