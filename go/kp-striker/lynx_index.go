package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

// Indexação do relatório no latent-lynx (#545). O embedder vem das mesmas variáveis que o
// kp-lynx-query lê (fpc/common/kplynxquery.pas), para índice e consulta não divergirem.
const (
	lynxEmbedderEnv = "KP_LYNX_EMBEDDER"  // mock (padrão) ou candle
	lynxModelDirEnv = "KP_LYNX_MODEL_DIR" // obrigatória com candle
)

// lynxBin resolve o binário do latent-lynx — LYNX_BIN primeiro (mesma convenção de env
// configurável de outras integrações), senão PATH (mesmo harness-agnóstico do resto do pacote).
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

// lynxRecord espelha o schema REAL de latent-lynx/src/quati.rs (QuatiFileLine, camelCase). O
// Lynx descarta a linha se type não for "file" ou excerptStatus não for "EXCERPT_OK".
type lynxRecord struct {
	Type          string `json:"type"`
	RelPath       string `json:"relPath"`
	Hash          string `json:"hash"`
	Excerpt       string `json:"excerpt"`
	ExcerptStatus string `json:"excerptStatus"`
}

// lynxEmbedder devolve o embedder configurado ("mock" quando a variável está ausente).
func lynxEmbedder() string {
	if v := strings.TrimSpace(os.Getenv(lynxEmbedderEnv)); v != "" {
		return v
	}
	return "mock"
}

// lynxEmbedderArgs monta --embedder sempre explícito (o padrão da CLI do Lynx é candle desde a
// 0.1.0) e --model-dir só com candle. Configuração inválida é erro antes de o Lynx rodar.
func lynxEmbedderArgs() ([]string, error) {
	embedder := lynxEmbedder()
	switch embedder {
	case "mock":
		return []string{"--embedder", embedder}, nil
	case "candle":
		dir := strings.TrimSpace(os.Getenv(lynxModelDirEnv))
		if dir == "" {
			return nil, fmt.Errorf("%s=candle exige %s (diretório local do modelo)", lynxEmbedderEnv, lynxModelDirEnv)
		}
		if st, err := os.Stat(dir); err != nil || !st.IsDir() {
			return nil, fmt.Errorf("%s não é um diretório: %s", lynxModelDirEnv, dir)
		}
		return []string{"--embedder", embedder, "--model-dir", dir}, nil
	}
	return nil, fmt.Errorf("%s deve ser mock ou candle, recebido %q", lynxEmbedderEnv, embedder)
}

// logSarifToLynx indexa o relatório da fase de correlação no store sqlite-vec do Lynx.
func logSarifToLynx(runID, dbPath, reportText string) error {
	embedderArgs, err := lynxEmbedderArgs()
	if err != nil {
		return err
	}
	bin, err := lynxBin()
	if err != nil {
		return fmt.Errorf("latent-lynx não encontrado (LYNX_BIN ou PATH): %w", err)
	}
	if err := requireExecutableFile(bin); err != nil {
		return fmt.Errorf("latent-lynx não executado: %w", err)
	}
	sum := sha256.Sum256([]byte(reportText))
	rec := lynxRecord{
		Type:          "file",
		RelPath:       "kp-striker/" + runID + "/report.md",
		Hash:          hex.EncodeToString(sum[:]),
		Excerpt:       reportText,
		ExcerptStatus: "EXCERPT_OK",
	}
	line, err := json.Marshal(rec)
	if err != nil {
		return fmt.Errorf("montar linha JSONL do Lynx: %w", err)
	}

	cmd := exec.Command(bin, append([]string{"--db", dbPath}, embedderArgs...)...) //#nosec G204,G702 -- bin from absolute LYNX_BIN or LookPath (operator-controlled), checked executable (#456), dbPath from our own fixed convention, embedder from a closed list, no shell
	cmd.Stdin = bytes.NewReader(append(line, '\n'))
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("latent-lynx falhou: %w (stderr: %s)", err, strings.TrimSpace(stderr.String()))
	}
	return nil
}

// indexReportInLynx é o passo do Lynx no fim da rodada. Best-effort declarado: o relatório já
// saiu, então a falha não muda o código de saída, mas vai ao stderr e ao resumo no stdout.
func indexReportInLynx(runID, report string, stdout, stderr io.Writer) {
	db := os.Getenv("KP_STRIKER_LYNX_DB")
	if db == "" {
		db = filepath.Join(os.Getenv("HOME"), ".local", "share", "kp-striker", "lynx.db")
	}
	_ = os.MkdirAll(filepath.Dir(db), 0o700) //#nosec G703 -- db from KP_STRIKER_LYNX_DB env (operator-controlled) or our own fixed default under $HOME
	if err := logSarifToLynx(runID, db, report); err != nil {
		fmt.Fprintf(stderr, "kp-striker: AVISO — lynx: relatório não indexado: %v\n", err)
		fmt.Fprintf(stdout, "[lynx] NÃO INDEXADO (best-effort, não muda o código de saída): %v\n", err)
		return
	}
	embedder := lynxEmbedder()
	note := ""
	if embedder == "mock" {
		note = "; não é semântico"
		fmt.Fprintf(stderr, "kp-striker: AVISO — lynx: embedder=mock não é semântico; para busca semântica use %s=candle e %s\n", lynxEmbedderEnv, lynxModelDirEnv)
	}
	fmt.Fprintf(stdout, "[lynx] relatório indexado em %s (embedder=%s%s)\n", db, embedder, note)
}
