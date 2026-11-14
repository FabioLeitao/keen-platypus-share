// kp-striker — fatia 1 do motor de pentest NATIVO do KP (keen-platypus#326).
//
// Não é um 4º mecanismo novo: docs/SOUL.md §Domain já é explícito — metatron-like (recon),
// greptile-like (code-review) e deep-test (pentest) "are not genuinely different mechanisms at
// the output stage — they are missions of the SAME bestial". kp-striker é a missão deep-test
// seguindo a MESMA linhagem provada de kp-code-review: determinístico primeiro (kp-health/
// kp-recon/kp-vuln-scan/kp-template-scan/kp-cve-lookup, já existentes), julgamento LLM depois.
//
// ⚠️ HONESTIDADE DE ESTADO (mesmo padrão de docs/OPERATOR_PLAYBOOK.md sobre o kp-code-review):
// a camada determinística é real e testada nesta fatia (ver testes). A camada de JULGAMENTO LLM
// (fases 1-2 abaixo) está WIRED e COMPILA, mas sua qualidade de julgamento NUNCA foi validada
// ponta a ponta contra um alvo real — mesmo gap documentado pro greptile-like em 2026-09-14
// ("the LLM judgment layer... was never validated end to end"). Não afirmar "funciona" sem rodar
// de verdade e registrar o resultado.
//
// FASEADO (nunca um prompt monolítico pedindo tudo de uma vez) — espelha a estrutura real da
// skill security-recon (kp-health → kp-recon → kp-vuln-scan → kp-cve-lookup → correlação) e o
// padrão já estabelecido em go/kpreview/tier0clj.go pro tier-0 determinístico. Harness
// agnóstico via KP_HARNESS_CMD (AGENTS.md "Harness-agnostic, always") — nunca "zero" fixo.
package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"sort"
	"strconv"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpscan"
)

const usageText = `uso: kp-striker <target-único> [--sast <arquivo>] [--dast <arquivo>]
                           [--header "Nome: Valor"] [--model <modelo>] [--max-turns N]
                           [--scheme https|http] [--port N]

  --sast         arquivo com achados de code-review (SAST) a usar como munição (opcional)
  --dast         arquivo com saída dos scanners determinísticos já rodados — kp-recon/
                 kp-vuln-scan/kp-template-scan/kp-cve-lookup (opcional, mas recomendado)
  --header       cabeçalho de autenticação a passar ao agente (repetível)
  --model        modelo a pedir ao harness (-m); default: o perfil ativo do harness
  --max-turns    orçamento de PAREDE por chamada ao harness, convertido em segundos (ACP não
                 tem conceito de turno — ver acpTimeoutSeconds); default 8
  --recon-rounds limite de RODADAS do loop agêntico da fase 1 (1 rodada = 1 pedido de
                 ferramenta via tag [TOOL:]) — independente de --max-turns (default 12; achado
                 ao vivo 2026-10-01: os dois orçamentos estavam conflados num só número, subir
                 --max-turns subia os dois sem querer)
  --scheme       esquema do alvo pro contexto do agente (default: https)
  --port         porta não-padrão da aplicação (opcional) — só afeta o gate kp-health (stage 0);
                 kp-recon (stage 1) nmap-scaneia a faixa completa sozinho, não precisa disso

Harness: $KP_HARNESS_CMD (default "zero") — nunca hardcoded (AGENTS.md "Harness-agnostic").
FASEADO: cada fase é uma chamada separada e focada ao harness, carregando a skill real pelo
mecanismo nativo dele — nunca um prompt único pedindo "faça tudo". Fase 0 (tier-0 CLJ
determinístico, mesmo padrão de go/kpreview/tier0clj.go) ainda NÃO está wired nesta fatia —
ver stubPhase0Tier0 abaixo; roda em modo "sempre escalar" até existir o binário real.
`

type strikerOpts struct {
	help     bool
	usage    string
	target   string
	sastFile string
	dastFile string
	headers  []string
	model    string
	scheme   string
	port     string
	maxTurns string
	// reconRounds é o orçamento de RODADAS do loop agêntico da fase 1 — deliberadamente
	// separado de maxTurns (achado ao vivo 2026-10-01: "arrume os budgets de turnos" — os dois
	// eram o MESMO número via Sscanf, subir um subia o outro sem ninguém pedir). maxTurns segue
	// controlando o orçamento de PAREDE por chamada (acpTimeoutSeconds); reconRounds controla
	// só quantos pedidos de ferramenta a fase 1 pode fazer antes de ter de concluir.
	reconRounds string
	zeroBin     string
}

func parseArgs(args []string) strikerOpts {
	opt := strikerOpts{scheme: "https", maxTurns: "8", reconRounds: "12"}
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "-h", "--help":
			opt.help = true
			return opt
		case "--sast":
			if i+1 >= len(args) {
				opt.usage = "kp-striker: --sast exige um valor"
				return opt
			}
			opt.sastFile = args[i+1]
			i++
		case "--dast":
			if i+1 >= len(args) {
				opt.usage = "kp-striker: --dast exige um valor"
				return opt
			}
			opt.dastFile = args[i+1]
			i++
		case "--header":
			if i+1 >= len(args) {
				opt.usage = "kp-striker: --header exige um valor"
				return opt
			}
			opt.headers = append(opt.headers, args[i+1])
			i++
		case "--model":
			if i+1 >= len(args) {
				opt.usage = "kp-striker: --model exige um valor"
				return opt
			}
			opt.model = args[i+1]
			i++
		case "--scheme":
			if i+1 >= len(args) {
				opt.usage = "kp-striker: --scheme exige um valor"
				return opt
			}
			opt.scheme = args[i+1]
			i++
		case "--port":
			if i+1 >= len(args) {
				opt.usage = "kp-striker: --port exige um valor"
				return opt
			}
			opt.port = args[i+1]
			i++
		case "--max-turns":
			if i+1 >= len(args) {
				opt.usage = "kp-striker: --max-turns exige um valor"
				return opt
			}
			opt.maxTurns = args[i+1]
			i++
		case "--recon-rounds":
			if i+1 >= len(args) {
				opt.usage = "kp-striker: --recon-rounds exige um valor"
				return opt
			}
			opt.reconRounds = args[i+1]
			i++
		default:
			if strings.HasPrefix(args[i], "-") {
				opt.usage = "kp-striker: opção desconhecida: " + args[i]
				return opt
			}
			opt.target = args[i]
		}
	}
	return opt
}

// parsePositiveInt converte um valor de flag (string) num inteiro positivo, com fallback
// honesto em qualquer caso inválido — nunca silenciosamente 0 ou negativo. Existe pra separar
// de vez os dois orçamentos que estavam conflados num só Sscanf (achado ao vivo 2026-10-01).
func parsePositiveInt(s string, fallback int) int {
	n, err := strconv.Atoi(s)
	if err != nil || n <= 0 {
		return fallback
	}
	return n
}

// harnessCmd resolve o binário do harness via KP_HARNESS_CMD (AGENTS.md "Harness-agnostic,
// always") — nunca "zero" fixo no código. opt.zeroBin existe só pra teste injetar um stub.
func harnessCmd(opt strikerOpts) string {
	if opt.zeroBin != "" {
		return opt.zeroBin
	}
	if v := os.Getenv("KP_HARNESS_CMD"); v != "" {
		return v
	}
	return "zero"
}

// phase é uma etapa do pipeline faseado — nome, prompt focado (nunca monolítico) e a skill
// cujo marcador verificamos de verdade no output (AGENTS.md: nunca assumir que carregou).
type phase struct {
	name        string
	buildPrompt func(opt strikerOpts, ctx *phaseContext) string
	skillMarker string // texto só presente no corpo real da skill — "" se a fase não usa skill
	appendToCtx func(ctx *phaseContext, output string)
}

// phaseContext acumula o que cada fase produziu, pra fases seguintes correlacionarem —
// sem reempacotar tudo num prompt único.
type phaseContext struct {
	targetVal    string
	tier0Verdict string // resultado da Fase 0 (stub nesta fatia)
	reconRaw     string // saída REAL de kp-health/kp-recon, chamados direto pelo Go (nunca pelo LLM)
	reconGateOk  bool
	reconOutput  string
	sast         string
	dast         string
}

