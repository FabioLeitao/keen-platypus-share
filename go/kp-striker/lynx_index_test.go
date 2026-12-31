package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// writeArgvLynx grava um latent-lynx falso que registra um argumento por linha em argvFile,
// consome o stdin, escreve errText no stderr e sai com rc.
func writeArgvLynx(t *testing.T, argvFile, errText, rc string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "latent-lynx")
	script := "#!/bin/sh\nprintf '%s\\n' \"$@\" > '" + argvFile + "'\ncat > /dev/null\n"
	if errText != "" {
		script += "echo '" + errText + "' >&2\n"
	}
	script += "exit " + rc + "\n"
	if err := os.WriteFile(p, []byte(script), 0o755); err != nil { //nolint:gosec // executável falso do teste
		t.Fatal(err)
	}
	return p
}

func readArgv(t *testing.T, argvFile string) []string {
	t.Helper()
	raw, err := os.ReadFile(argvFile) //nolint:gosec // caminho do próprio teste
	if err != nil {
		t.Fatalf("o latent-lynx falso não rodou: %v", err)
	}
	return strings.Split(strings.TrimSuffix(string(raw), "\n"), "\n")
}

// #545: o embedder vai sempre explícito, porque o padrão da CLI do Lynx 0.1.0 é candle.
func TestLogSarifToLynx_545_ExplicitEmbedder(t *testing.T) {
	model := t.TempDir()
	cases := []struct{ name, embedder, modelDir, want string }{
		{"ausente_e_mock", "", "", "--embedder mock"},
		{"mock_ignora_model_dir", "mock", model, "--embedder mock"},
		{"candle", " candle ", model, "--embedder candle --model-dir " + model},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			argvFile := filepath.Join(t.TempDir(), "argv")
			db := filepath.Join(t.TempDir(), "lynx.db")
			t.Setenv("LYNX_BIN", writeArgvLynx(t, argvFile, "", "0"))
			t.Setenv("KP_LYNX_EMBEDDER", c.embedder)
			t.Setenv("KP_LYNX_MODEL_DIR", c.modelDir)
			if err := logSarifToLynx("run-1", db, "report"); err != nil {
				t.Fatalf("logSarifToLynx: %v", err)
			}
			if got, want := strings.Join(readArgv(t, argvFile), " "), "--db "+db+" "+c.want; got != want {
				t.Fatalf("argv = %q, want %q", got, want)
			}
		})
	}
}

// #545: configuração inválida é erro claro ANTES de o Lynx rodar.
func TestLogSarifToLynx_545_InvalidConfigNeverRunsLynx(t *testing.T) {
	cases := []struct{ name, embedder, modelDir, want string }{
		{"candle_sem_model_dir", "candle", "  ", "KP_LYNX_MODEL_DIR"},
		{"candle_model_dir_inexistente", "candle", "/nao/existe/kp-545", "KP_LYNX_MODEL_DIR"},
		{"embedder_desconhecido", "openai", "", "KP_LYNX_EMBEDDER"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			argvFile := filepath.Join(t.TempDir(), "argv")
			t.Setenv("LYNX_BIN", writeArgvLynx(t, argvFile, "", "0"))
			t.Setenv("KP_LYNX_EMBEDDER", c.embedder)
			t.Setenv("KP_LYNX_MODEL_DIR", c.modelDir)
			err := logSarifToLynx("run-1", filepath.Join(t.TempDir(), "lynx.db"), "report")
			if err == nil || !strings.Contains(err.Error(), c.want) {
				t.Fatalf("err = %v, want citando %s", err, c.want)
			}
			assertNoFile(t, argvFile)
		})
	}
}

