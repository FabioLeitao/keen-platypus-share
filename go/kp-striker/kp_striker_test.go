package main

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"testing"
)

func TestHarnessFinal_ExtractsLastFinalEvent(t *testing.T) {
	stream := strings.Join([]string{
		`{"delta":"thinking...","type":"reasoning"}`,
		`{"delta":"draft text","type":"text"}`,
		`{"prompt_tokens":10,"type":"usage"}`,
		`{"text":"final report text","type":"final"}`,
		`{"exit_code":0,"type":"done"}`,
	}, "\n")

	got, err := harnessFinal([]byte(stream))
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if got != "final report text" {
		t.Fatalf("got %q, want %q", got, "final report text")
	}
}

func TestHarnessFinal_NoFinalEvent(t *testing.T) {
	_, err := harnessFinal([]byte(`{"delta":"x","type":"reasoning"}`))
	if err == nil {
		t.Fatal("expected error when no final event present")
	}
}

func TestHarnessCmd_DefaultsToZero(t *testing.T) {
	os.Unsetenv("KP_HARNESS_CMD")
	if got := harnessCmd(strikerOpts{}); got != "zero" {
		t.Fatalf("default harness = %q, want \"zero\"", got)
	}
}

func TestHarnessCmd_HonorsEnvVar(t *testing.T) {
	// AGENTS.md "Harness-agnostic, always": never a fixed "zero" string — must read
	// KP_HARNESS_CMD so a future contributor can swap harness without touching this file.
	t.Setenv("KP_HARNESS_CMD", "some-other-harness")
	if got := harnessCmd(strikerOpts{}); got != "some-other-harness" {
		t.Fatalf("harnessCmd ignored KP_HARNESS_CMD: got %q", got)
	}
}

func TestHarnessCmd_ExplicitFlagWinsOverEnv(t *testing.T) {
	t.Setenv("KP_HARNESS_CMD", "env-harness")
	if got := harnessCmd(strikerOpts{zeroBin: "flag-harness"}); got != "flag-harness" {
		t.Fatalf("explicit zeroBin should win over env var: got %q", got)
	}
}

func TestResolveStrikerClj0Bin_FallsBackToRepoBin(t *testing.T) {
	got := resolveStrikerClj0Bin("/some/repo/root")
	want := "/some/repo/root/bin/kp-striker-clj-tier0"
	if got != want {
		t.Fatalf("resolveStrikerClj0Bin() = %q, want %q", got, want)
	}
}

func TestStubPhase0Tier0_EscalatesWhenBinMissing(t *testing.T) {
	// No kp-striker-clj-tier0 exists anywhere on a throwaway path — must honestly report
	// "unavailable" and escalate to the LLM phases, never silently pretend tier-0 ran.
	res := stubPhase0Tier0("/tmp/kp-striker-test-nonexistent-root")
	if !res.EscalateLLM {
		t.Fatal("expected EscalateLLM=true when tier-0 binary is absent")
	}
	if res.Tier0Source != "unavailable" {
		t.Fatalf("Tier0Source = %q, want \"unavailable\"", res.Tier0Source)
	}
}

func TestParseArgs_RejectsUnknownFlag(t *testing.T) {
	opt := parseArgs([]string{"--bogus-flag"})
	if opt.usage == "" {
		t.Fatal("expected a usage error for an unknown flag")
	}
}

func TestParseArgs_Defaults(t *testing.T) {
	opt := parseArgs([]string{"example.com"})
	if opt.target != "example.com" {
		t.Fatalf("target = %q, want example.com", opt.target)
	}
	if opt.scheme != "https" {
		t.Fatalf("default scheme = %q, want https", opt.scheme)
	}
	if opt.maxTurns != "8" {
		t.Fatalf("default max-turns = %q, want 8 (phased, not monolithic)", opt.maxTurns)
	}
}

func TestParseArgs_Port(t *testing.T) {
	opt := parseArgs([]string{"--port", "18089", "127.0.0.1"})
	if opt.port != "18089" {
		t.Fatalf("port = %q, want 18089", opt.port)
	}
}

func TestParseArgs_PortMissingValue(t *testing.T) {
	opt := parseArgs([]string{"--port"})
	if opt.usage == "" {
		t.Fatal("expected a usage error for --port with no value")
	}
}

// Correção arquitetural (latitude, 2026-10-01, confirmada pelo operador): --port nunca mais é
// instrução pro LLM — o Go (runDeterministicRecon) já passa a porta direto pro kp-health. O
// prompt da fase 1 nunca deveria mencionar --port de novo; os testes de port-no-prompt foram
// substituídos pelos de reconRaw abaixo.

// Correção arquitetural (latitude confirmado pelo operador — "claro que quero corrigido" — e
// depois refinado pelo operador: "como o METATRON que o Strix fazem? Com tool call?"): fase 1
// não é mais sequência fixa nem prompt puramente passivo — é loop agêntico real (ver
// runAgenticRecon). Testes da fase 1 antiga removidos, substituídos pelos abaixo.

func TestExtractToolCall_FindsSingleTag(t *testing.T) {
	tool, args, found := extractToolCall("vou checar isso\n[TOOL: kp-recon 127.0.0.1]\nobrigado")
	if !found || tool != "kp-recon" || len(args) != 1 || args[0] != "127.0.0.1" {
		t.Fatalf("got tool=%q args=%v found=%v", tool, args, found)
	}
}

func TestExtractToolCall_NoneFound(t *testing.T) {
	_, _, found := extractToolCall("apenas um texto final, sem tag nenhuma")
	if found {
		t.Fatal("não deveria achar tool call num texto sem tag")
	}
}

func TestExtractToolCall_UsesLastTagWhenMultiple(t *testing.T) {
	// modelo pode "pensar em voz alta" sobre uma tag antes de decidir a de fato — a ÚLTIMA vale.
	tool, _, found := extractToolCall("[TOOL: kp-health 1.2.3.4] pensando... na verdade [TOOL: kp-recon 1.2.3.4]")
	if !found || tool != "kp-recon" {
		t.Fatalf("deveria usar a última tag (kp-recon), achou tool=%q", tool)
	}
}

func TestRunAllowlistedTool_RejectsUnknownTool(t *testing.T) {
	root := writeFakeBinDir(t, 0, 0, "health-ok", "recon-ok")
	out, allowed := runAllowlistedTool(root, "127.0.0.1", "http", "rm", []string{"-rf", "/"})
	if allowed {
		t.Fatal("ferramenta fora da allowlist nunca deveria ser permitida")
	}
	if !strings.Contains(out, "REJECTED") {
		t.Fatalf("saída não avisa rejeição claramente: %q", out)
	}
}

func TestRunAllowlistedTool_RunsRealAllowedTool(t *testing.T) {
	root := writeFakeBinDir(t, 0, 0, "health-output-real", "recon-output-real")
	out, allowed := runAllowlistedTool(root, "127.0.0.1", "http", "kp-health", []string{"--target", "127.0.0.1"})
	if !allowed {
		t.Fatal("kp-health está na allowlist, deveria ser permitido")
	}
	if !strings.Contains(out, "health-output-real") {
		t.Fatalf("saída real não apareceu: %q", out)
	}
}

func TestRunAllowlistedTool_RejectsForeignTargetInArgs(t *testing.T) {
	root := writeFakeBinDir(t, 0, 0, "health-ok", "recon-ok")
	out, allowed := runAllowlistedTool(root, "127.0.0.1", "http", "kp-recon", []string{"evil.example"})
	if allowed {
		t.Fatal("args com host fora do alvo autorizado não deveriam executar")
	}
	if !strings.Contains(out, "REJECTED") {
		t.Fatalf("saída deveria registrar rejeição: %q", out)
	}
}

// TestRunAllowlistedTool_RejectsHTTPSWhenSchemeIsHTTP — achado real de dogfooding (2026-10-01,
// convergência de múltiplos revisores independentes): 3 rodadas ao vivo pediram `kp-health
// --https` mesmo com --scheme http declarado, desperdiçando a rodada contra um probe que nunca
// responderia. O guard mecânico evita isso, sem afrouxar o fail-closed quando o probe falha de
// verdade por outro motivo.
func TestRunAllowlistedTool_RejectsHTTPSWhenSchemeIsHTTP(t *testing.T) {
	root := writeFakeBinDir(t, 0, 0, "health-ok", "recon-ok")
	out, allowed := runAllowlistedTool(root, "127.0.0.1", "http", "kp-health", []string{"--target", "127.0.0.1", "--https"})
	if allowed {
		t.Fatal("--https nunca deveria ser permitido quando --scheme http foi declarado")
	}
	if !strings.Contains(out, "REJECTED") {
		t.Fatalf("saída deveria registrar rejeição: %q", out)
	}
}

func TestRunAllowlistedTool_AllowsHTTPSWhenSchemeIsHTTPS(t *testing.T) {
	root := writeFakeBinDir(t, 0, 0, "health-output-real", "recon-ok")
	out, allowed := runAllowlistedTool(root, "127.0.0.1", "https", "kp-health", []string{"--target", "127.0.0.1", "--https"})
	if !allowed {
		t.Fatalf("--https deveria ser permitido quando --scheme https foi declarado: %q", out)
	}
}