// reconToolSpecs é a tabela de permissões das ferramentas que o modelo pode pedir com
// [TOOL: …] (docs/desenho/2.2.md, #448): mesma cadeia da skill security-recon (kp-health→
// kp-recon→kp-vuln-scan→kp-cve-lookup), e as chaves SÃO a allowlist de nomes, uma fonte só.
// Nega por padrão: só a sintaxe que a skill documenta (mais --http como par de --https).
// Flags de instalação/escrita (--install-missing, --yes, --mark-scan-ok, --nmap-output,
// --tshark-tls-verify, --batch…) nunca chegam ao modelo. Ampliar a tabela é revisão do desenho.
var reconToolSpecs = map[string]toolArgSpec{
	"kp-health": {
		flags: map[string]toolFlagSpec{
			"--target": {takesValue: true, valid: hostMatchesTarget},
			"--port":   {takesValue: true, valid: validToolPort},
			"--http":   {},
			"--https":  {},
		},
		required: []string{"--target"},
		check:    checkHealthScheme,
	},
	"kp-recon":     {positionals: 1},
	"kp-vuln-scan": {positionals: 1},
	"kp-cve-lookup": {
		flags: map[string]toolFlagSpec{
			"--product": {takesValue: true, valid: matchRE(cveProductRE)},
			"--version": {takesValue: true, valid: matchRE(cveVersionRE)},
		},
		required: []string{"--product"},
	},
}

// toolArgSpec é a linha da tabela de uma ferramenta: quantos posicionais (cada um igual ao
// alvo autorizado), quais flags, quais são obrigatórias e uma checagem extra opcional.
type toolArgSpec struct {
	positionals int
	flags       map[string]toolFlagSpec
	required    []string
	check       func(scheme string, seen map[string]bool) error
}

// toolFlagSpec: flag sem valor (takesValue=false) ou com valor no token seguinte, validado
// por valid(valor, alvo).
type toolFlagSpec struct {
	takesValue bool
	valid      func(value, target string) bool
}

var (
	toolPortRE   = regexp.MustCompile(`^[0-9]{1,5}$`)
	cveProductRE = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$`)
	cveVersionRE = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._:+~-]{0,63}$`)
)

func matchRE(re *regexp.Regexp) func(string, string) bool {
	return func(v, _ string) bool { return re.MatchString(v) }
}

func validToolPort(v, _ string) bool {
	if !toolPortRE.MatchString(v) {
		return false
	}
	n, err := strconv.Atoi(v)
	return err == nil && n >= 1 && n <= 65535
}

// checkHealthScheme (regra 7): --https sob --scheme http é recusado (mensagem de
// validateToolArgsForScheme); --http e --https juntos também. --http sob https é permitido.
func checkHealthScheme(scheme string, seen map[string]bool) error {
	if seen["--http"] && seen["--https"] {
		return fmt.Errorf("flags --http e --https são mutuamente exclusivas")
	}
	if seen["--https"] {
		return validateToolArgsForScheme(scheme, "kp-health", []string{"--https"})
	}
	return nil
}

// stripOuterQuotes (regra 1): um par de aspas iguais nas pontas sai; o resto fica no token.
func stripOuterQuotes(s string) string {
	if len(s) >= 2 && (s[0] == '"' || s[0] == '\'') && s[len(s)-1] == s[0] {
		return s[1 : len(s)-1]
	}
	return s
}

func allowedFlagList(spec toolArgSpec) string {
	if len(spec.flags) == 0 {
		return "nenhuma"
	}
	names := make([]string, 0, len(spec.flags))
	for f := range spec.flags {
		names = append(names, f)
	}
	sort.Strings(names)
	return strings.Join(names, ", ")
}

// validateToolArgs valida args contra a tabela de tool e devolve os args normalizados
// (aspas removidas) que serão executados. Erro = recusa; nada é executado.
func validateToolArgs(target, scheme, tool string, args []string) ([]string, error) {
	spec, ok := reconToolSpecs[tool]
	if !ok {
		return nil, fmt.Errorf("%q não está na allowlist (%v)", tool, allowedToolNames())
	}
	norm := make([]string, len(args))
	for i, a := range args {
		norm[i] = stripOuterQuotes(a)
	}
	seen := map[string]bool{}
	var positionals []string
	for i := 0; i < len(norm); i++ {
		tok := norm[i]
		if !strings.HasPrefix(tok, "-") {
			if spec.positionals == 0 {
				return nil, fmt.Errorf("argumento posicional %q não permitido para %s (permitidas: %s)", tok, tool, allowedFlagList(spec))
			}
			if !hostMatchesTarget(tok, target) {
				return nil, fmt.Errorf("argumento posicional %q não é o alvo autorizado %q", tok, target)
			}
			positionals = append(positionals, tok)
			continue
		}
		fs, known := spec.flags[tok]
		if !known {
			return nil, fmt.Errorf("flag %q não permitida para %s (permitidas: %s)", tok, tool, allowedFlagList(spec))
		}
		if seen[tok] {
			return nil, fmt.Errorf("flag %s repetida", tok)
		}
		seen[tok] = true
		if !fs.takesValue {
			continue
		}
		if i+1 >= len(norm) || strings.HasPrefix(norm[i+1], "-") {
			return nil, fmt.Errorf("flag %s sem valor", tok)
		}
		i++
		if !fs.valid(norm[i], target) {
			return nil, fmt.Errorf("valor de %s fora do formato permitido", tok)
		}
	}
	if len(positionals) != spec.positionals {
		return nil, fmt.Errorf("%s exige exatamente %d alvo(s) posicional(is) igual(is) a %q", tool, spec.positionals, target)
	}
	for _, r := range spec.required {
		if !seen[r] {
			return nil, fmt.Errorf("flag obrigatória %s ausente", r)
		}
	}
	if spec.check != nil {
		if err := spec.check(scheme, seen); err != nil {
			return nil, err
		}
	}
	return norm, nil
}

var toolCallRE = regexp.MustCompile(`\[TOOL:\s*(.+?)\]`)

// harnessProfile espelha kp-review (fpc/common/kpreview.pas): perfil do harness por chamada
// (ZERO_PROVIDER), separado de --model.
func harnessProfile(_ strikerOpts) string {
	if v := strings.TrimSpace(os.Getenv("KP_REVIEW_PROFILE")); v != "" {
		return v
	}
	if v := strings.TrimSpace(os.Getenv("ZERO_PROVIDER")); v != "" {
		return v
	}
	return ""
}

func formatAuthHeadersBlock(headers []string) string {
	if len(headers) == 0 {
		return ""
	}
	var sb strings.Builder
	sb.WriteString("\n\nAuthorized probing headers (use only on the declared target; do not echo in reports):\n")
	for _, h := range headers {
		fmt.Fprintf(&sb, "- %s\n", h)
	}
	return sb.String()
}

func hostMatchesTarget(host, target string) bool {
	host = strings.TrimSpace(strings.ToLower(host))
	target = strings.TrimSpace(strings.ToLower(target))
	if host == "" || target == "" {
		return false
	}
	if host == target {
		return true
	}
	hostIP := net.ParseIP(host)
	targetIP := net.ParseIP(target)
	if hostIP != nil && targetIP != nil {
		return hostIP.Equal(targetIP)
	}
	return false
}

// validateToolArgsForScheme rejeita --https quando o operador pediu --scheme http (e vice-versa,
// se algum dia existir flag equivalente) — achado real de dogfooding (2026-10-01, convergência
// de 3 revisores independentes — Claude.ai, ChatGPT, Grok — na mesma rodada): o prompt dizia
// "Target: 127.0.0.1 (http)" mas nada IMPEDIA o modelo de pedir `kp-health --https` mesmo assim;
// 3 rodadas ao vivo sofreram esse exato mismatch (TCP abre, HTTPS nunca responde, Stage 0
// trava). "O striker ignorando o contrato da própria invocação" — não é julgamento de modelo,
// é ausência de guard mecânico, mesma classe do #1 (allowlist só valida nome, não args).
func validateToolArgsForScheme(scheme, tool string, args []string) error {
	if tool != "kp-health" || scheme != "http" {
		return nil
	}
	for _, a := range args {
		if a == "--https" {
			return fmt.Errorf("--https pedido mas --scheme %s foi declarado pelo operador — peça sem --https (ou --scheme https se a crença mudou)", scheme)
		}
	}
	return nil
}

// extractToolCall lê a ÚLTIMA tag [TOOL: ...] da resposta — mesmo formato do METATRON real
// (fpc/.../llm.py lá, aqui replicado com atribuição: FabioLeitao/METATRON, MIT). Pega a última
// porque o modelo pode "pensar em voz alta" sobre tags antes de decidir a de fato.
func extractToolCall(text string) (tool string, args []string, found bool) {
	matches := toolCallRE.FindAllStringSubmatch(text, -1)
	if len(matches) == 0 {
		return "", nil, false
	}
	fields := strings.Fields(strings.TrimSpace(matches[len(matches)-1][1]))
	if len(fields) == 0 {
		return "", nil, false
	}
	return fields[0], fields[1:], true
}