// runWithLynx roda o striker inteiro com o ACP falso e o LYNX_BIN dado.
func runWithLynx(t *testing.T, lynx, embedder string) (stdout, stderr string) {
	t.Helper()
	links := toolLinkDir(t)
	acpBin := writeFakeACPHelper(t, []string{
		`"ok":true,"text":"Modelo de ameaça para 127.0.0.1."`,
		`"ok":true,"text":"Plano de ataque para 127.0.0.1 (somente texto)."`,
	})
	_, argv0 := hermeticRun(t, t.TempDir())
	t.Setenv("PATH", links)
	t.Setenv("KP_REPO_ROOT", t.TempDir())
	t.Setenv("KP_ACP_BIN", acpBin)
	t.Setenv("KP_RUN_NO_OTEL", "1")
	t.Setenv("LYNX_BIN", lynx)
	t.Setenv("KP_LYNX_EMBEDDER", embedder)
	t.Setenv("KP_LYNX_MODEL_DIR", "")
	t.Setenv("KP_STRIKER_LYNX_DB", filepath.Join(t.TempDir(), "lynx.db"))
	var out, errOut strings.Builder
	if rc := run([]string{"127.0.0.1"}, argv0, &out, &errOut); rc != 0 {
		t.Fatalf("rc = %d, want 0: a indexação é best-effort (stderr: %s)", rc, errOut.String())
	}
	return out.String(), errOut.String()
}

// #545: falha do Lynx sai no stderr e como marcador no resumo; o código de saída continua 0.
func TestRun_545_LynxFailureIsVisible(t *testing.T) {
	lynx := writeArgvLynx(t, filepath.Join(t.TempDir(), "argv"), "lynx: fatal: boom-545", "1")
	cases := []struct{ name, embedder, reason string }{
		{"lynx_falha", "mock", "boom-545"},
		{"candle_sem_model_dir", "candle", "KP_LYNX_MODEL_DIR"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			stdout, stderr := runWithLynx(t, lynx, c.embedder)
			if !strings.Contains(stderr, "kp-striker: AVISO — lynx:") || !strings.Contains(stderr, c.reason) {
				t.Fatalf("stderr sem o aviso do Lynx: %q", stderr)
			}
			if !strings.Contains(stdout, "[lynx] NÃO INDEXADO (best-effort") || !strings.Contains(stdout, c.reason) {
				t.Fatalf("resumo sem o marcador: %q", stdout)
			}
			if strings.Contains(stdout, "relatório indexado") {
				t.Fatalf("resumo afirma indexação que falhou: %q", stdout)
			}
		})
	}
}

// #545: com mock, resumo e stderr dizem que o índice não é semântico.
func TestRun_545_MockIsDeclaredNotSemantic(t *testing.T) {
	stdout, stderr := runWithLynx(t, writeArgvLynx(t, filepath.Join(t.TempDir(), "argv"), "", "0"), "")
	if !strings.Contains(stdout, "[lynx] relatório indexado") {
		t.Fatalf("resumo sem a indexação: %q", stdout)
	}
	for name, text := range map[string]string{"stdout": stdout, "stderr": stderr} {
		if !strings.Contains(text, "embedder=mock") || !strings.Contains(text, "não é semântic") {
			t.Fatalf("%s não declara o mock: %q", name, text)
		}
	}
}

// #545: o registro tem os dois campos sem os quais o latent-lynx descarta a linha inteira
// (src/quati.rs: type != "file" ou excerptStatus != "EXCERPT_OK" → skip).
func TestLogSarifToLynx_545_RecordIsAcceptedByQuatiAdapter(t *testing.T) {
	captured := filepath.Join(t.TempDir(), "stdin.jsonl")
	fake := filepath.Join(t.TempDir(), "latent-lynx")
	if err := os.WriteFile(fake, []byte("#!/bin/sh\ncat > '"+captured+"'\n"), 0o755); err != nil { //nolint:gosec // executável falso do teste
		t.Fatal(err)
	}
	t.Setenv("LYNX_BIN", fake)
	t.Setenv("KP_LYNX_EMBEDDER", "mock")
	if err := logSarifToLynx("run-1", filepath.Join(t.TempDir(), "lynx.db"), "report"); err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(captured) //nolint:gosec // caminho do próprio teste
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{`"type":"file"`, `"excerptStatus":"EXCERPT_OK"`} {
		if !strings.Contains(string(raw), want) {
			t.Fatalf("registro sem %s: %s", want, raw)
		}
	}
}