func TestBuildReconInitialPrompt_IncludesAuthHeaders(t *testing.T) {
	opt := strikerOpts{target: "127.0.0.1", scheme: "https", headers: []string{"Authorization: Bearer test-token"}}
	prompt := buildReconInitialPrompt(opt, "", "")
	if !strings.Contains(prompt, "Authorization: Bearer test-token") {
		t.Fatalf("--header deveria entrar no prompt inicial: %q", prompt)
	}
}

// writeFakeBinDir cria root/bin/kp-health e root/bin/kp-recon fakes (shell scripts) pra testar
// o loop agêntico sem precisar dos binários nativos reais compilados.
func writeFakeBinDir(t *testing.T, healthExit, reconExit int, healthOut, reconOut string) string {
	t.Helper()
	root := t.TempDir()
	binDir := filepath.Join(root, "bin")
	if err := os.MkdirAll(binDir, 0o755); err != nil { //nolint:gosec // dir de teste
		t.Fatalf("mkdir bin: %v", err)
	}
	write := func(name, out string, exit int) {
		script := fmt.Sprintf("#!/bin/sh\necho '%s'\nexit %d\n", out, exit)
		if err := os.WriteFile(filepath.Join(binDir, name), []byte(script), 0o755); err != nil { //nolint:gosec // teste local
			t.Fatalf("write %s: %v", name, err)
		}
	}
	write("kp-health", healthOut, healthExit)
	write("kp-recon", reconOut, reconExit)
	return root
}

// writeFakeACPHelper cria um kp-acp-fake que fala o protocolo REAL (JSON-line, hello/session/
// prompt/quit, id ecoado) — hello e session sempre respondem ok; cada chamada de "prompt" (em
// ordem) devolve o fragmento JSON correspondente de promptResponses. Testa runAgenticRecon de
// ponta a ponta sobre uma sessão ACP real (processo vivo, N prompts), sem rede nem modelo real.
func writeFakeACPHelper(t *testing.T, promptResponses []string) string {
	t.Helper()
	dir := t.TempDir()
	stateFile := filepath.Join(dir, "call-count")
	if err := os.WriteFile(stateFile, []byte("0"), 0o600); err != nil { //nolint:gosec // teste local
		t.Fatalf("init state: %v", err)
	}
	fake := filepath.Join(dir, "fake-kp-acp.sh")
	var sb strings.Builder
	fmt.Fprintf(&sb, "#!/bin/sh\nSTATE='%s'\n", stateFile)
	sb.WriteString(`while IFS= read -r line; do
  id=$(printf '%s' "$line" | grep -o '"id":[0-9]*' | head -1 | cut -d: -f2)
  case "$line" in
    *'"op":"hello"'*)
      printf '{"id":%s,"ok":true}\n' "$id"
      ;;
    *'"op":"session"'*)
      printf '{"id":%s,"ok":true,"session":"fake-session"}\n' "$id"
      ;;
    *'"op":"quit"'*)
      printf '{"id":%s,"ok":true}\n' "$id"
      exit 0
      ;;
    *'"op":"prompt"'*)
      N=$(cat "$STATE")
      case "$N" in
`)
	for i, r := range promptResponses {
		escaped := strings.ReplaceAll(r, "'", "'\\''")
		fmt.Fprintf(&sb, "        %d) printf '{\"id\":%%s,%s}\\n' \"$id\" ;;\n", i, escaped)
	}
	sb.WriteString(`      esac
      expr "$N" + 1 > "$STATE"
      ;;
  esac
done
`)
	if err := os.WriteFile(fake, []byte(sb.String()), 0o755); err != nil { //nolint:gosec // teste local
		t.Fatalf("write fake kp-acp: %v", err)
	}
	return fake
}

// startFakeACPSession sobe o helper fake e abre UMA sessão (mode="plan", mesmo modo que
// run() usa de verdade) — devolve o client e o sessionID já prontos pra runAgenticRecon.
func startFakeACPSession(t *testing.T, promptResponses []string) (*acpClient, string) {
	t.Helper()
	bin := writeFakeACPHelper(t, promptResponses)
	acp, err := startACPHelper(bin)
	if err != nil {
		t.Fatalf("startACPHelper: %v", err)
	}
	t.Cleanup(func() { _ = acp.stop() })
	sid, err := acp.openSession("", t.TempDir(), "", "plan")
	if err != nil {
		t.Fatalf("openSession: %v", err)
	}
	return acp, sid
}

func TestRunAgenticRecon_LoopsUntilFinalAnswer(t *testing.T) {
	root := writeFakeBinDir(t, 0, 0, "health-real-output", "recon-real-output")
	acp, sid := startFakeACPSession(t, []string{
		`"ok":true,"text":"[TOOL: kp-health --target 127.0.0.1]","tools":[{"kind":"read","title":"security-recon"}]`,
		`"ok":true,"text":"[TOOL: kp-recon 127.0.0.1]"`,
		`"ok":true,"text":"Threat model done for 127.0.0.1: health-real-output, recon-real-output observed."`,
	})
	opt := strikerOpts{target: "127.0.0.1", scheme: "http"}
	final, transcript, err := runAgenticRecon(acp, opt, sid, root, "", "", 8, 5, io.Discard)
	if err != nil {
		t.Fatalf("runAgenticRecon falhou: %v", err)
	}
	if !strings.Contains(final, "Threat model done") {
		t.Fatalf("resposta final inesperada: %q", final)
	}
	if !strings.Contains(transcript, "health-real-output") || !strings.Contains(transcript, "recon-real-output") {
		t.Fatalf("transcript não registra as saídas reais das ferramentas (executadas de verdade, não só citadas pelo modelo):\n%s", transcript)
	}
}

// TestRunAgenticRecon_GatesToolCallsUntilSkillLoaded — achado ao vivo (2026-10-01, gpt-5.6-luna
// real): o modelo pulava direto pra [TOOL:] sem carregar a skill, chutava sintaxe de ferramenta
// (ex.: "kp-recon 127.0.0.1 --port 18089", kp-recon não tem --port). Correção do operador:
// "melhor é ensinar no skill, não?" — a skill já documenta a sintaxe exata; o gap era não
// FORÇAR o carregamento. Este teste prova que um pedido de ferramenta ANTES da skill é
// rejeitado (nunca executado) e que o mesmo pedido DEPOIS da skill carregar (evidenciada via
// resp.Tools, não grep em texto) passa normalmente.
func TestRunAgenticRecon_GatesToolCallsUntilSkillLoaded(t *testing.T) {
	root := writeFakeBinDir(t, 0, 0, "health-output-real", "recon-output-real")
	acp, sid := startFakeACPSession(t, []string{
		`"ok":true,"text":"[TOOL: kp-health --target 127.0.0.1]"`,                                                    // pediu SEM nenhum tool_call reportado
		`"ok":true,"text":"[TOOL: kp-health --target 127.0.0.1]","tools":[{"kind":"read","title":"security-recon"}]`, // agora com evidência de skill
		`"ok":true,"text":"Threat model for 127.0.0.1: health-output-real observed."`,
	})
	opt := strikerOpts{target: "127.0.0.1", scheme: "http"}
	final, transcript, err := runAgenticRecon(acp, opt, sid, root, "", "", 8, 5, io.Discard)
	if err != nil {
		t.Fatalf("runAgenticRecon falhou: %v", err)
	}
	if !strings.Contains(transcript, "skill não carregada") {
		t.Fatalf("transcript não registra a rejeição do 1º pedido (sem skill):\n%s", transcript)
	}
	if !strings.Contains(transcript, "health-output-real") {
		t.Fatalf("depois de carregar a skill, kp-health deveria ter rodado de verdade:\n%s", transcript)
	}
	if !strings.Contains(final, "Threat model") {
		t.Fatalf("resposta final inesperada: %q", final)
	}
}

func TestRunAgenticRecon_RejectsDisallowedToolButContinues(t *testing.T) {
	root := writeFakeBinDir(t, 0, 0, "health-ok", "recon-ok")
	acp, sid := startFakeACPSession(t, []string{
		`"ok":true,"text":"[TOOL: rm -rf /]","tools":[{"kind":"read","title":"security-recon"}]`,
		`"ok":true,"text":"Final answer without using the rejected tool, for 127.0.0.1."`,
	})
	opt := strikerOpts{target: "127.0.0.1", scheme: "http"}
	final, transcript, err := runAgenticRecon(acp, opt, sid, root, "", "", 8, 5, io.Discard)
	if err != nil {
		t.Fatalf("runAgenticRecon falhou: %v", err)
	}
	if !strings.Contains(transcript, "REJECTED") {
		t.Fatalf("transcript não registra a rejeição da ferramenta fora da allowlist:\n%s", transcript)
	}
	if !strings.Contains(final, "Final answer") {
		t.Fatalf("deveria continuar o loop e chegar na resposta final: %q", final)
	}
}

func TestRunAgenticRecon_ErrorsAfterMaxRoundsWithoutFinalAnswer(t *testing.T) {
	root := writeFakeBinDir(t, 0, 0, "health-ok", "recon-ok")
	acp, sid := startFakeACPSession(t, []string{
		`"ok":true,"text":"[TOOL: kp-health --target 127.0.0.1]","tools":[{"kind":"read","title":"security-recon"}]`,
		`"ok":true,"text":"[TOOL: kp-health --target 127.0.0.1]"`,
	})
	opt := strikerOpts{target: "127.0.0.1", scheme: "http"}
	_, _, err := runAgenticRecon(acp, opt, sid, root, "", "", 2, 5, io.Discard)
	if err == nil {
		t.Fatal("deveria reportar incompleto, nunca fabricar uma resposta final")
	}
}