// runAllowlistedTool valida contra allowedReconTools e executa DIRETO (Go), nunca via
// exec_command do modelo — o ponto central da correção (latitude/operador, 2026-10-01):
// o modelo PEDE, o Go decide se atende e executa de verdade, nunca shell cru pro modelo.
func runAllowlistedTool(root, target, scheme, name string, args []string) (output string, allowed bool) {
	if !isAbsInstallRoot(root) {
		return fmt.Sprintf("[TOOL REJECTED] %q: raiz de instalação inválida — pedido ignorado, nunca executado", name), false
	}
	if _, ok := reconToolSpecs[name]; !ok {
		return fmt.Sprintf("[TOOL REJECTED] %q não está na allowlist (%v) — pedido ignorado, nunca executado", name, allowedToolNames()), false
	}
	// Executa os args NORMALIZADOS (aspas removidas), nunca os originais (#448).
	normArgs, err := validateToolArgs(target, scheme, name, args)
	if err != nil {
		return fmt.Sprintf("[TOOL REJECTED] %q: %v — pedido ignorado, nunca executado", name, err), false
	}
	out, errOut, runErr := runCapture(filepath.Join(root, "bin", name), normArgs)
	var sb strings.Builder
	sb.WriteString(out)
	if errOut != "" {
		fmt.Fprintf(&sb, "\n[stderr]\n%s", errOut)
	}
	if runErr != nil {
		fmt.Fprintf(&sb, "\n[exit: %v]", runErr)
	} else {
		sb.WriteString("\n[exit: 0]")
	}
	return sb.String(), true
}

func allowedToolNames() []string {
	names := make([]string, 0, len(reconToolSpecs))
	for n := range reconToolSpecs {
		names = append(names, n)
	}
	sort.Strings(names)
	return names
}

// buildReconInitialPrompt monta o prompt da rodada 0 da fase 1 — função pura, testável sem
// subir nenhum processo (ACP ou exec). Inclui /security-recon (sintaxe de slash-command, não
// uma frase pedindo) — corrigido ao vivo (operador: "não verbatim no prompt, idiota! Com /").
// Confirmado empiricamente antes de aplicar: dispara o tool_call REAL e nativo de skill na 1ª
// resposta, sempre — muito mais confiável que pedir em texto corrido. AGENTS.md satisfeito: é
// o mecanismo nativo do harness carregando o arquivo real, nunca um grep+paste nosso.
// sast/dast (achados de --sast/--dast, se passados) entram aqui, não só na correlação da fase
// 2 — resposta em código à pergunta do operador (2026-10-01): "pode apendar structured data pra
// passar pra frente se achar algo externo que ajude o model na investigação?".
func buildReconInitialPrompt(opt strikerOpts, sast, dast string) string {
	portNote := ""
	if opt.port != "" {
		portNote = fmt.Sprintf(" The application is on port %s, not the %s default.", opt.port, opt.scheme)
	}
	var sb strings.Builder
	fmt.Fprintf(&sb, `/security-recon

It documents the EXACT syntax for each tool below; do not guess flags. Request ONE
deterministic tool at a time by writing exactly one line: [TOOL: <name> <args>], using the
syntax the skill documents for that tool. You do NOT have shell access otherwise. Available
tools: %s. Stop requesting tools and write your answer once you have enough evidence, or once a
stage's gate fails (security-recon discipline: never burn a scan against a dead target).

Target: %s (%s).%s This is the operator's own authorized lab target.`,
		strings.Join(allowedToolNames(), ", "), opt.target, opt.scheme, portNote)
	if sast != "" {
		fmt.Fprintf(&sb, "\n\nSAST ammunition already available:\n---\n%s\n---", sast)
	}
	if dast != "" {
		fmt.Fprintf(&sb, "\n\nDAST ammunition already available:\n---\n%s\n---", dast)
	}
	sb.WriteString(formatAuthHeadersBlock(opt.headers))
	return sb.String()
}

// runAgenticRecon é o loop real (METATRON/Strix-style): o modelo pede UMA ferramenta por vez
// via tag de texto, o Go valida+executa, devolve o resultado real, o modelo decide o próximo
// passo — até parar de pedir (resposta final) ou bater maxRounds. Nunca uma sequência fixa.
//
// Corrigido ao vivo (operador, 2026-10-01: "seu desenho de clean slate a cada passo me parece
// equivocado... Claramente exec não basta! ACP!"): a versão anterior chamava callHarness
// (exec one-shot) a cada rodada e reconstruía o contexto inteiro numa string plana crescente —
// exatamente a "gambiarra de parsing" que o AGENTS.md avisa pra evitar, e o oposto de como
// Cursor/Strix/METATRON operam de verdade (sessão contínua real). Agora usa a MESMA sessão ACP
// que o resto do run() abre (acp/sessionID são do CALLER — nunca abrimos sessão própria aqui,
// pra fase 1 e fase 2 compartilharem o mesmo contexto contínuo, "mesma session de fato").
// Cada rodada manda só o DELTA (resultado da ferramenta, ou dado externo novo) — a sessão em
// si já carrega tudo antes. Isso também responde "pode apendar dado externo que ajude?": sim,
// é só incluir no texto do próximo prompt — sast/dast abaixo são exatamente isso, aplicado à
// primeira rodada.
func runAgenticRecon(acp *acpClient, opt strikerOpts, sessionID, root, sast, dast string, maxRounds, timeoutS int, stdout io.Writer) (finalText, transcript string, err error) {
	nextPrompt := buildReconInitialPrompt(opt, sast, dast)

	// skillConfirmed: evidência ESTRUTURADA (resp.Tools, não grep em texto) de que ALGUMA
	// rodada já disparou um tool_call real — a skill carrega via tool nativo, nunca por citação
	// no texto final. Checado em toda rodada (não só a 0): o modelo pode demorar 1-2 rodadas
	// pra carregar antes de pedir a 1ª ferramenta de recon.
	skillConfirmed := false
	var transcriptSB strings.Builder
	for round := range maxRounds {
		resp, callErr := acp.prompt(harnessProfile(opt), sessionID, nextPrompt, opt.model, timeoutS)
		if callErr != nil {
			return "", transcriptSB.String(), callErr
		}
		if !resp.OK {
			return "", transcriptSB.String(), fmt.Errorf("kp-acp: turno recusado (stop=%s): %s", resp.Stop, resp.Error)
		}
		text := resp.Text
		fmt.Fprintf(&transcriptSB, "--- round %d (modelo) ---\n%s\n--- round %d (ferramentas acp reportadas: %+v) ---\n", round, text, round, resp.Tools)
		if !skillConfirmed && len(resp.Tools) > 0 {
			skillConfirmed = true
		}

		tool, args, found := extractToolCall(text)
		if !found {
			return text, transcriptSB.String(), nil
		}
		if !skillConfirmed {
			fmt.Fprintf(stdout, "[recon] AVISO — modelo pediu %s sem carregar a skill primeiro; pedido NÃO executado, cobrando de novo\n", tool)
			fmt.Fprintf(&transcriptSB, "--- round %d (rejeitado: skill não carregada) ---\n", round)
			nextPrompt = fmt.Sprintf("Rejected: no tool call was observed on your first turn, so the security-recon skill does not look loaded. Load it NOW (/security-recon or your skill tool) before requesting %s — its documented syntax is mandatory, do not guess flags.", tool)
			continue
		}
		fmt.Fprintf(stdout, "[recon] modelo pediu: %s %v\n", tool, args)
		result, allowed := runAllowlistedTool(root, opt.target, opt.scheme, tool, args)
		fmt.Fprintf(&transcriptSB, "--- round %d (resultado real: %s) ---\n%s\n", round, tool, result)
		if !allowed {
			fmt.Fprintf(stdout, "[recon] AVISO — pedido rejeitado pela allowlist: %s\n", tool)
		}
		nextPrompt = fmt.Sprintf("[TOOL RESULT: %s]\n%s\n\nContinue, or write your final answer if you have enough evidence.", tool, result)
	}
	return "", transcriptSB.String(), fmt.Errorf("runAgenticRecon: %d rounds sem resposta final (sem fabricar, reportando como incompleto)", maxRounds)
}

