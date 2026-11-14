package main

// Cliente ACP pro kp-striker — mesmo protocolo JSON-line de fpc/common/kpharnessacp.pas
// (go/kp-acp já é real, já usado pelo kp-review-phased via KP_HARNESS_TRANSPORT=acp; aqui é
// reuso do protocolo, não trabalho novo de design). kp-acp mantém UM processo zero-acp vivo
// pro run inteiro — isso dá sessão real contínua entre fases (#331), nunca re-stuffing manual
// de texto no prompt seguinte como o transporte exec faz hoje.
//
// Achado ao vivo (2026-10-01): kp-acp abre sessão em modo "plan" (read-only, shell escondido)
// por padrão — teríamos que pedir "mode":"auto" explicitamente pra ter exec_command visível.
// Mesmo assim, o motor de sandbox por baixo (NetworkDeny em exec_command) é o MESMO do `zero`
// usado via exec — ACP não necessariamente resolve o bloqueio de rede, é outro protocolo de
// controle sobre o mesmo runtime. Registrado no plano, não prometido como fix.

import (
	"bufio"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"time"
)

type acpRequest struct {
	ID       int    `json:"id,omitempty"`
	Op       string `json:"op"`
	Profile  string `json:"profile,omitempty"`
	Cwd      string `json:"cwd,omitempty"`
	Model    string `json:"model,omitempty"`
	Mode     string `json:"mode,omitempty"`
	Session  string `json:"session,omitempty"`
	TextFile string `json:"text_file,omitempty"`
	TimeoutS int    `json:"timeout_s,omitempty"`
}

type acpUsage struct {
	Input  int `json:"input"`
	Output int `json:"output"`
	Cached int `json:"cached"`
}

// acpToolNote espelha kpacp.ToolNote (go/kpacp/collector.go) — evidência ESTRUTURADA de que o
// agente de fato anunciou um tool_call durante o turno (ex.: carregar a skill security-recon),
// nunca inferida de grep em texto livre.
type acpToolNote struct {
	Kind   string `json:"kind"`
	Title  string `json:"title"`
	Status string `json:"status,omitempty"`
}

type acpResponse struct {
	ID      int              `json:"id"`
	OK      bool             `json:"ok"`
	Error   string           `json:"error,omitempty"`
	Session string           `json:"session,omitempty"`
	Text    string           `json:"text,omitempty"`
	Stop    string           `json:"stop,omitempty"`
	Usage   *acpUsage        `json:"usage,omitempty"`
	Tools   []acpToolNote    `json:"tools,omitempty"`
	Denied  []map[string]any `json:"denied,omitempty"`
	Agent   []string         `json:"agent,omitempty"`
}

// acpClient fala com um processo kp-acp vivo pro run inteiro (1 sessão, N prompts) — nunca
// um processo por fase, pra ter continuidade real de contexto entre fase 1 e fase 2.
type acpClient struct {
	cmd    *exec.Cmd
	stdin  *bufio.Writer
	stdout *bufio.Reader
	nextID int
}

// locateACPHelper resolve o binário kp-acp — mesma convenção de LocateGoBinary em
// fpc/common/kpcommon.pas: KP_ACP_BIN explícito (só absoluto), senão go/kp-acp/kp-acp sob a raiz
// de instalação. Raiz vazia ou relativa é recusada ANTES de olhar KP_ACP_BIN (#447): nunca
// devolve caminho relativo ao diretório corrente.
func locateACPHelper(root string) (string, error) {
	if !isAbsInstallRoot(root) {
		return "", fmt.Errorf("kp-acp: raiz de instalação inválida %q (KP_REPO_ROOT precisa ser absoluto)", root)
	}
	v, err := envAbsPath("KP_ACP_BIN")
	if err != nil {
		return "", err
	}
	if v != "" {
		return v, nil
	}
	cand := filepath.Join(root, "go", "kp-acp", "kp-acp")
	if _, err := os.Stat(cand); err == nil { //#nosec G703 -- root from KP_REPO_ROOT/repoRoot(), operator-controlled repo layout, never target-derived
		return cand, nil
	}
	return "", fmt.Errorf("kp-acp não encontrado (defina KP_ACP_BIN ou rode scripts/build-native-bins.sh)")
}

func startACPHelper(binPath string) (*acpClient, error) {
	cmd := exec.Command(binPath) //#nosec G204 -- binPath from locateACPHelper: absolute KP_ACP_BIN or <absolute KP_REPO_ROOT>/go/kp-acp/kp-acp (#447), operator-controlled, never target-derived
	stdinPipe, err := cmd.StdinPipe()
	if err != nil {
		return nil, fmt.Errorf("kp-acp stdin pipe: %w", err)
	}
	stdoutPipe, err := cmd.StdoutPipe()
	if err != nil {
		return nil, fmt.Errorf("kp-acp stdout pipe: %w", err)
	}
	cmd.Stderr = os.Stderr
	if err := cmd.Start(); err != nil {
		return nil, fmt.Errorf("kp-acp não iniciou: %w", err)
	}
	c := &acpClient{
		cmd:    cmd,
		stdin:  bufio.NewWriter(stdinPipe),
		stdout: bufio.NewReader(stdoutPipe),
	}
	if _, err := c.call(acpRequest{Op: "hello"}, 15*time.Second); err != nil {
		_ = c.stop()
		return nil, fmt.Errorf("kp-acp hello: %w", err)
	}
	return c, nil
}