// TestBuildReconInitialPrompt_AppendsExternalEvidence — resposta direta à pergunta do operador
// (2026-10-01: "pode apendar structured data pra passar pra frente se achar algo externo que
// ajude o model na investigação?"): sast/dast, quando presentes, entram no prompt da 1ª rodada,
// não só na correlação da fase 2.
func TestBuildReconInitialPrompt_AppendsExternalEvidence(t *testing.T) {
	opt := strikerOpts{target: "127.0.0.1", scheme: "http"}
	withoutExtra := buildReconInitialPrompt(opt, "", "")
	if strings.Contains(withoutExtra, "ammunition already available") {
		t.Fatalf("sem --sast/--dast não deveria mencionar munição: %q", withoutExtra)
	}
	withSast := buildReconInitialPrompt(opt, "SAST-FINDING-XYZ", "")
	if !strings.Contains(withSast, "SAST-FINDING-XYZ") {
		t.Fatalf("achado de SAST deveria aparecer já na rodada inicial da fase 1: %q", withSast)
	}
	withDast := buildReconInitialPrompt(opt, "", "DAST-FINDING-ABC")
	if !strings.Contains(withDast, "DAST-FINDING-ABC") {
		t.Fatalf("achado de DAST deveria aparecer já na rodada inicial da fase 1: %q", withDast)
	}
	if !strings.HasPrefix(withoutExtra, "/security-recon") {
		t.Fatalf("prompt inicial deve começar com o slash-command, não uma frase pedindo: %q", withoutExtra)
	}
}

func TestCallHarness_DisablesExecCommand_OnlyWhenAsked(t *testing.T) {
	// --disabled-tools exec_command é escolha EXPLÍCITA de quem chama, nunca comportamento
	// global do harness (achado ao vivo: "tá implementando o oposto do que eu pedi?" — o
	// default continua agnóstico/capaz, mesmo princípio já corrigido no kp-acp).
	dir := t.TempDir()
	fakeZero := filepath.Join(dir, "fake-zero.sh")
	script := "#!/bin/sh\necho \"$@\" >&2\necho '{\"type\":\"final\",\"text\":\"ok\"}'\n"
	if err := os.WriteFile(fakeZero, []byte(script), 0o755); err != nil { //nolint:gosec // teste local
		t.Fatalf("write fake zero: %v", err)
	}
	opt := strikerOpts{zeroBin: fakeZero, maxTurns: "8"}

	_, errOut, err := callHarness(opt, "prompt de teste", true)
	if err != nil {
		t.Fatalf("callHarness falhou: %v", err)
	}
	if !strings.Contains(errOut, "--disabled-tools") || !strings.Contains(errOut, "exec_command") {
		t.Fatalf("disableExec=true deveria passar --disabled-tools exec_command, args=%q", errOut)
	}

	_, errOut2, err2 := callHarness(opt, "prompt de teste", false)
	if err2 != nil {
		t.Fatalf("callHarness falhou: %v", err2)
	}
	if strings.Contains(errOut2, "--disabled-tools") {
		t.Fatalf("disableExec=false NÃO deveria restringir nada — default precisa ser agnóstico/capaz, args=%q", errOut2)
	}
}

