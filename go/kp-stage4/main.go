// kp-stage4 correlates Stage 1–3 text into kp-finding.v1 records.
// It copies CVE ids that are already in the lookup file. It does not
// decide exploitability. Stage 5 starts only when the operator passes
// --confirm-escalate.
package main

import (
	"encoding/json"
	"fmt"
	"github.com/DataBoar/keen-platypus/go/kpbuildstamp"
	"os"
	"path/filepath"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpfinding"
)

func main() {
	kpbuildstamp.ExitIfRequested(os.Args[1:])
	os.Exit(run(os.Args[1:]))
}

func run(args []string) int {
	opt, err := parseArgs(args)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 2
	}
	if opt.help {
		fmt.Fprint(os.Stderr, usageText)
		return 0
	}
	cveText, err := os.ReadFile(opt.cvePath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "kp-stage4: %v\n", err)
		return 2
	}
	var reconText, vulnText string
	for _, item := range []struct {
		path string
		dst  *string
	}{
		{opt.reconPath, &reconText},
		{opt.vulnPath, &vulnText},
	} {
		if item.path == "" {
			continue
		}
		b, err := os.ReadFile(item.path)
		if err != nil {
			fmt.Fprintf(os.Stderr, "kp-stage4: %v\n", err)
			return 2
		}
		*item.dst = string(b)
	}
	scan := reconText + "\n" + vulnText
	snap := opt.snapshot
	if snap == "" {
		snap = snapshotOf(cveText)
	}
	findings, err := correlate(string(cveText), scan, opt.evidence, snap)
	if err != nil {
		fmt.Fprintf(os.Stderr, "kp-stage4: %v\n", err)
		return 2
	}
	schema := opt.schema
	if schema == "" {
		schema, err = defaultSchemaPath()
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			return 2
		}
	}
	for _, f := range findings {
		doc, err := json.Marshal(f)
		if err != nil {
			fmt.Fprintf(os.Stderr, "kp-stage4: %v\n", err)
			return 1
		}
		if err := kpfinding.Validate(doc, schema); err != nil {
			fmt.Fprintf(os.Stderr, "kp-stage4: finding does not match kp-finding.v1: %v\n", err)
			return 1
		}
	}
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	if err := enc.Encode(findings); err != nil {
		fmt.Fprintf(os.Stderr, "kp-stage4: %v\n", err)
		return 1
	}
	return maybeEscalate(opt, findings, string(cveText), reconText, vulnText)
}

const usageText = `uso: kp-stage4 --cve FILE --evidence RELATIVE_PATH [--recon FILE] [--vuln FILE] [--snapshot-sha HEX]
                 [--confirm-escalate --target HOST]

Emite um array JSON de kp-finding.v1. Cada CVE id já presente no arquivo --cve vira
um achado inconclusive. Um id que também aparece em --recon ou --vuln fica marcado
como presente no scan. Nenhum id é inventado. Exploitability não é decidida.

Stage 5 não roda sozinho. Com um id presente no lookup e no scan, o stderr só avisa.
--confirm-escalate --target HOST é a confirmação do operador: aí o binário grava o
contexto acumulado e executa kp-striker HOST --dast ARQUIVO (KP_STRIKER_BIN troca o
binário). Confirmar sem esse id sai 2 e não executa.

--evidence é o location.path do schema (relativo, sem ..). --snapshot-sha default
é o sha256 do arquivo --cve. --schema FILE troca o schema. Sem ele, o arquivo é
schemas/kp-finding.v1.schema.json sob KP_ROOT ou, se KP_ROOT estiver vazio,
subindo a partir do diretório do binário até achar esse arquivo.
`

// defaultSchemaPath is the kp-finding schema for a run that omitted --schema.
// KP_ROOT wins. Otherwise the search starts at the binary and climbs, the
// same way ResolveRepoRoot climbs toward a skills directory. The process
// working directory is not a candidate.
func defaultSchemaPath() (string, error) {
	rel := filepath.Join("schemas", "kp-finding.v1.schema.json")
	if root := strings.TrimSpace(os.Getenv("KP_ROOT")); root != "" {
		return filepath.Join(root, rel), nil
	}
	exe, err := os.Executable()
	if err != nil {
		return "", fmt.Errorf("kp-stage4: schema padrão: %w", err)
	}
	if resolved, err := filepath.EvalSymlinks(exe); err == nil {
		exe = resolved
	}
	dir := filepath.Dir(exe)
	for {
		cand := filepath.Join(dir, rel)
		st, err := os.Stat(cand)
		if err == nil && !st.IsDir() {
			return cand, nil
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			break
		}
		dir = parent
	}
	return "", fmt.Errorf("kp-stage4: schema padrão não encontrado (defina KP_ROOT ou --schema)")
}

type options struct {
	help      bool
	confirm   bool
	target    string
	cvePath   string
	reconPath string
	vulnPath  string
	evidence  string
	snapshot  string
	schema    string
}

func parseArgs(args []string) (options, error) {
	var opt options
	for i := 0; i < len(args); i++ {
		need := func(name string) (string, error) {
			if i+1 >= len(args) {
				return "", fmt.Errorf("kp-stage4: %s exige um valor", name)
			}
			i++
			return args[i], nil
		}
		switch args[i] {
		case "-h", "--help":
			opt.help = true
			return opt, nil
		case "--cve":
			v, err := need("--cve")
			if err != nil {
				return opt, err
			}
			opt.cvePath = v
		case "--recon":
			v, err := need("--recon")
			if err != nil {
				return opt, err
			}
			opt.reconPath = v
		case "--vuln":
			v, err := need("--vuln")
			if err != nil {
				return opt, err
			}
			opt.vulnPath = v
		case "--evidence":
			v, err := need("--evidence")
			if err != nil {
				return opt, err
			}
			opt.evidence = v
		case "--snapshot-sha":
			v, err := need("--snapshot-sha")
			if err != nil {
				return opt, err
			}
			opt.snapshot = v
		case "--schema":
			v, err := need("--schema")
			if err != nil {
				return opt, err
			}
			opt.schema = v
		case "--confirm-escalate":
			opt.confirm = true
		case "--target":
			v, err := need("--target")
			if err != nil {
				return opt, err
			}
			opt.target = v
		default:
			return opt, fmt.Errorf("kp-stage4: opção desconhecida: %s", args[i])
		}
	}
	if opt.cvePath == "" || opt.evidence == "" {
		return opt, fmt.Errorf("kp-stage4: --cve e --evidence são obrigatórios")
	}
	return opt, nil
}
