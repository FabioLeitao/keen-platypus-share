# Caso de Garantia de Segurança

**English:** [ASSURANCE_CASE.md](ASSURANCE_CASE.md)

Este documento é o caso de garantia de segurança do Keen Platypus (KP). Segue o
formato de [alibaba/open-code-review `ASSURANCE_CASE.md`](https://github.com/alibaba/open-code-review/blob/main/ASSURANCE_CASE.md):
descrição do sistema, diagrama de fronteira de confiança, ameaça → fronteira →
mitigação, [Saltzer & Schroeder](https://ieeexplore.ieee.org/document/1451869)
mapeado para **esta árvore de código**, depois OWASP Top 10 / CWE/SANS Top 25 com
**Mitigado** ou **Não aplicável** e evidência em `file:line`.

É um argumento sobre **wrappers de primeira parte**, não uma alegação de que todo
scanner de terceiros (função Nuclei, nmap, Strix) seja memory-safe. Esses
binários permanecem fora do núcleo de confiança; o trabalho do KP é **restringir
como eles são invocados**.

## Modelo de Ameaças

### Descrição do Sistema

KP é um sidecar local de DevSecOps que:

1. Executa ferramentas **nativas** de recon / review / notify (Go, FPC, Rust)

   contra um **único host autorizado** ou uma árvore git local.

1. Despacha essas ferramentas por um **shim Python fino** (`pywrap`) que **não**

   deve conter lógica de missão ([ADR-0008](adr/ADR-0008-polyglot-orchestration-rust-opt-in.md)).

1. Opcionalmente correlaciona evidências com um **LLM local ou hospedado BYO**

   via o harness do operador — não uma API multi-tenant hospedada pelo KP.

1. Pode iniciar helpers **opt-in** (sidecar Signal REST, pentest Stage 5) somente

   após confirmação explícita.

### Atores

| Ator                                                      | Nível de Confiança                                                                                                                           |
| ------                                                    | -------------------                                                                                                                          |
| Operador local                                            | Confiável — invoca CLI/TUI com controle total de config e flags de consentimento                                                             |
| Árvore Git / filesystem sob review                        | Semi-confiável — diffs e `build.rs` podem ser adversariais ([#187](https://github.com/FabioLeitao/keen-platypus-share/issues/187))                    |
| Catálogo de templates YAML fixados                        | Semi-confiável até validação estrutural — tratado como **entrada executável**                                                                |
| Binários de scanner de terceiros (função Nuclei, nmap, …) | Código não confiável, **argv restrito** + pin                                                                                                |
| Rede / alvo de scan                                       | Não confiável — host único apenas; sem CIDR/lista                                                                                            |
| Provedor LLM / harness                                    | Semi-confiável — fora de processo; KP não embute API keys nos wrappers                                                                       |
| Docker Engine (helper notify-signal)                      | Semi-confiável — imagem deve ter digest fixado e ser publicada só em loopback ([#186](https://github.com/FabioLeitao/keen-platypus-share/issues/186)) |

### Fronteiras de Confiança

```
┌─────────────────────────────────────────────────────────────────┐
│  Estação de trabalho do operador (Zona Confiável)               │
│                                                                 │
│  ┌──────────┐   ┌────────────┐   ┌───────────────────────────┐  │
│  │ Git/FS   │──▶│ kp-code-   │──▶│ stdout / arquivos de      │  │
│  │ (review) │   │ review     │   │ evidência (via kp-redact  │  │
│  └──────────┘   └────────────┘   │ onde usado)               │  │
│        Trust ──▶│◀── Boundary 1                                 │
│                                                                 │
│  ┌──────────┐   ┌────────────┐   ┌──────────┐  ┌─────────────┐  │
│  │ YAML     │──▶│ kp-templat │──▶│ Nuclei   │──▶│ one host   │  │
│  │ catalog  │   │ e-scan     │   │ function │   │ (HTTP/DNS) │  │
│  └──────────┘   └────────────┘   └──────────┘  └─────────────┘  │
│        Trust ──▶│◀── Boundary 2          Trust ──▶│◀── B3       │
│                                                                 │
│  ┌──────────┐   ┌────────────┐                                  │
│  │ pywrap   │──▶│ native bin │  (no mission logic in Python)    │
│  └──────────┘   └────────────┘                                  │
│        Trust ──▶│◀── Boundary 4                                 │
│                                                                 │
│                  ┌────────────┐   ┌──────────────────────────┐  │
│                  │ kp-notify- │──▶│ signal-cli-rest-api      │  │
│                  │ signal     │   │ 127.0.0.1:8080 + digest  │  │
│                  └────────────┘   └──────────────────────────┘  │
│                        Trust ──▶│◀── Boundary 5                 │
└─────────────────────────────────┼───────────────────────────────┘
                     Trust ──────▶│◀────── Boundary 6
                                  │
                        ┌─────────┴──────────┐
                        │ Harness / LLM API  │
                        │ (operator BYO)     │
                        └────────────────────┘
```

1. **Árvore → kp-code-review**: o alvo do review pode conter `build.rs` / proc-macros

   Rust hostis. Mitigação: **não compilar o alvo**
   (`fpc/common/kpcodereview.pas:372-382`, issue #187). Semgrep ainda roda.

1. **Catálogo YAML → kp-template-scan**: templates são programas. Mitigação:

   **allowlist** estrutural de construtos (`go/kp-template-scan/template_format.go:18-48`,
   `scan.go:154-157`) — recusa `code`/`javascript`/`headless`/`exec` em vez de
   sandboxá-los (princípio Hugging Face
   [safetensors vs pickle](https://github.com/huggingface/transformers/blob/main/SECURITY.md)).
   Allowlist de tags em `argv.go:8-11` é **ortogonal**.

1. **Scanner → rede**: `ValidateSingleTarget` (`go/kpscan/target.go:21-40`);

   argv sempre `-no-interactsh` (`go/kp-template-scan/argv.go`). Zero-exfil de
   pacotes ao vivo para template-scan continua sendo uma **lacuna #183** (stub
   `tshark` em bats, não captura de campo). Este documento **não fecha #183**.

1. **Python → nativo**: `dispatch.run_binary` é `subprocess.run` de um binário

   resolvido (`pywrap/src/keen_platypus/dispatch.py:185-188`).

1. **notify-signal → publicação Docker**: bind em loopback + pin de digest

   (`rust/kp-notify-signal/src/lib.rs:14-20`, issue #186).

1. **Harness / LLM**: configurado pelo operador; KP não entrega API web pública.

### Resumo de Ameaças

| ID   | Ameaça                                                                          | Fronteira                 | Mitigação                                                                                                                                                |
| ---- | --------                                                                        | -----------               | -----------                                                                                                                                              |
| T1   | RCE via `cargo clippy` compilando um `build.rs` de terceiros                    | 1                         | Pula clippy/build no alvo do review; apenas Semgrep `p/rust`+`p/secrets`. Crates de primeira parte ainda recebem clippy em `scripts/check-all.sh` (#187) |
| T2   | Engine Nuclei YAML `code`/`javascript` como execução estilo pickle              | 2                         | Allowlist de chaves raiz + varredura de chaves proibidas; testes negativos em `scan_test.go` e `tests/bats/kp_template_scan.bats`                        |
| T3   | Raio de explosão multi-host / CIDR                                              | 3                         | `ValidateSingleTarget`; diretório de template vazio falha fechado (`scan.go:150-152`)                                                                    |
| T4   | Exfil Interactsh / OAST via argv ou escalares YAML                              | 2–3                       | `-no-interactsh` obrigatório; `domainHitsExfilNeedle` em argv e escalares YAML; tshark que morre depois de iniciar imprime `captura NAO ativa`; tshark **empírico** permanece #183 |
| T5   | Binário de scanner não assinado / flutuante                                     | 2                         | sha256 em `nuclei.lock.json` por GOOS/GOARCH (`pin.go:44-64`); skip só com `KP_TEMPLATE_SCAN_SKIP_BIN_PIN=1`, e cada skip imprime aviso em stderr |
| T6   | API REST Signal publicada em `0.0.0.0:8080` ou drift de `:latest`               | 5                         | `SIGNAL_CLI_REST_API_PUBLISH` + digest (`lib.rs:14-20`)                                                                                                  |
| T7   | Lógica de missão na camada Python (superfície de ataque por salto de linguagem) | 4                         | Apenas dispatcher fino (ADR-0008)                                                                                                                        |
| T8   | CGO Go / libc em binários de release                                            | Todo Go de primeira parte | `CGO_ENABLED=0` em `scripts/cross-compile-kp.sh:31`                                                                                                      |

## Princípios de Design Seguro

| Princípio                      | Como Aplicado                                                                                                                                                                               |
| -----------                    | ---------------                                                                                                                                                                             |
| **Menor privilégio**           | Scans de host único; sidecar Signal só em `127.0.0.1`; sem compilar com `cargo` árvores não confiáveis; builds Go com `CGO_ENABLED=0`.                                                      |
| **Padrões fail-safe**          | Tags Nuclei intrusivas exigem **duas** flags; catálogo YAML vazio recusa download; hash de lock ausente recusa scan; clippy-no-alvo está desligado.                                         |
| **Mediação completa**          | Cada arquivo de template é parseado antes do Nuclei iniciar (`validateTemplateDir`). Cada alvo de scan passa por `ValidateSingleTarget`.                                                    |
| **Economia de mecanismo**      | pywrap não reimplementa scanners. Política de template é “construtos permitidos na lista”, não sandbox YAML.                                                                                |
| **Design aberto**              | Este caso, ADRs e fontes dos wrappers estão no repositório público. Pins e allowlists são revisáveis, não secretos.                                                                         |
| **Separação de privilégio**    | Pin de binário (`nuclei.lock.json`) ≠ allowlist YAML (`template_format.go`) ≠ allowlist de tags (`argv.go`) ≠ wrap tshark opcional.                                                         |
| **Mecanismo menos comum**      | Cada wrapper é um binário nativo separado; Python só localiza e executa.                                                                                                                    |
| **Aceitabilidade psicológica** | Padrões (sem clippy-no-alvo, Signal em loopback, sem Interactsh) não exigem flags extras. Modos perigosos são opt-in **nomeados** (`--allow-intrusive-tags`, `--confirmo-tags-intrusivas`). |

## Contramedidas Contra Fraquezas Comuns

| Fraqueza                                          | Aplicabilidade                                                                                                                                                                                                                                                                         | Status                                                                       |
| ----------                                        | ----------------                                                                                                                                                                                                                                                                       | --------                                                                     |
| **A03:2021 Injection** (CWE-78)                   | Nuclei é executado com lista explícita de argv (`buildNucleiArgv`); pywrap usa `subprocess.run([binary, *args])` (`dispatch.py:188`). Wrappers de review não fazem `sh -c` no caminho do alvo. **Compilação** hostil de alvos de review é recusada (`kpcodereview.pas:372-382`, #187). | Mitigado (wrappers). Internals de scanner de terceiros estão fora de escopo. |
| **A03:2021 Injection** (CWE-94 / RCE em template) | Chaves YAML `code`/`javascript`/`headless`/`exec` rejeitadas (`template_format.go:29-48`, `forbiddenTemplateKey`). Tags customizadas `!!python` / `!!binary` rejeitadas (`forbiddenYAMLTag`, `template_format.go:50-63`).                                                              | Mitigado para catálogo fixado + `--templates`.                               |
| **A01:2021 Broken Access Control** (CWE-22)       | KP não implementa gravações em arquivo estilo OCR `WithinBase` a partir de caminhos LLM. I/O de template é `os.CreateTemp` / walk de catálogo local — sem jail de symlink declarado. Alvo de scan é hostname/IP, não API de escrita em arquivo.                                        | Não aplicável (sem escritor de filesystem dirigido por LLM nesses wrappers)  |
| **A02:2021 Cryptographic Failures**               | Pin de digest para imagem Signal (`lib.rs:14-17`); pin sha256 para Nuclei (`pin.go:31-41`). TLS para lookup NVD usa padrões Go `net/http` em `kp-cve-lookup`.                                                                                                                          | Mitigado onde KP origina TLS/pins                                            |
| **A07:2021 Auth Failures** (CWE-798)              | Sem PATs hardcoded nos wrappers; referência de imagem Signal é digest público, não credencial.                                                                                                                                                                                         | Mitigado                                                                     |
| **A05:2021 Security Misconfiguration**            | Tags padrão excluem `intrusive`/`dos` (`argv.go:8-11`). Publicação Docker é loopback (`lib.rs:20`).                                                                                                                                                                                    | Mitigado                                                                     |
| **A06:2021 Vulnerable Components**                | `scripts/check-all.sh` / `.github/workflows/security.yml` (gitleaks, osv-scanner, semgrep, zizmor). Dependabot no repositório.                                                                                                                                                         | Mitigado (processo)                                                          |
| **A08:2021 Software Integrity**                   | Pin de binário Nuclei; digest Signal; cross-compile Go `CGO_ENABLED=0`.                                                                                                                                                                                                                | Mitigado                                                                     |
| **A09:2021 Logging Failures**                     | stdout de scan canalizado por `kp-redact` no caminho template-scan (`scan.go` redact bin).                                                                                                                                                                                             | Mitigado (pipeline redact)                                                   |
| **A10:2021 SSRF**                                 | HTTP de saída de template-scan é o **alvo único escolhido pelo operador** após confirmação de porta (`kpscan/http.go:37`). Sem URL de chaves YAML `interactsh`.                                                                                                                        | Mitigado (alvo restrito). Residual: Nuclei ainda fala com esse host.         |
| **CWE-416 / CWE-787**                             | Go de primeira parte com `CGO_ENABLED=0`. Wrappers FPC/Rust são memory-managed em suas linguagens; não se alega equivalência ao GC do Go.                                                                                                                                              | Não aplicável ao Nuclei de terceiros; Mitigado para Go de primeira parte     |

## Pickle vs safetensors (templates)

A Hugging Face documenta por que **safetensors** supera “pickle em sandbox”: a
superfície de execução é removida. KP aplica a mesma ideia ao YAML Nuclei:

- **Não** tratar engines `code:` / `javascript:` como aceitáveis se

  “confiamos no catálogo do operador.”

- **Sim** parsear e **recusar** esses construtos em `validateTemplateFile`

  antes de qualquer processo de scanner iniciar.

- Allowlists de tags (`technology,ssl,dns,…`) **não** substituem essa checagem: um

  template pode carregar `code:` sob uma tag inocente.

## O que este caso não alega

- **Issue #183** zero-exfil empírico ao vivo com `tshark` em template-scan — ainda

  aberta. Bats usam stubs. Não fechar #183 a partir deste documento ou do PR de
  allowlist YAML.

- **Issue #184** mapeamento Saltzer em outros docs pode permanecer parcial; este

  arquivo é o caso dedicado para a árvore atual incluindo #186 e #187.

- Controles OCR viewer contra DNS rebinding — KP **não** tem viewer HTTP local de review.

## Verificação Automatizada

| Checagem                     | Ferramenta                                                        | Quando                    |
| ----------                   | ------------                                                      | --------                  |
| Allowlist de construtos YAML | `go test` em `go/kp-template-scan` + bats `kp_template_scan.bats` | `./scripts/check-all.sh`  |
| argv / pin Nuclei            | mesmos testes do pacote                                           | local + CI `security.yml` |
| Clippy-não-no-alvo           | `tests/bats/kp_code_review_rust.bats`                             | check-all                 |
| Bind Signal + digest         | testes unitários `rust/kp-notify-signal` (`lib.rs:145-148`)       | check-all                 |
| Segredos / deps              | gitleaks, osv-scanner, semgrep                                    | CI + check-all            |