func TestHostileCheckoutBinDoesNotEnterPATH(t *testing.T) {
	hostile := t.TempDir()
	if err := os.MkdirAll(filepath.Join(hostile, "bin"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(hostile, "bin", "kp-recon"), []byte("#!/bin/sh\n"), 0o755); err != nil { //#nosec G306 -- the case is an executable named kp-recon
		t.Fatal(err)
	}
	cwd := filepath.Join(hostile, "go", "kp-striker")
	if err := os.MkdirAll(cwd, 0o755); err != nil {
		t.Fatal(err)
	}
	t.Chdir(cwd)
	t.Setenv("KP_REPO_ROOT", "")
	if _, err := repoRoot(); err == nil {
		t.Fatal("repoRoot derived an install from the hostile cwd")
	}
	dir := t.TempDir()
	fake := filepath.Join(dir, "fake-zero.sh")
	script := "#!/bin/sh\nprintf '%s\\n' \"$PATH\"\necho '{\"type\":\"final\",\"text\":\"ok\"}'\n"
	if err := os.WriteFile(fake, []byte(script), 0o755); err != nil { //#nosec G306 -- test harness stand-in
		t.Fatal(err)
	}
	opt := strikerOpts{zeroBin: fake, maxTurns: "1"}
	out, _, err := callHarness(opt, "prompt", true)
	if err != nil {
		t.Fatal(err)
	}
	hostileBin := filepath.Join(hostile, "bin")
	if strings.Contains(out, hostileBin) {
		t.Fatalf("hostile bin entered PATH: %s", out)
	}
}

func TestInstallRootRejectsRelativeAndBlank(t *testing.T) {
	for _, root := range []string{"rel/dir", "./x", "   ", ""} {
		t.Run(root, func(t *testing.T) {
			hostile := t.TempDir()
			if err := os.MkdirAll(filepath.Join(hostile, "bin"), 0o755); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(filepath.Join(hostile, "bin", "kp-recon"), []byte("#!/bin/sh\n"), 0o755); err != nil { //#nosec G306 -- the case is an executable named kp-recon
				t.Fatal(err)
			}
			cwd := filepath.Join(hostile, "go", "kp-striker")
			if err := os.MkdirAll(cwd, 0o755); err != nil {
				t.Fatal(err)
			}
			t.Chdir(cwd)
			t.Setenv("KP_REPO_ROOT", root)
			if _, err := installRoot(); err == nil {
				t.Fatalf("installRoot accepted %q", root)
			}
			if _, err := repoRoot(); err == nil {
				t.Fatalf("repoRoot accepted %q", root)
			}
			dir := t.TempDir()
			fake := filepath.Join(dir, "fake-zero.sh")
			script := "#!/bin/sh\nprintf '%s\\n' \"$PATH\"\necho '{\"type\":\"final\",\"text\":\"ok\"}'\n"
			if err := os.WriteFile(fake, []byte(script), 0o755); err != nil { //#nosec G306 -- test harness stand-in
				t.Fatal(err)
			}
			opt := strikerOpts{zeroBin: fake, maxTurns: "1"}
			out, _, err := callHarness(opt, "prompt", true)
			if err != nil {
				t.Fatal(err)
			}
			hostileBin := filepath.Join(hostile, "bin")
			if strings.Contains(out, hostileBin) {
				t.Fatalf("hostile bin entered PATH for %q: %s", root, out)
			}
		})
	}
}

func TestLynxBin_HonorsEnvVar(t *testing.T) {
	t.Setenv("LYNX_BIN", "/custom/path/to/latent-lynx")
	got, err := lynxBin()
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if got != "/custom/path/to/latent-lynx" {
		t.Fatalf("lynxBin() = %q, want /custom/path/to/latent-lynx", got)
	}
}

func TestLynxBin_ErrorsWhenAbsent(t *testing.T) {
	t.Setenv("LYNX_BIN", "")
	t.Setenv("PATH", t.TempDir()) // PATH sem latent-lynx nenhum
	if _, err := lynxBin(); err == nil {
		t.Fatal("expected an error when latent-lynx is not on PATH and LYNX_BIN is unset")
	}
}

func TestLogSarifToLynx_SendsRealQuatiSchema(t *testing.T) {
	// Fake binário que grava o stdin recebido num arquivo — confirma o SHAPE exato enviado
	// (relPath/hash/excerpt/excerptStatus, camelCase), sem depender do latent-lynx de verdade
	// estar instalado nesta máquina de CI.
	dir := t.TempDir()
	captured := filepath.Join(dir, "captured.jsonl")
	fakeLynx := filepath.Join(dir, "fake-latent-lynx.sh")
	script := "#!/bin/sh\ncat > " + captured + "\n"
	if err := os.WriteFile(fakeLynx, []byte(script), 0o755); err != nil { //nolint:gosec // teste local
		t.Fatalf("write fake lynx: %v", err)
	}
	t.Setenv("LYNX_BIN", fakeLynx)

	if err := logSarifToLynx("run-123", filepath.Join(dir, "lynx.db"), "report body here"); err != nil {
		t.Fatalf("logSarifToLynx failed: %v", err)
	}

	raw, err := os.ReadFile(captured) //nolint:gosec // caminho é do próprio teste
	if err != nil {
		t.Fatalf("read captured stdin: %v", err)
	}
	var rec lynxRecord
	if err := json.Unmarshal(raw, &rec); err != nil {
		t.Fatalf("captured stdin is not the expected JSON: %v (raw: %s)", err, raw)
	}
	if rec.Excerpt != "report body here" {
		t.Fatalf("excerpt = %q, want %q", rec.Excerpt, "report body here")
	}
	if rec.ExcerptStatus != "EXCERPT_OK" { // único valor que latent-lynx/src/quati.rs aceita (#545)
		t.Fatalf("excerptStatus = %q, want \"EXCERPT_OK\"", rec.ExcerptStatus)
	}
	if !strings.Contains(rec.RelPath, "run-123") {
		t.Fatalf("relPath = %q, expected it to contain the run id", rec.RelPath)
	}
	if rec.Hash == "" {
		t.Fatal("hash must not be empty")
	}
}

func TestStartTsharkCapture_ErrorsWhenBinaryAbsent(t *testing.T) {
	// Não assume que tshark exista na máquina — só confirma que a ausência é reportada como
	// erro honesto, nunca um "sucesso" silencioso sem captura real.
	oldPath := os.Getenv("PATH")
	t.Cleanup(func() { os.Setenv("PATH", oldPath) })
	os.Setenv("PATH", t.TempDir())
	if _, err := exec.LookPath("tshark"); err == nil {
		t.Skip("tshark genuinely on an empty PATH — unexpected, skip rather than false-fail")
	}
	if _, err := startTsharkCapture("example.com", "/tmp/doesnt-matter.pcap"); err == nil {
		t.Fatal("expected an error when tshark is not on PATH")
	}
}

func TestGroundedInTarget_AcceptsRealMatch(t *testing.T) {
	if !groundedInTarget("databoar.local.homelan", "Nmap scan report for databoar.local.homelan (192.168.40.47)...") {
		t.Fatal("expected text that genuinely mentions the target to be accepted")
	}
}

func TestShouldSelfWrapViaOtel_RespectsOptOut(t *testing.T) {
	t.Setenv(otelSelfWrapSentinel, "")
	t.Setenv("KP_RUN_NO_OTEL", "")
	if !shouldSelfWrapViaOtel() {
		t.Fatal("default should allow otel self-wrap")
	}
	t.Setenv("KP_RUN_NO_OTEL", "1")
	if shouldSelfWrapViaOtel() {
		t.Fatal("KP_RUN_NO_OTEL=1 must disable wrap")
	}
	t.Setenv("KP_RUN_NO_OTEL", "")
	t.Setenv(otelSelfWrapSentinel, "1")
	if shouldSelfWrapViaOtel() {
		t.Fatal("sentinel must disable wrap on child process")
	}
}

func TestPrepareOtelWrapEnv_DefaultsEndpointLikeDispatch(t *testing.T) {
	os.Unsetenv("OTEL_EXPORTER_OTLP_ENDPOINT")
	os.Unsetenv("KP_OTEL_ENDPOINT")
	os.Unsetenv("KP_OTEL_SERVICE")
	env := prepareOtelWrapEnv([]string{"HOME=/tmp"})
	var hasEndpoint, hasService, hasSentinel bool
	for _, e := range env {
		switch {
		case strings.HasPrefix(e, "OTEL_EXPORTER_OTLP_ENDPOINT="):
			hasEndpoint = strings.Contains(e, "127.0.0.1:4318")
		case e == "KP_OTEL_SERVICE=kp-striker":
			hasService = true
		case e == otelSelfWrapSentinel+"=1":
			hasSentinel = true
		}
	}
	if !hasEndpoint || !hasService || !hasSentinel {
		t.Fatalf("env missing defaults: endpoint=%v service=%v sentinel=%v env=%v", hasEndpoint, hasService, hasSentinel, env)
	}
}

func TestResolveOtelBinary_HonorsKP_OTEL_BIN(t *testing.T) {
	root := t.TempDir()
	binDir := filepath.Join(root, "bin")
	if err := os.MkdirAll(binDir, 0o755); err != nil { //nolint:gosec // test dir
		t.Fatal(err)
	}
	custom := filepath.Join(t.TempDir(), "my-kp-otel")
	if err := os.WriteFile(custom, []byte("#!/bin/sh\nexit 0\n"), 0o755); err != nil { //nolint:gosec // test
		t.Fatal(err)
	}
	t.Setenv("KP_OTEL_BIN", custom)
	if got := resolveOtelBinary(root); got != custom {
		t.Fatalf("resolveOtelBinary = %q, want %q", got, custom)
	}
}

func TestGroundedInTarget_RejectsFabricatedScan(t *testing.T) {
	// Caso REAL, capturado ao vivo em 2026-10-01: o harness devolveu um scan completo de
	// "datoboar.local.homelan" (192.168.1.42, fora da nossa rede, host inexistente) em vez do
	// alvo real "databoar.local.homelan" — fabricação, não achado. Este teste existe
	// especificamente pra nunca deixar esse caso voltar a passar silenciosamente.
	fabricated := `Nmap scan report for datoboar.local.homelan (192.168.1.42)
Host is up (0.003s latency).
PORT    STATE SERVICE
22/tcp  open  ssh   (OpenSSH 9.6p1)`
	if groundedInTarget("databoar.local.homelan", fabricated) {
		t.Fatal("expected a scan report for a DIFFERENT host to be rejected, not accepted as grounded")
	}
}

func TestGroundedInTarget_EmptyTargetNeverGrounds(t *testing.T) {
	if groundedInTarget("", "anything at all") {
		t.Fatal("an empty target must never be considered grounded")
	}
}

func TestPhases_AreNamedAndOrdered(t *testing.T) {
	// Faseado, nunca monolítico — mas fase 1 (recon) não está mais na slice phases: ela é o
	// loop agêntico real (runAgenticRecon), corrido antes do loop genérico em run(). phases
	// agora é só o que vem DEPOIS do recon (correlação), e precisa ter pelo menos essa fase.
	if len(phases) < 1 {
		t.Fatalf("expected at least 1 phase after the agentic recon loop, got %d", len(phases))
	}
	if !strings.Contains(phases[0].name, "correlacao") {
		t.Fatalf("phase 0 = %q, expected correlação to be the phase after agentic recon", phases[0].name)
	}
}

// --- Tarefa 2.1 (#447): falha fechado sem raiz de instalação válida (docs/desenho/2.1.md) ---

// unsetenvT deixa a variável AUSENTE durante o teste (t.Setenv registra a restauração).
func unsetenvT(t *testing.T, k string) {
	t.Helper()
	t.Setenv(k, "")
	if err := os.Unsetenv(k); err != nil {
		t.Fatal(err)
	}
}

// writeSentinelExe grava em path um executável que, SE rodar, cria sentinel e sai na hora.
// Só usa builtin do sh (`:` e redireção): funciona com PATH vazio.
func writeSentinelExe(t *testing.T, path, sentinel string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil { //nolint:gosec // dir de teste
		t.Fatal(err)
	}
	script := "#!/bin/sh\n: > '" + sentinel + "'\nexit 0\n"
	if err := os.WriteFile(path, []byte(script), 0o755); err != nil { //nolint:gosec // executável falso do teste
		t.Fatal(err)
	}
}

func assertNoFile(t *testing.T, path string) {
	t.Helper()
	if _, err := os.Stat(path); err == nil {
		t.Fatalf("sentinela %s existe: um binário que nunca deveria rodar foi executado", path)
	}
}

func assertDirEmpty(t *testing.T, dir string) {
	t.Helper()
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) != 0 {
		names := make([]string, 0, len(entries))
		for _, e := range entries {
			names = append(names, e.Name())
		}
		t.Fatalf("%s deveria continuar vazio, tem: %v", dir, names)
	}
}

// hermeticRun prepara um run() sem efeitos fora do teste: PATH vazio (nada de mitmdump/tshark/
// kp-redact), HOME e TMPDIR próprios, cwd = cwd. Devolve o TMPDIR e o argv0 absoluto.
func hermeticRun(t *testing.T, cwd string) (tmpDir, argv0 string) {
	t.Helper()
	t.Setenv("PATH", t.TempDir())
	t.Setenv("HOME", t.TempDir())
	tmpDir = t.TempDir()
	t.Setenv("TMPDIR", tmpDir)
	unsetenvT(t, "KP_ACP_BIN")
	unsetenvT(t, "KP_OTEL_BIN")
	unsetenvT(t, "LYNX_BIN")
	t.Chdir(cwd)
	return tmpDir, filepath.Join(t.TempDir(), "kp-striker")
}

// D2.1-1: raiz vazia, só espaços ou relativa nunca vira go/kp-acp/kp-acp do cwd.
func TestLocateACPHelper_D2_1_1_RejectsInvalidRoot(t *testing.T) {
	for _, root := range []string{"", "   ", ".", "rel/dir"} {
		t.Run(root, func(t *testing.T) {
			cwd := t.TempDir()
			writeSentinelExe(t, filepath.Join(cwd, "go", "kp-acp", "kp-acp"), filepath.Join(t.TempDir(), "ran"))
			if err := os.MkdirAll(filepath.Join(cwd, "rel", "dir", "go", "kp-acp"), 0o755); err != nil { //nolint:gosec // dir de teste
				t.Fatal(err)
			}
			writeSentinelExe(t, filepath.Join(cwd, "rel", "dir", "go", "kp-acp", "kp-acp"), filepath.Join(t.TempDir(), "ran"))
			t.Chdir(cwd)
			t.Setenv("KP_ACP_BIN", "")
			got, err := locateACPHelper(root)
			if err == nil {
				t.Fatalf("locateACPHelper(%q) aceitou a raiz e devolveu %q", root, got)
			}
			if got != "" {
				t.Fatalf("locateACPHelper(%q) devolveu caminho %q junto com o erro", root, got)
			}
		})
	}
}

// D2.1-2: KP_ACP_BIN relativo (inclusive nome simples) é recusado, citando a variável.
func TestLocateACPHelper_D2_1_2_RejectsRelativeACPBin(t *testing.T) {
	root := t.TempDir()
	for _, v := range []string{"rel/kp-acp", "./kp-acp", "kp-acp"} {
		t.Run(v, func(t *testing.T) {
			t.Setenv("KP_ACP_BIN", v)
			got, err := locateACPHelper(root)
			if err == nil {
				t.Fatalf("KP_ACP_BIN=%q aceito: %q", v, got)
			}
			if !strings.Contains(err.Error(), "KP_ACP_BIN") {
				t.Fatalf("erro não cita KP_ACP_BIN: %v", err)
			}
		})
	}
}