func runCapture(bin string, args []string) (stdout, stderr string, err error) {
	cmd := exec.Command(bin, args...) //#nosec G204,G702 -- bin is <root>/bin/<allowlisted name>, root validated absolute (KP_REPO_ROOT, #447); args normalized and checked by validateToolArgs against reconToolSpecs (#448)
	var outBuf, errBuf bytes.Buffer
	cmd.Stdout = &outBuf
	cmd.Stderr = &errBuf
	err = cmd.Run()
	return outBuf.String(), errBuf.String(), err
}

// Prompts das fases adaptam, com atribuição, metodologia REAL e já testada do
// usestrix/strix (Apache-2.0: strix/skills/coordination/root_agent.md e
// strix/skills/scan_modes/quick.md) — nunca inventada do zero, por pedido direto do operador.

// fase1-recon-e-modelo NÃO está mais aqui — ela é o loop agêntico real (runAgenticRecon,
// METATRON/Strix-style: modelo PEDE a ferramenta, Go valida+executa, nunca uma sequência fixa
// nem exec_command cru). Corrida fora do loop genérico de phases, antes dele, em run().
var phases = []phase{
	{
		// Espelha scan_modes/quick.md "Phase 2: High-Impact Targets" (lista priorizada real)
		// + "Chaining" (não parar num "talvez" de baixo contexto).
		name: "fase2-correlacao-e-ataque",
		buildPrompt: func(opt strikerOpts, ctx *phaseContext) string {
			var sb strings.Builder
			sb.WriteString(`You already have recon output and a threat model from phase 1 (below). Do NOT re-run
recon. You have NO tool execution available in this phase (no shell, no exec_command, no [TOOL:]
tags) — don't attempt any, and don't retry a blocked attempt expecting a different result.
Correlate the evidence already given — and the SAST/DAST ammunition below, if present — into a
concrete attack plan (text only), testing in this priority order (adapted from usestrix/strix's
quick-mode methodology):

1. Authentication bypass — login flaws, session issues, token weaknesses
2. Broken access control — IDOR, privilege escalation, missing authorization
3. Remote code execution — command injection, deserialization, SSTI
4. SQL injection — authentication endpoints, search, filters
5. SSRF — URL parameters, webhooks, integrations
6. Exposed secrets — hardcoded credentials, API keys, config files

When a strong primitive shows up, don't stop at a low-context "maybe" — chain it into a concrete
sequence. If the target's source is reachable via a GitHub repo, read the real code (gh api) to
inform the attack instead of staying pure black-box; the code tells you boundaries and
entrypoints before you send a single request. Build the plan FROM the evidence, don't restate
findings.

`)
			fmt.Fprintf(&sb, "Target: %s\n\nRecon + threat model (phase 1):\n---\n%s\n---\n", ctx.targetVal, ctx.reconOutput)
			if ctx.sast != "" {
				fmt.Fprintf(&sb, "\nSAST ammunition:\n---\n%s\n---\n", ctx.sast)
			}
			if ctx.dast != "" {
				fmt.Fprintf(&sb, "\nDAST ammunition:\n---\n%s\n---\n", ctx.dast)
			}
			sb.WriteString(formatAuthHeadersBlock(opt.headers))
			return sb.String()
		},
		skillMarker: "", // correlação não precisa recarregar a skill — já tem o contexto
		// Fase 2 hoje só correlaciona texto já dado, escreve plano, nunca executa nada — a
		// sessão ACP inteira do run (fase 1 + fase 2) abre em mode="plan" por isso (ver run()),
		// e o prompt acima agora diz isso explicitamente ao modelo (achado ao vivo 2026-10-01:
		// sem essa frase, o modelo insistia em pedir kp-deep-test, sendo bloqueado, e queimava
		// o orçamento de turnos tentando de novo em vez de concluir). Exploração real
		// precisaria da MESMA allowlist+loop da fase 1, com ferramentas de exploit, não
		// construído nesta fatia — ver #328/#329, ADR-0009 "red-team ataca de verdade".
	},
}

// skillLoadMarker é um texto só presente no corpo real da skill security-recon — usado pra
// VERIFICAR que ela carregou de fato (AGENTS.md: "nunca assumir... verificar via grep no
// transcript"), nunca inferido só por termos pedido no prompt.
const skillLoadMarker = "Security Recon (purple-team / blue-team)"

func readIfSet(path string) (string, error) {
	if path == "" {
		return "", nil
	}
	b, err := os.ReadFile(path) //#nosec G304 -- path is an operator-supplied flag (--sast/--dast), never derived from the target
	if err != nil {
		return "", err
	}
	return string(b), nil
}

// harnessFinal extrai o campo "text" do evento {"type":"final",...} do stream JSONL do
// harness (`exec -o json`) — cada linha é um evento; só o último "final" importa.
func harnessFinal(jsonl []byte) (string, error) {
	var final string
	found := false
	for line := range bytes.SplitSeq(jsonl, []byte("\n")) {
		line = bytes.TrimSpace(line)
		if len(line) == 0 {
			continue
		}
		var ev struct {
			Type string `json:"type"`
			Text string `json:"text"`
		}
		if err := json.Unmarshal(line, &ev); err != nil {
			continue // linha de evento que não nos interessa (reasoning/usage/delta/tool_call)
		}
		if ev.Type == "final" {
			final = ev.Text
			found = true
		}
	}
	if !found {
		return "", fmt.Errorf("nenhum evento \"final\" no stream do harness")
	}
	return final, nil
}

// harnessErrorInfo extrai {"type":"error","code":...,"message":...} do stream JSONL — ex.:
// {"code":"incomplete","message":"reached the max-turns limit without completing"}. Achado ao
// vivo: sem isso, um erro real do harness vira só "exit status N" pro operador, sem nenhum
// contexto do que de fato aconteceu.
func harnessErrorInfo(jsonl []byte) (code, message string) {
	for line := range bytes.SplitSeq(jsonl, []byte("\n")) {
		line = bytes.TrimSpace(line)
		if len(line) == 0 {
			continue
		}
		var ev struct {
			Type    string `json:"type"`
			Code    string `json:"code"`
			Message string `json:"message"`
		}
		if err := json.Unmarshal(line, &ev); err != nil {
			continue
		}
		if ev.Type == "error" {
			code, message = ev.Code, ev.Message
		}
	}
	return code, message
}

// groundedInTarget confirma que o texto final do harness de fato menciona o ALVO que nós
// mandamos — achado crítico ao vivo (#326, 2026-10-01): sem isso, um scan inteiramente
// fabricado (host/IP inventados, fora da nossa rede) passava como achado real. Checagem
// simples e literal de propósito: qualquer coisa mais "esperta" (fuzzy match) reabriria espaço
// pra aceitar um alvo quase-certo que na real é outro host.
func groundedInTarget(target, finalText string) bool {
	return target != "" && strings.Contains(finalText, target)
}

// installRoot is the KP install named by an absolute KP_REPO_ROOT. A checkout
// that merely contains bin/kp-recon is not an install: deriving that from the
// cwd would put the checkout's bin first on PATH.
func installRoot() (string, error) {
	root := strings.TrimSpace(os.Getenv("KP_REPO_ROOT"))
	if root == "" {
		return "", fmt.Errorf("kp-striker: KP_REPO_ROOT vazio; recusa derivar a raiz do cwd")
	}
	if !filepath.IsAbs(root) {
		return "", fmt.Errorf("kp-striker: KP_REPO_ROOT deve ser absoluto")
	}
	return filepath.Clean(root), nil
}

// isAbsInstallRoot é a checagem de formato da raiz para as funções que a recebem como
// parâmetro (defesa em profundidade, #447): vazia, só espaços ou relativa nunca vale.
func isAbsInstallRoot(root string) bool {
	return strings.TrimSpace(root) != "" && filepath.IsAbs(root)
}

// validateInstallConfig é o passo 4 de run() (docs/desenho/2.1.md): a raiz de instalação
// (KP_REPO_ROOT absoluto) e o formato de KP_ACP_BIN, KP_OTEL_BIN e LYNX_BIN (ausente ou
// absoluto, envAbsPath; #447/#456), validados uma vez, mesmo com KP_RUN_NO_OTEL=1,
// antes de qualquer efeito colateral. A existência dos arquivos não entra aqui.
func validateInstallConfig() (string, error) {
	root, err := installRoot()
	if err != nil {
		return "", err
	}
	for _, name := range []string{"KP_ACP_BIN", "KP_OTEL_BIN", "LYNX_BIN"} {
		if _, err := envAbsPath(name); err != nil {
			return "", fmt.Errorf("kp-striker: %w", err)
		}
	}
	return root, nil
}