// call escreve uma linha JSON e lê exatamente uma linha JSON de volta — mesmo contrato do
// TAcpHelper.Call em kpharnessacp.pas (um id por requisição, eco obrigatório na resposta).
func (c *acpClient) call(req acpRequest, timeout time.Duration) (*acpResponse, error) {
	c.nextID++
	req.ID = c.nextID
	line, err := json.Marshal(req)
	if err != nil {
		return nil, err
	}
	if _, err := c.stdin.Write(append(line, '\n')); err != nil {
		return nil, fmt.Errorf("kp-acp: falha ao escrever: %w", err)
	}
	if err := c.stdin.Flush(); err != nil {
		return nil, fmt.Errorf("kp-acp: falha ao enviar: %w", err)
	}
	type result struct {
		resp *acpResponse
		err  error
	}
	ch := make(chan result, 1)
	go func() {
		respLine, rErr := c.stdout.ReadString('\n')
		if rErr != nil {
			ch <- result{nil, fmt.Errorf("kp-acp: sem resposta: %w", rErr)}
			return
		}
		var resp acpResponse
		if uErr := json.Unmarshal([]byte(respLine), &resp); uErr != nil {
			ch <- result{nil, fmt.Errorf("kp-acp: resposta inválida: %w", uErr)}
			return
		}
		ch <- result{&resp, nil}
	}()
	select {
	case r := <-ch:
		if r.err != nil {
			return nil, r.err
		}
		if r.resp.ID != req.ID {
			return nil, fmt.Errorf("kp-acp: resposta fora de ordem (id %d, esperado %d)", r.resp.ID, req.ID)
		}
		return r.resp, nil
	case <-time.After(timeout):
		return nil, fmt.Errorf("kp-acp: sem resposta em %s", timeout)
	}
}

func (c *acpClient) openSession(profile, cwd, model, mode string) (string, error) {
	resp, err := c.call(acpRequest{Op: "session", Profile: profile, Cwd: cwd, Model: model, Mode: mode}, 90*time.Second)
	if err != nil {
		return "", err
	}
	if !resp.OK {
		return "", fmt.Errorf("kp-acp sessão recusada: %s", resp.Error)
	}
	if resp.Session == "" {
		return "", fmt.Errorf("kp-acp devolveu sessão vazia")
	}
	return resp.Session, nil
}

// prompt escreve o texto num arquivo temporário (protocolo usa text_file, não texto inline —
// evita escapar JSON dentro de JSON) e manda pro kp-acp.
func (c *acpClient) prompt(profile, sessionID, promptText, model string, timeoutS int) (*acpResponse, error) {
	f, err := os.CreateTemp("", "kp-striker-acp-prompt-*.txt")
	if err != nil {
		return nil, fmt.Errorf("kp-acp: arquivo de prompt: %w", err)
	}
	defer os.Remove(f.Name())
	if _, err := f.WriteString(promptText); err != nil {
		_ = f.Close()
		return nil, fmt.Errorf("kp-acp: escrever prompt: %w", err)
	}
	if err := f.Close(); err != nil {
		return nil, fmt.Errorf("kp-acp: fechar prompt: %w", err)
	}
	// o helper enforça TimeoutS ele mesmo e cancela o turno; esperamos um pouco mais que isso.
	resp, err := c.call(acpRequest{
		Op: "prompt", Profile: profile, Session: sessionID,
		TextFile: f.Name(), Model: model, TimeoutS: timeoutS,
	}, time.Duration(timeoutS+60)*time.Second)
	return resp, err
}

func (c *acpClient) stop() error {
	if c.cmd == nil || c.cmd.Process == nil {
		return nil
	}
	_, _ = c.call(acpRequest{Op: "quit"}, 5*time.Second)
	done := make(chan error, 1)
	go func() { done <- c.cmd.Wait() }()
	select {
	case <-done:
	case <-time.After(4 * time.Second):
		_ = c.cmd.Process.Kill()
	}
	return nil
}

// acpResponseToJSONL sintetiza o MESMO formato de linha que harnessFinal/harnessErrorInfo já
// sabem ler do transporte exec — assim o resto do kp-striker (guard groundedInTarget, evidência,
// parsing) funciona idêntico, transporte é detalhe de callHarness, nunca do resto do programa.
func acpResponseToJSONL(resp *acpResponse, callErr error) string {
	if callErr != nil {
		b, _ := json.Marshal(map[string]string{"type": "error", "code": "acp_transport_error", "message": callErr.Error()})
		return string(b) + "\n"
	}
	if !resp.OK {
		code := resp.Stop
		if code == "" {
			code = "incomplete"
		}
		errLine, _ := json.Marshal(map[string]string{"type": "error", "code": code, "message": resp.Error})
		finalLine, _ := json.Marshal(map[string]string{"type": "final", "text": resp.Text})
		return string(errLine) + "\n" + string(finalLine) + "\n"
	}
	finalLine, _ := json.Marshal(map[string]string{"type": "final", "text": resp.Text})
	return string(finalLine) + "\n"
}

// acpTimeoutSeconds resolve maxTurns (string, turnos) pro timeout em segundos que o protocolo
// ACP espera — kp-acp não tem conceito de "turnos", só timeout de parede por prompt.
func acpTimeoutSeconds(maxTurns string, fallback int) int {
	n, err := strconv.Atoi(maxTurns)
	if err != nil || n <= 0 {
		return fallback
	}
	const secsPerTurn = 180 // estimativa conservadora, ajustável — não medido ainda
	return n * secsPerTurn
}