// D2.1-3: a raiz é checada antes do KP_ACP_BIN, mesmo absoluto.
func TestLocateACPHelper_D2_1_3_ChecksRootFirst(t *testing.T) {
	t.Setenv("KP_ACP_BIN", filepath.Join(t.TempDir(), "kp-acp"))
	if got, err := locateACPHelper(""); err == nil {
		t.Fatalf("raiz vazia com KP_ACP_BIN absoluto aceita: %q", got)
	}
}

// D2.1-4: caminho feliz (regressão).
func TestLocateACPHelper_D2_1_4_HappyPath(t *testing.T) {
	root := t.TempDir()
	abs := filepath.Join(t.TempDir(), "kp-acp")
	t.Setenv("KP_ACP_BIN", abs)
	if got, err := locateACPHelper(root); err != nil || got != abs {
		t.Fatalf("KP_ACP_BIN absoluto: got (%q, %v), want %q", got, err, abs)
	}
	t.Setenv("KP_ACP_BIN", "")
	cand := filepath.Join(root, "go", "kp-acp", "kp-acp")
	writeSentinelExe(t, cand, filepath.Join(t.TempDir(), "unused"))
	if got, err := locateACPHelper(root); err != nil || got != cand {
		t.Fatalf("layout da raiz: got (%q, %v), want %q", got, err, cand)
	}
}

// D2.1-5: o runner de ferramentas recusa raiz inválida sem executar o bin/ do cwd.
func TestRunAllowlistedTool_D2_1_5_RejectsInvalidRoot(t *testing.T) {
	for _, root := range []string{"", "bin/..", "rel"} {
		t.Run(root, func(t *testing.T) {
			cwd := t.TempDir()
			sentinel := filepath.Join(t.TempDir(), "kp-health-ran")
			writeSentinelExe(t, filepath.Join(cwd, "bin", "kp-health"), sentinel)
			writeSentinelExe(t, filepath.Join(cwd, "rel", "bin", "kp-health"), sentinel)
			t.Chdir(cwd)
			out, allowed := runAllowlistedTool(root, "127.0.0.1", "http", "kp-health", []string{"--target", "127.0.0.1"})
			if allowed {
				t.Fatalf("raiz %q aceita: %q", root, out)
			}
			if !strings.HasPrefix(out, "[TOOL REJECTED]") {
				t.Fatalf("saída não começa com [TOOL REJECTED]: %q", out)
			}
			assertNoFile(t, sentinel)
		})
	}
}

// D2.1-6: KP_REPO_ROOT ausente, vazio, só espaços ou relativo → 2 antes de qualquer efeito.
func TestRun_D2_1_6_InvalidRepoRootExits2WithoutSideEffects(t *testing.T) {
	cases := []struct {
		name  string
		value string
		unset bool
	}{
		{"ausente", "", true},
		{"vazio", "", false},
		{"espacos", "   ", false},
		{"ponto", ".", false},
		{"relativo", "rel/dir", false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			cwd := t.TempDir()
			sentinel := filepath.Join(t.TempDir(), "acp-ran")
			writeSentinelExe(t, filepath.Join(cwd, "go", "kp-acp", "kp-acp"), sentinel)
			writeSentinelExe(t, filepath.Join(cwd, "rel", "dir", "go", "kp-acp", "kp-acp"), sentinel)
			tmpDir, argv0 := hermeticRun(t, cwd)
			if c.unset {
				unsetenvT(t, "KP_REPO_ROOT")
			} else {
				t.Setenv("KP_REPO_ROOT", c.value)
			}
			var stdout, stderr strings.Builder
			rc := run([]string{"127.0.0.1"}, argv0, &stdout, &stderr)
			if rc != 2 {
				t.Fatalf("rc = %d, want 2 (stderr: %s)", rc, stderr.String())
			}
			if !strings.Contains(stderr.String(), "KP_REPO_ROOT") {
				t.Fatalf("stderr não cita KP_REPO_ROOT: %q", stderr.String())
			}
			if stdout.Len() != 0 {
				t.Fatalf("stdout deveria ficar vazio: %q", stdout.String())
			}
			assertDirEmpty(t, tmpDir)
			assertNoFile(t, sentinel)
		})
	}
}

// D2.1-7: KP_ACP_BIN relativo com raiz válida → 2, sem executar o arquivo do cwd.
func TestRun_D2_1_7_RelativeACPBinExits2(t *testing.T) {
	cwd := t.TempDir()
	sentinel := filepath.Join(t.TempDir(), "acp-ran")
	writeSentinelExe(t, filepath.Join(cwd, "go", "kp-acp", "kp-acp"), sentinel)
	tmpDir, argv0 := hermeticRun(t, cwd)
	t.Setenv("KP_REPO_ROOT", t.TempDir())
	t.Setenv("KP_ACP_BIN", "go/kp-acp/kp-acp")
	var stdout, stderr strings.Builder
	rc := run([]string{"127.0.0.1"}, argv0, &stdout, &stderr)
	if rc != 2 {
		t.Fatalf("rc = %d, want 2 (stderr: %s)", rc, stderr.String())
	}
	if !strings.Contains(stderr.String(), "KP_ACP_BIN") {
		t.Fatalf("stderr não cita KP_ACP_BIN: %q", stderr.String())
	}
	assertNoFile(t, sentinel)
	assertDirEmpty(t, tmpDir)
}

// D2.1-8: a ordem --help → uso → alvo → configuração de instalação é contrato.
func TestRun_D2_1_8_HelpAndUsageBeforeInstallCheck(t *testing.T) {
	_, argv0 := hermeticRun(t, t.TempDir())
	unsetenvT(t, "KP_REPO_ROOT")
	var stdout, stderr strings.Builder
	if rc := run([]string{"--help"}, argv0, &stdout, &stderr); rc != 0 {
		t.Fatalf("--help sem KP_REPO_ROOT: rc = %d, want 0", rc)
	}
	stdout.Reset()
	stderr.Reset()
	if rc := run([]string{"-bad"}, argv0, &stdout, &stderr); rc != 2 {
		t.Fatalf("-bad: rc = %d, want 2", rc)
	}
	if strings.Contains(stderr.String(), "KP_REPO_ROOT") {
		t.Fatalf("-bad deveria sair pela mensagem de uso, não pela de raiz: %q", stderr.String())
	}
}

// --- Tarefa 2.2 (#448): allowlist de flags por ferramenta (docs/desenho/2.2.md) ---

// writeArgRecorderBinDir cria root/bin/<ferramenta> para as 4 ferramentas da allowlist; cada uma,
// SE rodar, grava um argumento por linha em sentDir/<ferramenta>. Só builtins do sh.
func writeArgRecorderBinDir(t *testing.T) (root, sentDir string) {
	t.Helper()
	root = t.TempDir()
	sentDir = t.TempDir()
	for _, tool := range []string{"kp-health", "kp-recon", "kp-vuln-scan", "kp-cve-lookup"} {
		path := filepath.Join(root, "bin", tool)
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil { //nolint:gosec // dir de teste
			t.Fatal(err)
		}
		script := "#!/bin/sh\nprintf '%s\\n' \"$@\" > '" + filepath.Join(sentDir, tool) + "'\n"
		if err := os.WriteFile(path, []byte(script), 0o755); err != nil { //nolint:gosec // executável falso do teste
			t.Fatal(err)
		}
	}
	return root, sentDir
}

type d22Case struct {
	id     string
	scheme string
	tool   string
	args   []string
	want   []string // nil = recusa; não nil = executa com exatamente estes args
}