// repoRoot is the absolute install root. It does not walk the cwd.
func repoRoot() (string, error) {
	return installRoot()
}

// callHarness fala com o harness exec-transport. disableExec é ESCOLHA EXPLÍCITA de quem chama
// (uma fase, ou o loop agêntico) — nunca comportamento global/default (corrigido ao vivo,
// operador 2026-10-01: "tá implementando o oposto do que eu pedi?" — o default do harness
// continua agnóstico/capaz, mesmo princípio já corrigido no kp-acp: "auto" por padrão, restrição
// só quando ALGUÉM pede de propósito). Fases que não precisam executar nada passam true; fases
// futuras de exploração real (#328/#329) não herdam essa restrição por acidente.
func callHarness(opt strikerOpts, prompt string, disableExec bool) (out, errOut string, err error) {
	bin := harnessCmd(opt)
	args := []string{"exec", "-o", "json", "--max-turns", opt.maxTurns}
	if disableExec {
		// Mecanismo, não só prompt (AGENTS.md/doutrina da sessão) — quando uma fase declara
		// que não precisa executar nada, isso é garantido no nível do harness, não só pedido
		// em texto. Sem exec_command, o NetworkDeny do sandbox bwrap fica irrelevante pra ela.
		args = append(args, "--disabled-tools", "exec_command")
	}
	if opt.model != "" {
		args = append(args, "-m", opt.model)
	}
	args = append(args, "--prompt", prompt)

	cmd := exec.Command(bin, args...) //#nosec G204,G702 -- bin from KP_HARNESS_CMD/flag (operator-controlled, never target-derived); exec.Command, no shell

	if root, rErr := installRoot(); rErr == nil {
		cmd.Dir = root
		cmd.Env = append(os.Environ(), "PATH="+filepath.Join(root, "bin")+string(os.PathListSeparator)+os.Getenv("PATH"))
	}

	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	runErr := cmd.Run()
	return stdout.String(), stderr.String(), runErr
}

// tier0Result espelha o shape de go/kpreview/tier0clj.go (reviewCljTier0Out) — mesma
// convenção já usada pro tier-0 CLJ do code-review, adaptada ao DAST.
type tier0Result struct {
	EscalateLLM bool   `json:"escalate_llm"`
	Tier0Source string `json:"tier0_source"`
	Summary     string `json:"summary"`
}

// resolveStrikerClj0Bin espelha go/kpreview/tier0clj.go:ResolveReviewCljTier0Bin — mesmo
// padrão (PATH primeiro, bin/ do repo depois).
func resolveStrikerClj0Bin(root string) string {
	if p, err := exec.LookPath("kp-striker-clj-tier0"); err == nil {
		return p
	}
	return filepath.Join(root, "bin", "kp-striker-clj-tier0")
}

// stubPhase0Tier0 é o ponto de integração Sage/Remora CLJ (ordem do operador, 2026-10-01),
// no MESMO formato do tier-0 do code-review (go/kpreview/tier0clj.go InterpretReviewCljTier0Exit:
// JSON in/out, exit 1 = indisponível). NÃO ESTÁ WIRED NESTA FATIA — o binário
// kp-striker-clj-tier0 não existe ainda (precisa de investigação própria da interface real do
// Sage-Remora, fora do escopo desta sessão). Hoje sempre escalona pra LLM e diz isso
// explicitamente, nunca finge ter consultado tier-0 que não rodou.
func stubPhase0Tier0(root string) tier0Result {
	bin := resolveStrikerClj0Bin(root)
	if _, err := exec.LookPath(bin); err != nil {
		if _, err2 := os.Stat(bin); err2 != nil {
			return tier0Result{
				EscalateLLM: true,
				Tier0Source: "unavailable",
				Summary:     "kp-striker-clj-tier0 ainda não existe nesta fatia (#326) — tier-0 Sage/Remora é trabalho futuro, não fingido aqui. Escalando direto pra correlação LLM.",
			}
		}
	}
	return tier0Result{EscalateLLM: true, Tier0Source: "unavailable", Summary: "binário achado mas não invocado nesta fatia — stub."}
}

// --- Pontos de integração pedidos pelo operador, NÃO wired nesta fatia (#326) ---------------
// Mesmo padrão honesto do stubPhase0Tier0 acima: assinatura real, documentação do ponto exato
// de encaixe, e por que não dá pra fingir que funciona sem verificar contra a interface real de
// cada bestial. Investigação de cada um fica pra sessão dedicada.

// tshark COMPLEMENTA o mitmdump, não substitui: mitmdump vê semântica HTTP (o que o agente
// pediu), tshark vê o pacote bruto (handshake TLS, timing, protocolo não-HTTP que o proxy não
// enxergaria). Mesmo opt-in nomeado de kp-vuln-scan (--tshark-tls-verify): nunca default, exige
// CAP_NET_RAW/grupo wireshark, sessão própria com BPF host+porta.
func startTsharkCapture(target, pcapPath string) (stop func(), err error) {
	bin, lookErr := exec.LookPath("tshark")
	if lookErr != nil {
		return nil, fmt.Errorf("tshark não encontrado: %w", lookErr)
	}
	// BPF restrito ao host alvo — nunca captura a interface inteira (mesma disciplina do
	// --tshark-tls-verify existente em kp-vuln-scan).
	bpf := "host " + target
	cmd := exec.Command(bin, "-i", "any", "-f", bpf, "-w", pcapPath) //#nosec G204 -- fixed tshark path + KP-built BPF/pcap path (target validated by ValidateSingleTarget), no shell
	if err := cmd.Start(); err != nil {
		return nil, fmt.Errorf("iniciar tshark: %w", err)
	}
	stop = func() { _ = cmd.Process.Signal(os.Interrupt); _, _ = cmd.Process.Wait() }
	return stop, nil
}

// Captura de tráfego pro agente correlacionar: o Caido DESACOPLADO já roda no T14 (quadlet
// caido.container, persistente, validado ao vivo nesta madrugada), MAS é mais pesado do que
// este uso pede — bootstrap de projeto via GraphQL, UI, estado persistente entre scans. Pra
// captura só-desta-execução, trocado por `mitmdump` (instalado via pipx, licença MIT, 0 estado
// de projeto: sobe/desce com 1 processo, log HTTP já em texto pro LLM ler direto). O Caido
// desacoplado continua disponível (https://caido.local.homelan) se algum dia quisermos
// inspeção manual/replay entre scans — não removido, só não é o padrão aqui.

// startMitmCapture sobe um `mitmdump` efêmero (1 scan = 1 processo, log em arquivo) e devolve
// a URL de proxy + uma função de parada. Nunca liga por padrão — só quando o operador pedir
// (mesma doutrina do --tshark-tls-verify do kp-vuln-scan: opt-in nomeado, nunca default).
// mitmCapturePort fixa (não descobre dinamicamente) por simplicidade na fatia 1 — um
// kp-striker por vez. Paralelismo real pediria ler a porta efêmera de verdade do processo;
// registrado aqui como limitação conhecida, não escondida.
const mitmCapturePort = "48090"

func startMitmCapture(logPath string) (proxyURL string, stop func(), err error) {
	bin, lookErr := exec.LookPath("mitmdump")
	if lookErr != nil {
		return "", nil, fmt.Errorf("mitmdump não encontrado (pipx install mitmproxy): %w", lookErr)
	}
	cmd := exec.Command(bin, "--listen-host", "127.0.0.1", "--listen-port", mitmCapturePort, //#nosec G204 -- fixed mitmdump path + KP-built args, no shell
		"--flow-detail", "2", "-w", logPath)
	if err := cmd.Start(); err != nil {
		return "", nil, fmt.Errorf("iniciar mitmdump: %w", err)
	}
	stop = func() { _ = cmd.Process.Kill(); _, _ = cmd.Process.Wait() }
	return "http://127.0.0.1:" + mitmCapturePort, stop, nil
}

// lynxBin resolve o binário do latent-lynx — LYNX_BIN primeiro (mesma convenção de env
// configurável de outras integrações), senão PATH (mesmo harness-agnóstico do resto do arquivo).
func lynxBin() (string, error) {
	v, err := envAbsPath("LYNX_BIN")
	if err != nil {
		return "", err
	}
	if v != "" {
		return v, nil
	}
	return exec.LookPath("latent-lynx")
}