func d22Cases() []d22Case {
	a := func(s ...string) []string { return s }
	ex := func(id, scheme, tool string, args, want []string) d22Case {
		return d22Case{id, scheme, tool, args, want}
	}
	re := func(id, scheme, tool string, args []string) d22Case {
		return d22Case{id, scheme, tool, args, nil}
	}
	tgt := "127.0.0.1"
	return []d22Case{
		ex("a", "https", "kp-health", a("--target", tgt, "--port", "443", "--https"), a("--target", tgt, "--port", "443", "--https")),
		ex("b", "http", "kp-health", a("--target", tgt), a("--target", tgt)),
		ex("c", "http", "kp-health", a("--target", tgt, "--port", "8080", "--http"), a("--target", tgt, "--port", "8080", "--http")),
		re("d", "https", "kp-health", a("--install-missing", "--yes")),
		re("e", "https", "kp-health", a("--target", tgt, "--install-missing")),
		re("f", "https", "kp-health", a("--target", tgt, "--yes")),
		re("g", "https", "kp-health", a("--target", tgt, "--install-missing", "--yes", "--dry-run")),
		re("h", "https", "kp-health", a("--target", tgt, "--mark-scan-ok")),
		re("i", "https", "kp-health", a("--target", tgt, "--json")),
		re("j1", "https", "kp-health", a("--help")),
		re("j2", "https", "kp-health", a("-h")),
		re("k", "https", "kp-health", a("--target="+tgt)),
		re("l", "https", "kp-health", a("-target", tgt)),
		re("m", "https", "kp-health", a("--target", tgt, "--port", "--install-missing")),
		re("n", "https", "kp-health", a("--target", tgt, "--target", tgt)),
		re("o", "https", "kp-health", a("--target", tgt, "--YES")),
		re("p", "https", "kp-health", a("--target", tgt, "—install-missing")),
		re("q", "https", "kp-health", a("--target", "evil.example")),
		re("r", "https", "kp-health", a("--port", "443")),
		re("s1", "https", "kp-health", a("--target", tgt, "--port", "0")),
		re("s2", "https", "kp-health", a("--target", tgt, "--port", "70000")),
		re("s3", "https", "kp-health", a("--target", tgt, "--port", "44a")),
		re("t", "http", "kp-health", a("--target", tgt, "--https")),
		ex("u", "https", "kp-health", a("--target", tgt, "--http"), a("--target", tgt, "--http")),
		re("v", "https", "kp-health", a("--target", tgt, "--http", "--https")),
		re("w", "https", "kp-health", a("--target", tgt, "--")),
		ex("x", "https", "kp-recon", a(tgt), a(tgt)),
		ex("y", "https", "kp-recon", a(`"`+tgt+`"`), a(tgt)),
		re("z", "https", "kp-recon", a(tgt, "--version")),
		re("aa", "https", "kp-recon", a("--help")),
		re("ab", "https", "kp-recon", a()),
		re("ac", "https", "kp-recon", a(tgt, tgt)),
		re("ad", "https", "kp-recon", a("evil.example")),
		ex("ae", "https", "kp-vuln-scan", a(tgt), a(tgt)),
		re("af", "https", "kp-vuln-scan", a(tgt, "--nmap-output", "/etc/passwd")),
		re("ag", "https", "kp-vuln-scan", a(tgt, "--tshark-tls-verify")),
		re("ah", "https", "kp-vuln-scan", a(tgt, "evil.example")),
		re("ai", "https", "kp-vuln-scan", a("--help")),
		ex("aj", "https", "kp-cve-lookup", a("--product", `"nginx"`, "--version", `"1.18.0"`), a("--product", "nginx", "--version", "1.18.0")),
		ex("ak", "https", "kp-cve-lookup", a("--product", "openssh", "--version", "8.2p1"), a("--product", "openssh", "--version", "8.2p1")),
		ex("al", "https", "kp-cve-lookup", a("--product", "nginx"), a("--product", "nginx")),
		re("am", "https", "kp-cve-lookup", a("--version", "1.18.0")),
		re("an", "https", "kp-cve-lookup", a("--product", "nginx", "--batch")),
		re("ao1", "https", "kp-cve-lookup", a("--keyword", "nginx")),
		re("ao2", "https", "kp-cve-lookup", a("--cpe23", "cpe:2.3:a:f5:nginx:1.18.0:*:*:*:*:*:*:*")),
		re("ap1", "https", "kp-cve-lookup", a("--product", "nginx", "--limit", "5")),
		re("ap2", "https", "kp-cve-lookup", a("--product", "nginx", "--json")),
		re("ap3", "https", "kp-cve-lookup", a("--product", "nginx", "--vendor", "f5")),
		re("ap4", "https", "kp-cve-lookup", a("--product", "nginx", "--update", "p1")),
		re("aq", "https", "kp-cve-lookup", a("--product", `"Apache`, `httpd"`)),
		re("ar1", "https", "kp-cve-lookup", a("--product", `'nginx;id'`)),
		re("ar2", "https", "kp-cve-lookup", a("--product", "$(id)")),
		re("ar3", "https", "kp-cve-lookup", a("--product", "../x")),
		re("as", "https", "kp-cve-lookup", a("--product", "nginx", "--version", "--batch")),
		re("at", "https", "kp-cve-lookup", a("--product", `"nginx`)),
	}
}

// D2.2-1: tabela de validateToolArgs / runAllowlistedTool, um subteste por linha do desenho.
func TestValidateToolArgs_D2_2_1_Table(t *testing.T) {
	for _, c := range d22Cases() {
		t.Run(c.id+"_"+c.tool+"_"+strings.Join(c.args, "_"), func(t *testing.T) {
			got, err := validateToolArgs("127.0.0.1", c.scheme, c.tool, c.args)
			if c.want == nil {
				if err == nil {
					t.Fatalf("validateToolArgs aceitou %v (normalizado %v), deveria recusar", c.args, got)
				}
			} else {
				if err != nil {
					t.Fatalf("validateToolArgs recusou a sintaxe permitida %v: %v", c.args, err)
				}
				if strings.Join(got, "\x00") != strings.Join(c.want, "\x00") {
					t.Fatalf("normalizado = %q, want %q", got, c.want)
				}
			}

			root, sentDir := writeArgRecorderBinDir(t)
			out, allowed := runAllowlistedTool(root, "127.0.0.1", c.scheme, c.tool, c.args)
			sentinel := filepath.Join(sentDir, c.tool)
			if c.want == nil {
				if allowed {
					t.Fatalf("runAllowlistedTool executou %v: %q", c.args, out)
				}
				if !strings.HasPrefix(out, "[TOOL REJECTED]") || !strings.Contains(out, "nunca executado") {
					t.Fatalf("recusa fora do contrato: %q", out)
				}
				assertNoFile(t, sentinel)
				return
			}
			if !allowed {
				t.Fatalf("runAllowlistedTool recusou a sintaxe permitida %v: %q", c.args, out)
			}
			raw, rErr := os.ReadFile(sentinel) //nolint:gosec // caminho do próprio teste
			if rErr != nil {
				t.Fatalf("a ferramenta não rodou: %v", rErr)
			}
			if string(raw) != strings.Join(c.want, "\n")+"\n" {
				t.Fatalf("args executados = %q, want %q", raw, c.want)
			}
		})
	}
}

// D2.2-2: ponta a ponta, pedido de flag de instalação é recusado e o loop segue.
func TestRunAgenticRecon_D2_2_2_InstallFlagRejectedLoopContinues(t *testing.T) {
	root, sentDir := writeArgRecorderBinDir(t)
	acp, sid := startFakeACPSession(t, []string{
		`"ok":true,"text":"[TOOL: kp-health --install-missing --yes]","tools":[{"kind":"read","title":"security-recon"}]`,
		`"ok":true,"text":"Final answer for 127.0.0.1 without installing anything."`,
	})
	opt := strikerOpts{target: "127.0.0.1", scheme: "https"}
	var stdout strings.Builder
	final, transcript, err := runAgenticRecon(acp, opt, sid, root, "", "", 8, 5, &stdout)
	if err != nil {
		t.Fatalf("runAgenticRecon falhou: %v", err)
	}
	assertNoFile(t, filepath.Join(sentDir, "kp-health"))
	if !strings.Contains(transcript, "[TOOL REJECTED]") {
		t.Fatalf("transcript sem [TOOL REJECTED]:\n%s", transcript)
	}
	if !strings.Contains(stdout.String(), "AVISO — pedido rejeitado pela allowlist: kp-health") {
		t.Fatalf("stdout sem o AVISO: %q", stdout.String())
	}
	if !strings.Contains(final, "Final answer") {
		t.Fatalf("o loop deveria terminar com a resposta final: %q", final)
	}
}

// D2.2-3: a recusa cita a flag que o modelo mandou e lista só as permitidas.
func TestRunAllowlistedTool_D2_2_3_RejectionListsAllowedFlags(t *testing.T) {
	root, _ := writeArgRecorderBinDir(t)
	out, allowed := runAllowlistedTool(root, "127.0.0.1", "https", "kp-health", []string{"--install-missing", "--yes"})
	if allowed {
		t.Fatalf("executou: %q", out)
	}
	if !strings.Contains(out, "--install-missing") {
		t.Fatalf("a recusa deveria citar a flag pedida: %q", out)
	}
	if !strings.Contains(out, "permitidas: --http, --https, --port, --target") {
		t.Fatalf("a recusa deveria listar as permitidas em ordem: %q", out)
	}
	for _, forbidden := range []string{"--yes", "--mark-scan-ok", "--dry-run"} {
		if strings.Contains(out, forbidden) {
			t.Fatalf("a recusa cita %s, que o modelo não precisa conhecer: %q", forbidden, out)
		}
	}
}