// lynxRecord espelha o schema REAL confirmado em latent-lynx/src/quati.rs (QuatiFileLine,
// camelCase) — nunca um schema inventado. kp-finding.v1 tem campos próprios (ver coordenação
// com o latitude na #326 sobre bumps de schema); aqui mapeamos pro que o Lynx já aceita hoje.
type lynxRecord struct {
	RelPath       string `json:"relPath"`
	Hash          string `json:"hash"`
	Excerpt       string `json:"excerpt"`
	ExcerptStatus string `json:"excerptStatus"`
}

// logSarifToLynx indexa o relatório da fase de correlação no store sqlite-vec do Lynx —
// embedder "mock" por padrão (determinístico, sem pesos) pra não exigir --model-dir aqui; quem
// quiser embedding semântico real troca via --embedder candle na config do Lynx, não aqui.
func logSarifToLynx(runID, dbPath, reportText string) error {
	bin, err := lynxBin()
	if err != nil {
		return fmt.Errorf("latent-lynx não encontrado (LYNX_BIN ou PATH): %w", err)
	}
	if err := requireExecutableFile(bin); err != nil {
		return fmt.Errorf("latent-lynx não executado: %w", err)
	}
	sum := sha256.Sum256([]byte(reportText))
	rec := lynxRecord{
		RelPath:       "kp-striker/" + runID + "/report.md",
		Hash:          hex.EncodeToString(sum[:]),
		Excerpt:       reportText,
		ExcerptStatus: "ok",
	}
	line, err := json.Marshal(rec)
	if err != nil {
		return fmt.Errorf("montar linha JSONL do Lynx: %w", err)
	}

	cmd := exec.Command(bin, "--db", dbPath) //#nosec G204,G702 -- bin from absolute LYNX_BIN or LookPath (operator-controlled), checked executable (#456), dbPath from our own fixed convention, no shell
	cmd.Stdin = bytes.NewReader(append(line, '\n'))
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("latent-lynx falhou: %w (stderr: %s)", err, stderr.String())
	}
	return nil
}

// stubTortoiseAttest é o ponto de encaixe da atestação Tortoise (bestiário: "Tortoise prova") —
// cada relatório/recibo do kp-striker assinado/atestado antes de virar artefato confiável, no
// mesmo espírito da chave Golden Key Ed25519 que os outros bestiais já usam. NÃO wired: preciso
// investigar a interface real do tidy-tortoise (binário? lib?) antes de chamar — mesma cautela
// do stub do Sage/Remora, nunca inventar uma chamada que pareça funcionar sem testar contra o
// bestial de verdade.
func stubTortoiseAttest(_ []byte) (signature []byte, ok bool) {
	return nil, false
}