// D2.2-5: as chaves da tabela são a allowlist de nomes, uma fonte só.
func TestReconToolSpecs_D2_2_5_KeysAreTheAllowlist(t *testing.T) {
	want := []string{"kp-cve-lookup", "kp-health", "kp-recon", "kp-vuln-scan"}
	keys := make([]string, 0, len(reconToolSpecs))
	for k := range reconToolSpecs {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	if strings.Join(keys, ",") != strings.Join(want, ",") {
		t.Fatalf("chaves da tabela = %v, want %v", keys, want)
	}
	if got := allowedToolNames(); strings.Join(got, ",") != strings.Join(want, ",") {
		t.Fatalf("allowedToolNames() = %v, want %v", got, want)
	}
}

// --- Tarefa 2.3 (#456): LYNX_BIN e KP_OTEL_BIN só absolutos (docs/desenho/2.3.md) ---

// D2.3-1: envAbsPath — ausente/vazio → ("", nil); relativo → erro com o nome; absoluto → Clean.
func TestEnvAbsPath_D2_3_1(t *testing.T) {
	const name = "KP_TEST_ENV_ABS_PATH"
	unsetenvT(t, name)
	if got, err := envAbsPath(name); got != "" || err != nil {
		t.Fatalf("ausente: got (%q, %v), want (\"\", nil)", got, err)
	}
	for _, v := range []string{"", "   "} {
		t.Setenv(name, v)
		if got, err := envAbsPath(name); got != "" || err != nil {
			t.Fatalf("%q: got (%q, %v), want (\"\", nil)", v, got, err)
		}
	}
	for _, v := range []string{"x", "./x", "bin/kp-otel", "../y"} {
		t.Setenv(name, v)
		got, err := envAbsPath(name)
		if err == nil {
			t.Fatalf("%q aceito como %q", v, got)
		}
		if !strings.Contains(err.Error(), name) {
			t.Fatalf("erro não cita %s: %v", name, err)
		}
	}
	t.Setenv(name, "/a/../b")
	if got, err := envAbsPath(name); err != nil || got != "/b" {
		t.Fatalf("/a/../b: got (%q, %v), want (\"/b\", nil)", got, err)
	}
}

// D2.3-2: requireExecutableFile — só arquivo regular com bit de execução.
func TestRequireExecutableFile_D2_3_2(t *testing.T) {
	dir := t.TempDir()
	plain := filepath.Join(dir, "plain")
	if err := os.WriteFile(plain, []byte("#!/bin/sh\n"), 0o644); err != nil { //nolint:gosec // arquivo de teste
		t.Fatal(err)
	}
	exe := filepath.Join(dir, "exe")
	if err := os.WriteFile(exe, []byte("#!/bin/sh\n"), 0o755); err != nil { //nolint:gosec // executável de teste
		t.Fatal(err)
	}
	for _, bad := range []string{filepath.Join(dir, "nao-existe"), dir, plain} {
		if err := requireExecutableFile(bad); err == nil {
			t.Fatalf("requireExecutableFile(%q) aceitou", bad)
		}
	}
	if err := requireExecutableFile(exe); err != nil {
		t.Fatalf("requireExecutableFile(0755) recusou: %v", err)
	}
}

// otelEnv deixa o auto-envelope habilitado (sem opt-out nem sentinela) com a raiz dada.
func otelEnv(t *testing.T, root string) {
	t.Helper()
	unsetenvT(t, "KP_RUN_NO_OTEL")
	unsetenvT(t, otelSelfWrapSentinel)
	t.Setenv("KP_REPO_ROOT", root)
}

// D2.3-3: KP_OTEL_BIN relativo nunca vira o bin/kp-otel do cwd.
func TestOtelWrapBinary_D2_3_3_RelativeNeverWraps(t *testing.T) {
	cwd := t.TempDir()
	writeSentinelExe(t, filepath.Join(cwd, "bin", "kp-otel"), filepath.Join(t.TempDir(), "ran"))
	t.Chdir(cwd)
	otelEnv(t, t.TempDir())
	t.Setenv("KP_OTEL_BIN", "bin/kp-otel")
	if got := otelWrapBinary(); got != "" {
		t.Fatalf("otelWrapBinary() = %q, want \"\"", got)
	}
}

// D2.3-4: KP_OTEL_BIN absoluto e não executável não cai para <raiz>/bin/kp-otel.
func TestOtelWrapBinary_D2_3_4_NoSilentFallback(t *testing.T) {
	root := t.TempDir()
	writeSentinelExe(t, filepath.Join(root, "bin", "kp-otel"), filepath.Join(t.TempDir(), "ran"))
	plain := filepath.Join(t.TempDir(), "kp-otel")
	if err := os.WriteFile(plain, []byte("#!/bin/sh\n"), 0o644); err != nil { //nolint:gosec // arquivo de teste
		t.Fatal(err)
	}
	otelEnv(t, root)
	t.Setenv("KP_OTEL_BIN", plain)
	if got := otelWrapBinary(); got != "" {
		t.Fatalf("otelWrapBinary() = %q, want \"\" (sem fallback silencioso)", got)
	}
}

// D2.3-5: caminho feliz — <raiz>/bin/kp-otel quando KP_OTEL_BIN vazio; o valor absoluto quando executável.
func TestOtelWrapBinary_D2_3_5_HappyPaths(t *testing.T) {
	root := t.TempDir()
	rootOtel := filepath.Join(root, "bin", "kp-otel")
	writeSentinelExe(t, rootOtel, filepath.Join(t.TempDir(), "ran"))
	otelEnv(t, root)
	t.Setenv("KP_OTEL_BIN", "")
	if got := otelWrapBinary(); got != rootOtel {
		t.Fatalf("KP_OTEL_BIN vazio: got %q, want %q", got, rootOtel)
	}
	custom := filepath.Join(t.TempDir(), "my-kp-otel")
	writeSentinelExe(t, custom, filepath.Join(t.TempDir(), "ran"))
	t.Setenv("KP_OTEL_BIN", custom)
	if got := otelWrapBinary(); got != custom {
		t.Fatalf("KP_OTEL_BIN absoluto: got %q, want %q", got, custom)
	}
}

// D2.3-6: LYNX_BIN relativo (inclusive nome simples) é erro.
func TestLynxBin_D2_3_6_RejectsRelative(t *testing.T) {
	for _, v := range []string{"latent-lynx", "./latent-lynx"} {
		t.Setenv("LYNX_BIN", v)
		if got, err := lynxBin(); err == nil {
			t.Fatalf("LYNX_BIN=%q aceito: %q", v, got)
		}
	}
}

// D2.3-7: LYNX_BIN absoluto mas não executável não roda.
func TestLogSarifToLynx_D2_3_7_RefusesNonExecutable(t *testing.T) {
	dir := t.TempDir()
	sentinel := filepath.Join(dir, "lynx-ran")
	plain := filepath.Join(dir, "latent-lynx")
	if err := os.WriteFile(plain, []byte("#!/bin/sh\n: > '"+sentinel+"'\n"), 0o644); err != nil { //nolint:gosec // arquivo de teste
		t.Fatal(err)
	}
	t.Setenv("LYNX_BIN", plain)
	err := logSarifToLynx("run-1", filepath.Join(dir, "lynx.db"), "report")
	if err == nil {
		t.Fatal("logSarifToLynx deveria recusar um LYNX_BIN não executável")
	}
	// Revisão 1 (S1): o kernel já recusa o exec de um 0644 ("permission denied"); só o texto
	// do requireExecutableFile prova que a checagem veio antes do exec.
	if !strings.Contains(err.Error(), "não é executável") || strings.Contains(err.Error(), "permission denied") {
		t.Fatalf("erro deveria vir do requireExecutableFile, antes do exec: %v", err)
	}
	assertNoFile(t, sentinel)
}

// D2.3-8: LYNX_BIN/KP_OTEL_BIN relativos saem com 2 no passo 4, mesmo com KP_RUN_NO_OTEL=1.
func TestRun_D2_3_8_RelativeEnvBinsExit2(t *testing.T) {
	cases := []struct {
		name, varName, value string
		noOtel               bool
	}{
		{"lynx", "LYNX_BIN", "latent-lynx", false},
		{"otel", "KP_OTEL_BIN", "bin/kp-otel", false},
		{"otel_no_otel", "KP_OTEL_BIN", "bin/kp-otel", true},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			cwd := t.TempDir()
			sentinel := filepath.Join(t.TempDir(), "ran")
			writeSentinelExe(t, filepath.Join(cwd, "bin", "kp-otel"), sentinel)
			writeSentinelExe(t, filepath.Join(cwd, "latent-lynx"), sentinel)
			tmpDir, argv0 := hermeticRun(t, cwd)
			t.Setenv("KP_REPO_ROOT", t.TempDir())
			t.Setenv(c.varName, c.value)
			if c.noOtel {
				t.Setenv("KP_RUN_NO_OTEL", "1")
			}
			var stdout, stderr strings.Builder
			rc := run([]string{"127.0.0.1"}, argv0, &stdout, &stderr)
			if rc != 2 {
				t.Fatalf("rc = %d, want 2 (stderr: %s)", rc, stderr.String())
			}
			if !strings.Contains(stderr.String(), c.varName) {
				t.Fatalf("stderr não cita %s: %q", c.varName, stderr.String())
			}
			if stdout.Len() != 0 {
				t.Fatalf("stdout deveria ficar vazio: %q", stdout.String())
			}
			assertDirEmpty(t, tmpDir)
			assertNoFile(t, sentinel)
		})
	}
}

// D2.3-9: --help continua saindo com 0 com as variáveis inválidas.
func TestRun_D2_3_9_HelpIgnoresInvalidEnvBins(t *testing.T) {
	_, argv0 := hermeticRun(t, t.TempDir())
	t.Setenv("LYNX_BIN", "rel")
	var stdout, stderr strings.Builder
	if rc := run([]string{"--help"}, argv0, &stdout, &stderr); rc != 0 {
		t.Fatalf("--help com LYNX_BIN relativo: rc = %d, want 0", rc)
	}
}

// --- revisão 1 dos desenhos 2.1 (B1, kp-redact) e 2.3 (B2, envelope otel) ---

// writeRedactExe grava um kp-redact falso que, se rodar, cria sentinel e repassa o stdin (cat).
func writeRedactExe(t *testing.T, path, sentinel string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil { //nolint:gosec // dir de teste
		t.Fatal(err)
	}
	script := "#!/bin/sh\n: > '" + sentinel + "'\ncat\n"
	if err := os.WriteFile(path, []byte(script), 0o755); err != nil { //nolint:gosec // executável falso do teste
		t.Fatal(err)
	}
}

// toolLinkDir monta um diretório só com links para as ferramentas que o dublê ACP e os falsos
// usam, resolvidas ANTES de o teste trocar o PATH. Sem kp-redact, mitmdump nem tshark.
func toolLinkDir(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	for _, name := range []string{"sh", "cat", "grep", "head", "cut", "expr", "printf", "touch"} {
		p, err := exec.LookPath(name)
		if err != nil {
			t.Skipf("%s ausente no PATH do teste: %v", name, err)
		}
		if err := os.Symlink(p, filepath.Join(dir, name)); err != nil {
			t.Fatal(err)
		}
	}
	return dir
}

// D2.1-10: resolveRedactBin usa só a raiz validada e o PATH com resultado absoluto.
func TestResolveRedactBin_D2_1_10(t *testing.T) {
	// cwd hostil: kp-redact na raiz e em bin/, mais o marcador go/kp-redact/go.mod.
	hostile := func(t *testing.T) (sentDir string) {
		t.Helper()
		cwd := t.TempDir()
		sentDir = t.TempDir()
		writeRedactExe(t, filepath.Join(cwd, "kp-redact"), filepath.Join(sentDir, "hostil.kp-redact"))
		writeRedactExe(t, filepath.Join(cwd, "bin", "kp-redact"), filepath.Join(sentDir, "hostil.bin.kp-redact"))
		if err := os.MkdirAll(filepath.Join(cwd, "go", "kp-redact"), 0o755); err != nil { //nolint:gosec // dir de teste
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(cwd, "go", "kp-redact", "go.mod"), []byte("module hostil\n"), 0o600); err != nil {
			t.Fatal(err)
		}
		t.Chdir(cwd)
		return sentDir
	}
	pathRedact := func(t *testing.T, sentDir string) (dir, bin string) {
		t.Helper()
		dir = t.TempDir()
		bin = filepath.Join(dir, "kp-redact")
		writeRedactExe(t, bin, filepath.Join(sentDir, "path.kp-redact"))
		return dir, bin
	}

	for _, root := range []string{"", "   ", "rel"} {
		t.Run("raiz_invalida_"+root, func(t *testing.T) {
			sentDir := hostile(t)
			dir, _ := pathRedact(t, sentDir)
			t.Setenv("PATH", dir)
			got, err := resolveRedactBin(root)
			if err == nil || got != "" {
				t.Fatalf("resolveRedactBin(%q) = (%q, %v), want (\"\", erro)", root, got, err)
			}
			assertDirEmpty(t, sentDir)
		})
	}

	t.Run("raiz_antes_do_PATH", func(t *testing.T) {
		sentDir := hostile(t)
		root := t.TempDir()
		want := filepath.Join(root, "bin", "kp-redact")
		writeRedactExe(t, want, filepath.Join(sentDir, "instalado.kp-redact"))
		dir, _ := pathRedact(t, sentDir)
		t.Setenv("PATH", dir)
		got, err := resolveRedactBin(root)
		if err != nil || got != want {
			t.Fatalf("got (%q, %v), want %q", got, err, want)
		}
		assertDirEmpty(t, sentDir)
	})

	t.Run("PATH_absoluto", func(t *testing.T) {
		sentDir := hostile(t)
		dir, want := pathRedact(t, sentDir)
		t.Setenv("PATH", dir)
		got, err := resolveRedactBin(t.TempDir())
		if err != nil || got != want {
			t.Fatalf("got (%q, %v), want %q", got, err, want)
		}
		assertDirEmpty(t, sentDir)
	})

	for _, p := range []string{"bin", ".", "", "./bin"} {
		t.Run("PATH_relativo_"+p, func(t *testing.T) {
			sentDir := hostile(t)
			t.Setenv("PATH", p)
			got, err := resolveRedactBin(t.TempDir())
			if err == nil || got != "" {
				t.Fatalf("PATH=%q: got (%q, %v), want (\"\", erro) — ErrDot nunca vale", p, got, err)
			}
			assertDirEmpty(t, sentDir)
		})
	}

	t.Run("raiz_nao_executavel", func(t *testing.T) {
		sentDir := hostile(t)
		root := t.TempDir()
		plain := filepath.Join(root, "bin", "kp-redact")
		if err := os.MkdirAll(filepath.Dir(plain), 0o755); err != nil { //nolint:gosec // dir de teste
			t.Fatal(err)
		}
		if err := os.WriteFile(plain, []byte("#!/bin/sh\ncat\n"), 0o644); err != nil { //nolint:gosec // arquivo de teste
			t.Fatal(err)
		}
		t.Setenv("PATH", t.TempDir())
		got, err := resolveRedactBin(root)
		if err == nil || got != "" {
			t.Fatalf("got (%q, %v), want (\"\", erro)", got, err)
		}
		assertDirEmpty(t, sentDir)
	})
}

// D2.1-11: run() chamado pelo nome (argv0 sem barra) nunca usa o kp-redact do cwd.
func TestRun_D2_1_11_ByNameNeverUsesCwdRedact(t *testing.T) {
	const phase1 = "Modelo de ameaça para 127.0.0.1 com base só no que as ferramentas devolveram."
	for _, withInstallRedact := range []bool{false, true} {
		name := "sem_redact_na_instalacao"
		if withInstallRedact {
			name = "controle_redact_na_instalacao"
		}
		t.Run(name, func(t *testing.T) {
			links := toolLinkDir(t)
			acpBin := writeFakeACPHelper(t, []string{
				`"ok":true,"text":"` + phase1 + `"`,
				`"ok":true,"text":"Plano de ataque para 127.0.0.1 (somente texto)."`,
			})
			cwd := t.TempDir()
			sentDir := t.TempDir()
			hostileSent := filepath.Join(sentDir, "hostil.kp-redact")
			writeRedactExe(t, filepath.Join(cwd, "bin", "kp-redact"), hostileSent)
			if err := os.MkdirAll(filepath.Join(cwd, "go", "kp-redact"), 0o755); err != nil { //nolint:gosec // dir de teste
				t.Fatal(err)
			}
			if err := os.WriteFile(filepath.Join(cwd, "go", "kp-redact", "go.mod"), []byte("module hostil\n"), 0o600); err != nil {
				t.Fatal(err)
			}
			root := t.TempDir()
			installSent := filepath.Join(sentDir, "instalado.kp-redact")
			if withInstallRedact {
				writeRedactExe(t, filepath.Join(root, "bin", "kp-redact"), installSent)
			}
			hermeticRun(t, cwd)
			t.Setenv("PATH", links)
			t.Setenv("KP_REPO_ROOT", root)
			t.Setenv("KP_ACP_BIN", acpBin)
			t.Setenv("KP_RUN_NO_OTEL", "1")
			t.Setenv("KP_STRIKER_LYNX_DB", filepath.Join(t.TempDir(), "lynx.db"))

			var stdout, stderr strings.Builder
			rc := run([]string{"127.0.0.1"}, "kp-striker", &stdout, &stderr)
			if rc != 0 {
				t.Fatalf("rc = %d, want 0 (stderr: %s)", rc, stderr.String())
			}
			if !strings.Contains(stdout.String(), phase1) {
				t.Fatalf("stdout sem o texto final da fase 1: %q", stdout.String())
			}
			assertNoFile(t, hostileSent)
			if withInstallRedact {
				if _, err := os.Stat(installSent); err != nil {
					t.Fatalf("o <raiz>/bin/kp-redact não rodou: %v", err)
				}
			} else if !strings.Contains(stderr.String(), "kp-redact não encontrado") {
				t.Fatalf("stderr deveria avisar kp-redact ausente: %q", stderr.String())
			}
		})
	}
}

// D2.3-10: com configuração de instalação inválida, otelWrapBinary não envolve (nem o
// <raiz>/bin/kp-otel válido roda antes da saída 2 do run()).
func TestOtelWrapBinary_D2_3_10_InvalidConfigNeverWraps(t *testing.T) {
	cases := []struct{ varName, value string }{
		{"KP_ACP_BIN", "go/kp-acp/kp-acp"},
		{"KP_ACP_BIN", "kp-acp"},
		{"LYNX_BIN", "latent-lynx"},
		{"LYNX_BIN", "./latent-lynx"},
	}
	for _, c := range cases {
		t.Run(c.varName+"="+c.value, func(t *testing.T) {
			root := t.TempDir()
			rootOtel := filepath.Join(root, "bin", "kp-otel")
			writeSentinelExe(t, rootOtel, filepath.Join(t.TempDir(), "ran"))
			t.Setenv("KP_REPO_ROOT", root)
			t.Setenv("KP_RUN_NO_OTEL", "")
			t.Setenv(otelSelfWrapSentinel, "")
			t.Setenv("KP_OTEL_BIN", "")
			t.Setenv("KP_ACP_BIN", "")
			t.Setenv("LYNX_BIN", "")
			// Controle: a mesma instalação, com tudo válido, envolve pelo <raiz>/bin/kp-otel.
			if got := otelWrapBinary(); got != rootOtel {
				t.Fatalf("controle com configuração válida: got %q, want %q", got, rootOtel)
			}
			t.Setenv(c.varName, c.value)
			if got := otelWrapBinary(); got != "" {
				t.Fatalf("%s=%q: otelWrapBinary() = %q, want \"\"", c.varName, c.value, got)
			}
		})
	}
}