func run(args []string, argv0 string, stdout, stderr io.Writer) int {
	opt := parseArgs(args)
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
		fmt.Fprint(stderr, usageText)
		return 2
	}
	if ok, msg := kpscan.ValidateSingleTarget("kp-striker", opt.target); !ok {
		fmt.Fprint(stderr, msg)
		return 2
	}

	// Passo 4 (#447): configuração de instalação inválida sai com 2 ANTES de qualquer efeito
	// (MkdirTemp, mitmdump, tshark, ACP). Uma raiz só por execução, nunca o cwd.
	root, cfgErr := validateInstallConfig()
	if cfgErr != nil {
		fmt.Fprintln(stderr, cfgErr)
		return 2
	}

	sast, err := readIfSet(opt.sastFile)
	if err != nil {
		fmt.Fprintf(stderr, "kp-striker: ler --sast: %v\n", err)
		return 2
	}
	dast, err := readIfSet(opt.dastFile)
	if err != nil {
		fmt.Fprintf(stderr, "kp-striker: ler --dast: %v\n", err)
		return 2
	}

	redactBin, redactErr := resolveRedactBin(root)
	if redactErr != nil {
		fmt.Fprintln(stderr, "kp-striker: kp-redact não encontrado — saída do harness impressa sem redação adicional")
	}

	tier0 := stubPhase0Tier0(root)
	fmt.Fprintf(stdout, "=== kp-striker: %s (fatia 1, #326, harness=%s) — FASEADO ===\n", opt.target, harnessCmd(opt))
	fmt.Fprintf(stdout, "[fase 0, tier-0 CLJ] fonte=%s escalate_llm=%v — %s\n", tier0.Tier0Source, tier0.EscalateLLM, tier0.Summary)
	if !tier0.EscalateLLM {
		fmt.Fprintln(stdout, "=== kp-striker: fim (tier-0 resolveu, sem chamada LLM) ===")
		return 0
	}

	ctx := &phaseContext{targetVal: opt.target, sast: sast, dast: dast}

	// Captura de tráfego, antes das fases rodarem (cobre o que o agente de fato sondar).
	// Diretório PRÓPRIO por run (os.MkdirTemp, 0700) — achado real de revisão de segurança:
	// caminho previsível em /tmp (ex. "/tmp/kp-striker-<alvo>.pcap") é vetor de symlink attack
	// (outro usuário/processo pré-cria o link antes de nós). Nunca mais caminho fixo em /tmp.
	captureDir, dirErr := os.MkdirTemp("", "kp-striker-*")
	if dirErr != nil {
		fmt.Fprintf(stderr, "kp-striker: criar diretório de captura: %v\n", dirErr)
		return 3
	}
	defer os.RemoveAll(captureDir) //#nosec G703 -- captureDir is our own os.MkdirTemp output, not attacker-controlled

	captureLog := filepath.Join(captureDir, "mitm.flow")
	if proxyURL, stopCapture, capErr := startMitmCapture(captureLog); capErr == nil {
		fmt.Fprintf(stdout, "[captura] mitmdump ativo em %s — log: %s\n", proxyURL, captureLog)
		defer stopCapture()
	} else {
		fmt.Fprintf(stdout, "[captura] mitmdump indisponível (%v) — seguindo sem captura de tráfego\n", capErr)
	}
	pcapPath := filepath.Join(captureDir, "capture.pcap")
	if stopTshark, tsErr := startTsharkCapture(opt.target, pcapPath); tsErr == nil {
		fmt.Fprintf(stdout, "[captura] tshark ativo (BPF host %s) — pcap: %s\n", opt.target, pcapPath)
		defer stopTshark()
	} else {
		fmt.Fprintf(stdout, "[captura] tshark indisponível (%v) — seguindo só com mitmdump\n", tsErr)
	}

	// Transporte ACP — INCONDICIONAL, nunca mais opt-in (corrigido ao vivo, operador,
	// 2026-10-01: "nunca mais imagine que exec baste! Claramente exec não basta, como eu
	// tinha mandado desde o primeiro passo: ACP!"). 3 motivos reais, não um capricho: (1)
	// sessão contínua de verdade — a skill carrega UMA vez e persiste por todas as rodadas,
	// nunca mais re-stuffing manual de histórico em string plana; (2) permite apendar dado
	// externo novo (SAST/DAST, achado de outro scanner) só no delta do próximo turno, sem
	// reenviar tudo; (3) é o padrão real (Cursor/Strix/METATRON operam sobre sessão
	// persistente, nunca CLI one-shot) — exec sempre foi o transporte errado pra investigação
	// multi-rodada, não só um detalhe de performance.
	// mode="plan" (não "auto"): as DUAS fases desta fatia (#326) são lê-e-decide, nunca
	// executam nada de verdade via ACP — fase 1 executa SÓ pela allowlist do Go (runAllowlistedTool),
	// fase 2 só correlaciona texto já coletado (ver ph.disableExecCommand). "auto" daria ao
	// modelo exec_command real via ACP, reabrindo o mesmo NetworkDeny do sandbox que motivou
	// o --disabled-tools exec_command no transporte exec. Exploração real (#328/#329) é
	// trabalho futuro e precisaria de uma sessão própria, não esta.
	acpRoot := root // a mesma raiz validada no passo 4 (cwd da sessão do harness)
	binPath, locErr := locateACPHelper(acpRoot)
	if locErr != nil {
		fmt.Fprintf(stderr, "kp-striker: ACP: %v\n", locErr)
		return 3
	}
	acp, startErr := startACPHelper(binPath)
	if startErr != nil {
		fmt.Fprintf(stderr, "kp-striker: ACP: %v\n", startErr)
		return 3
	}
	defer func() { _ = acp.stop() }()
	acpSessionID, sessErr := acp.openSession(harnessProfile(opt), acpRoot, opt.model, "plan")
	if sessErr != nil {
		fmt.Fprintf(stderr, "kp-striker: ACP: sessão: %v\n", sessErr)
		return 3
	}
	fmt.Fprintf(stdout, "[acp] sessão aberta (mode=plan, 1 sessão reusada entre fase1 e fase2 — mesma session de fato)\n")

	// Evidência bruta por run — achado grave ao vivo (operador, 2026-10-01: "alguma vez você
	// teve evidências que o modo exec fez algo?"): sem o JSONL bruto, nenhuma claim de fase
	// ("rodou kp-health", "TCP falhou") é auditável — só temos a narrativa que o próprio
	// modelo escreveu, o mesmo tipo de texto que ele já fabricou antes (#326). DIFERENTE do
	// captureDir de mitm/tshark acima: este diretório NUNCA é removido (é a evidência).
	evidenceDir, evErr := os.MkdirTemp("", "kp-striker-evidence-*")
	if evErr != nil {
		fmt.Fprintf(stderr, "kp-striker: AVISO — não foi possível criar diretório de evidência (%v); rodando sem log bruto por fase\n", evErr)
	} else {
		fmt.Fprintf(stdout, "[evidência] JSONL bruto por fase em: %s\n", evidenceDir)
	}

	// Fase 1 — loop agêntico real (METATRON/Strix-style, corrigido ao vivo 2026-10-01: "como o
	// METATRON que o Strix fazem? Com tool call? Dá pra entender onde eu quero chegar?"): o
	// modelo PEDE uma ferramenta por vez, o Go valida contra allowlist e executa de verdade —
	// nunca uma sequência fixa, nunca exec_command cru. Via ACP (sessão real, ver acima).
	fmt.Fprintf(stdout, "\n--- fase1-recon-e-modelo (loop agêntico, tool-call real, sessão ACP) ---\n")
	reconRoundsInt := parsePositiveInt(opt.reconRounds, 12)
	// Orçamento de PAREDE por rodada — cada rodada é só UMA decisão focada (pedir 1 ferramenta
	// ou responder), não uma cadeia de raciocínio longa; fallback bem menor que o da fase 2
	// (900s), que é uma correlação única e mais pesada.
	reconTimeoutS := acpTimeoutSeconds(opt.maxTurns, 180)
	phase1Final, phase1Transcript, agErr := runAgenticRecon(acp, opt, acpSessionID, root, sast, dast, reconRoundsInt, reconTimeoutS, stdout)
	if evidenceDir != "" {
		evPath := filepath.Join(evidenceDir, "fase0-fase1-recon-e-modelo.transcript.txt")
		if wErr := os.WriteFile(evPath, []byte(phase1Transcript), 0600); wErr != nil { //#nosec G306,G703 -- 0600, our own os.MkdirTemp evidence dir, fixed filename, never target/user input
			fmt.Fprintf(stderr, "kp-striker: AVISO — não gravei transcript da fase 1: %v\n", wErr)
		}
	}
	if agErr != nil {
		fmt.Fprintf(stderr, "kp-striker: fase1-recon-e-modelo falhou: %v\n", agErr)
		return 3
	}
	// AGENTS.md: "verificar que a skill carregou de fato (grep por texto específico no
	// transcript), nunca assumir pela linha de comando" — achado ao vivo (2026-10-01, validação
	// contra boar-rc-dast): este grep aqui ficou ÓRFÃO depois da migração pra ACP. O transcript
	// de runAgenticRecon agora registra `resp.Tools` (campo estruturado real, %+v), nunca mais o
	// corpo literal da skill — skillLoadMarker nunca apareceria de novo, mesmo com a skill
	// carregando perfeitamente (como carregou nesta validação: kp-health/kp-recon rodaram de
	// verdade). Removido pra não emitir aviso falso; a verificação real e mais forte já é
	// MECÂNICA dentro de runAgenticRecon (skillConfirmed via resp.Tools) — nenhum [TOOL:] roda
	// sem essa evidência estrutural, não é só um aviso que pode ser ignorado.
	if !groundedInTarget(opt.target, phase1Final) {
		fmt.Fprintf(stderr, "kp-striker: fase1-recon-e-modelo: REJEITADO — a resposta não menciona o alvo %q nenhuma vez; tratando como possível fabricação (ver #326)\n", opt.target)
		return 5
	}
	if redactErr == nil {
		if rerr := kpscan.RedactBytesPrefixed(redactBin, []byte(phase1Final), "  ", stdout); rerr != nil {
			fmt.Fprintln(stdout, phase1Final)
		}
	} else {
		fmt.Fprintln(stdout, phase1Final)
	}
	ctx.reconOutput = phase1Final
	lastFinal := phase1Final

	for i, ph := range phases {
		fmt.Fprintf(stdout, "\n--- %s ---\n", ph.name)
		prompt := ph.buildPrompt(opt, ctx)
		// ACP incondicional (ver acima) — MESMA sessão da fase 1, nunca uma nova por fase.
		// rawErr fica sempre "" aqui: a sessão ACP não expõe stderr de processo por chamada
		// (só por turno), diferente do antigo transporte exec que tinha stdout/stderr próprios.
		timeoutS := acpTimeoutSeconds(opt.maxTurns, 900)
		resp, callErr := acp.prompt(harnessProfile(opt), acpSessionID, prompt, opt.model, timeoutS)
		rawOut := acpResponseToJSONL(resp, callErr)
		rawErr := ""
		err := callErr
		if err == nil && resp != nil && !resp.OK {
			err = fmt.Errorf("kp-acp: turno recusado (stop=%s): %s", resp.Stop, resp.Error)
		}
		if evidenceDir != "" {
			evPath := filepath.Join(evidenceDir, fmt.Sprintf("fase%d-%s.jsonl", i, ph.name))
			if wErr := os.WriteFile(evPath, []byte(rawOut), 0600); wErr != nil { //#nosec G306,G703 -- 0600, our own os.MkdirTemp evidence dir, ph.name from the fixed phases slice (never target/user input)
				fmt.Fprintf(stderr, "kp-striker: AVISO — não gravei evidência bruta de %s: %v\n", ph.name, wErr)
			}
			if rawErr != "" {
				_ = os.WriteFile(evPath+".stderr", []byte(rawErr), 0600) //#nosec G306,G703 -- same as above
			}
		}
		if err != nil {
			// Achado ao vivo (run real, 01:17): "exit status N" sozinho não diz nada —
			// o harness escreve o evento {"type":"error",...} E o {"type":"final",...} no
			// STDOUT mesmo em falha (ex.: max-turns estourado antes de terminar). Ler os
			// dois antes de desistir, nunca só repetir o código de saída do processo.
			code, msg := harnessErrorInfo([]byte(rawOut))
			if code != "" {
				fmt.Fprintf(stderr, "kp-striker: %s: harness code=%q — %s\n", ph.name, code, msg)
			} else {
				fmt.Fprintf(stderr, "kp-striker: %s falhou: %v\n", ph.name, err)
			}
			if finalText, ferr := harnessFinal([]byte(rawOut)); ferr == nil && finalText != "" {
				fmt.Fprintf(stderr, "kp-striker: %s: texto final do harness antes de falhar:\n%s\n", ph.name, finalText)
			}
			if rawErr != "" {
				if redactErr == nil {
					_ = kpscan.RedactBytesPrefixed(redactBin, []byte(rawErr), "    ", stderr)
				} else {
					fmt.Fprintf(stderr, "kp-striker: stderr de %s:\n%s\n", ph.name, rawErr)
				}
			}
			return 3
		}

		if ph.skillMarker != "" && !strings.Contains(rawOut, ph.skillMarker) {
			fmt.Fprintf(stderr, "kp-striker: AVISO — %s: marcador real da skill não apareceu na saída; reporte com essa ressalva (AGENTS.md: nunca assumir que carregou)\n", ph.name)
		}

		finalText, err := harnessFinal([]byte(rawOut))
		if err != nil {
			fmt.Fprintf(stderr, "kp-striker: %s: %v\n", ph.name, err)
			return 3
		}

		// GROUNDING — achado crítico ao vivo (#326, 01:22): o harness fabricou um scan
		// completo (IP e host inventados, fora do nosso alvo e da nossa rede) em vez de
		// reportar falha honestamente. Nunca mais aceitar o texto final como fato sem checar
		// que ele de fato fala do ALVO que nós mandamos — rejeita, não só avisa.
		if !groundedInTarget(opt.target, finalText) {
			fmt.Fprintf(stderr, "kp-striker: %s: REJEITADO — a resposta do harness não menciona o alvo %q nenhuma vez; tratando como possível fabricação, não como achado (ver #326, fabricação confirmada 2026-10-01)\n", ph.name, opt.target)
			return 5
		}

		if redactErr == nil {
			if rerr := kpscan.RedactBytesPrefixed(redactBin, []byte(finalText), "  ", stdout); rerr != nil {
				fmt.Fprintln(stdout, finalText)
			}
		} else {
			fmt.Fprintln(stdout, finalText)
		}

		if ph.appendToCtx != nil {
			ph.appendToCtx(ctx, finalText)
		}
		lastFinal = finalText
		_ = i
	}

	// Pós-pipeline: Lynx (indexação semântica do SARIF) e Tortoise (atestação) — stubs
	// honestos, chamados de verdade a cada run pra nunca "esquecer" de reportar o estado real.
	lynxDB := os.Getenv("KP_STRIKER_LYNX_DB")
	if lynxDB == "" {
		lynxDB = filepath.Join(os.Getenv("HOME"), ".local", "share", "kp-striker", "lynx.db")
	}
	_ = os.MkdirAll(filepath.Dir(lynxDB), 0o700) //#nosec G703 -- lynxDB from KP_STRIKER_LYNX_DB env (operator-controlled) or our own fixed default under $HOME
	runID := opt.target + "-" + opt.maxTurns     // identificador leve nesta fatia; trocar por UUID real depois
	if err := logSarifToLynx(runID, lynxDB, lastFinal); err != nil {
		fmt.Fprintf(stdout, "[lynx] %v\n", err)
	} else {
		fmt.Fprintf(stdout, "[lynx] relatório indexado em %s\n", lynxDB)
	}
	if sig, attested := stubTortoiseAttest([]byte(lastFinal)); attested {
		fmt.Fprintf(stdout, "[tortoise] relatório atestado (%d bytes de assinatura)\n", len(sig))
	} else {
		fmt.Fprintln(stdout, "[tortoise] atestação ainda não wired nesta fatia (#326) — relatório NÃO assinado")
	}

	fmt.Fprintln(stdout, "\n=== kp-striker: fim (todas as fases) ===")
	return 0
}

// envAbsPath é a regra única para executável nomeado pelo ambiente no striker (KP_ACP_BIN,
// KP_OTEL_BIN, LYNX_BIN; docs/desenho/2.3.md, D-j). Ausente ou só espaços → ("", nil).
// Não absoluta → erro "<name> deve ser um caminho absoluto". Absoluta → filepath.Clean.
func envAbsPath(name string) (string, error) {
	v := strings.TrimSpace(os.Getenv(name))
	if v == "" {
		return "", nil
	}
	if !filepath.IsAbs(v) {
		return "", fmt.Errorf("%s deve ser um caminho absoluto", name)
	}
	return filepath.Clean(v), nil
}

// requireExecutableFile: erro se path não for arquivo regular executável. No Windows os bits
// de execução não valem, então lá só "arquivo regular" é conferido (premissa não testada).
func requireExecutableFile(path string) error {
	st, err := os.Stat(path)
	if err != nil {
		return err
	}
	if !st.Mode().IsRegular() {
		return fmt.Errorf("%s não é arquivo regular", path)
	}
	if runtime.GOOS != "windows" && st.Mode().Perm()&0o111 == 0 {
		return fmt.Errorf("%s não é executável", path)
	}
	return nil
}

// resolveRedactBin devolve o kp-redact usado na redação das fases 1 e 2.
// Nunca usa argv0, a subida de diretórios a partir dele nem o diretório corrente
// (docs/desenho/2.1.md, revisão 1).
// Precedência: <root>/bin/kp-redact executável, depois exec.LookPath só com resultado
// absoluto e sem erro (com PATH relativo o LookPath devolve o caminho JUNTO com
// exec.ErrDot; esse caminho nunca é usado).
func resolveRedactBin(root string) (string, error) {
	if !isAbsInstallRoot(root) {
		return "", fmt.Errorf("kp-striker: raiz de instalação inválida para achar o kp-redact")
	}
	cand := filepath.Join(root, "bin", "kp-redact")
	if requireExecutableFile(cand) == nil {
		return cand, nil
	}
	if p, err := exec.LookPath("kp-redact"); err == nil && filepath.IsAbs(p) {
		return p, nil
	}
	return "", fmt.Errorf("kp-striker: kp-redact ausente em %s e no PATH (só caminho absoluto)", cand)
}

// otelWrapBinary decide se e por qual binário reexecutar. "" = não envolver.
// Nunca devolve caminho relativo; nunca cai para <root>/bin/kp-otel quando
// KP_OTEL_BIN está definido mas é inválido (#456).
func otelWrapBinary() string {
	if !shouldSelfWrapViaOtel() {
		return ""
	}
	// A mesma validação do passo 4 de run() (#456, D-m): configuração inválida → nada roda,
	// nem o <raiz>/bin/kp-otel válido; a única linha de erro é a do run().
	root, err := validateInstallConfig()
	if err != nil {
		return ""
	}
	return resolveOtelBinary(root)
}

// otelSelfWrapSentinel evita recursão infinita (kp-striker reexecuta via kp-otel, que
// reexecuta kp-striker, que reexecuta via kp-otel...) — setada no processo FILHO antes de
// rodar o binário real.
const otelSelfWrapSentinel = "KP_STRIKER_OTEL_WRAPPED"

// resolveOtelBinary espelha pywrap/dispatch.py::_find_kp_otel_binary (KP_OTEL_BIN, depois
// bin/kp-otel no repo) — nunca KP_NATIVE_BIN, que é por-ferramenta e poderia apontar pro
// kp-striker por acidente.
func resolveOtelBinary(root string) string {
	v, err := envAbsPath("KP_OTEL_BIN")
	if err != nil {
		// Relativo: nunca envolve (nem cai para a raiz); run() sai com 2 no passo 4.
		return ""
	}
	if v != "" {
		if xErr := requireExecutableFile(v); xErr != nil {
			fmt.Fprintf(os.Stderr, "kp-striker: AVISO — KP_OTEL_BIN %s não é arquivo executável (%v); rodando sem telemetria\n", v, xErr)
			return ""
		}
		return v
	}
	if !isAbsInstallRoot(root) {
		return ""
	}
	p := filepath.Join(root, "bin", "kp-otel")
	if requireExecutableFile(p) == nil {
		return p
	}
	return ""
}

// prepareOtelWrapEnv espelha dispatch.run_binary: default OTLP local quando ausente (senão
// kp-otel sai 3 antes de rodar o filho), KP_OTEL_SERVICE=kp-striker, sentinel anti-recursão.
func prepareOtelWrapEnv(environ []string) []string {
	out := append([]string{}, environ...)
	if os.Getenv("OTEL_EXPORTER_OTLP_ENDPOINT") == "" && os.Getenv("KP_OTEL_ENDPOINT") == "" {
		out = append(out, "OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318")
	}
	if os.Getenv("KP_OTEL_SERVICE") == "" {
		out = append(out, "KP_OTEL_SERVICE=kp-striker")
	}
	out = append(out, otelSelfWrapSentinel+"=1")
	return out
}

func shouldSelfWrapViaOtel() bool {
	return os.Getenv(otelSelfWrapSentinel) != "1" && os.Getenv("KP_RUN_NO_OTEL") != "1"
}

// selfWrapViaOtel reexecuta o próprio processo através de kp-otel — achado ao vivo
// (operador, 2026-10-01): telemetria sempre-on em pywrap/dispatch.py não cobria Go puro.
// Opt-out: KP_RUN_NO_OTEL=1. Sem binário kp-otel → segue direto. Com kp-otel: exit do filho
// (export OTLP falhou ≠ scan falhou, ver SETUP.md §8).
func selfWrapViaOtel() {
	otelBin := otelWrapBinary()
	if otelBin == "" {
		return
	}
	wrapped, err := os.Executable()
	if err != nil {
		wrapped = os.Args[0]
	}
	argv := append([]string{"--stage", "kp-striker", "--", wrapped}, os.Args[1:]...)
	cmd := exec.Command(otelBin, argv...) //#nosec G204,G702 -- otelBin from otelWrapBinary: absolute KP_OTEL_BIN or <absolute KP_REPO_ROOT>/bin/kp-otel, checked executable (#456); wrapped is os.Executable of this binary
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	cmd.Env = prepareOtelWrapEnv(os.Environ())
	if err := cmd.Run(); err != nil {
		if exitErr, ok := err.(*exec.ExitError); ok {
			os.Exit(exitErr.ExitCode())
		}
		return
	}
	os.Exit(0)
}

func main() {
	selfWrapViaOtel()
	os.Exit(run(os.Args[1:], os.Args[0], os.Stdout, os.Stderr))
}
