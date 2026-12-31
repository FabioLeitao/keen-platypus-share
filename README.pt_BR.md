# Keen Platypus — sidecar DevSecOps

**English:** [README.md](README.md)

> **Nome TRAVADO (2026-09-08).** Repositório: `DataBoar/keen-platypus`.

Sidecar do ecossistema Data Boar: modelo **local ou hospedado**, via **BYO-LLM do harness**
([`zero`](https://github.com/gitlawb/zero) recomendado hoje) — **sem lock-in de vendor**. Terceira
“amiga” da família — depois da amiga do DPO e da amiga do SRE ([[carrion-crow]]) — a **amiga do
DevSecOps**: recon autorizado, review de PR, correlação de pentest fase 1 (`kp-striker`), saída por audiência
(dev, PMO, CISO).

Docs humanos seguem **[ADR-0011](docs/adr/ADR-0011-documentation-policy-bilingual.md)** (Proposed):
inglês canônico mais espelhos `*.pt_BR.md` onde existir par. Arquivos de runtime para agentes
(`AGENTS.md`, `skills/*/SKILL.md`) permanecem somente em inglês conforme
[ADR-0007](docs/adr/ADR-0007-runtime-docs-english-only.md).

## Escopo da v0.1

> **DevSecOps sidecar, BYO-LLM / harness-agnóstico**

A versão 0.10.1 cobre dois trabalhos: **recon** de um alvo autorizado e **code review**. O deep-test é
opt-in, com um Strix que você mesmo instala (`kp-deep-test`). O KP não traz modelo, harness nem
scanner externo: você escolhe e instala.

- **Roda em:** Linux x86_64 com glibc 2.34 ou mais nova, ou FreeBSD 15 amd64; Python 3.9 ou mais novo.
  Windows só via WSL2.
- **Instalação:** PyPI, deb, rpm, Arch, Void glibc ou pkg do FreeBSD. Passos por canal
  em [SETUP.pt_BR.md](SETUP.pt_BR.md#instalar-o-keen-platypus-0101).
- **Fora da 0.10.1:** pacotes para Windows nativo, macOS, Alpine e Void musl, e o `kp-striker` como
  comando instalado. A tabela de missões abaixo descreve o código-fonte, que é mais amplo que o pacote.
- **Não é:** substituto de pentest ou revisor humano, nem permissão para escanear um alvo.

O que faz, o roadmap e os limites: [CHANGELOG.pt_BR.md](CHANGELOG.pt_BR.md).

## Identidade e origem

> *“Nosso primeiro passo pro nosso próprio strix+metatron+greptile (sidecar plugin do databoar,
> com LLM também…)”* — operador, 2026-09-03. Detalhe completo:
> `devsecops-amiga-local-reviewer-NEW-bestial-idea_2026-09-03.pt_BR.md`.

## Arquitetura — missões por cor, harness sobre ACP

Heurística de 4 critérios (Herding Vicuna — `herding-vicuna-SOUL-and-doctrine.pt_BR.md`): as
missões compartilham o mesmo pipeline de saída (achado → correlação → validação → relatório GRC),
roteadas via 🐫 **Herding Vicuna** (broker SEED, subordinado ao Maestro). A tabela abaixo é a
fonte única; o resto da documentação aponta para ela.

| Missão                                | Entrada típica                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               | Status                                                                                                                                                                  |
| ---                                   | ---                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          | ---                                                                                                                                                                     |
| **blue-team** (recon + varredura de vulnerabilidade) | Inspirado no Metatron e em ferramentas semelhantes — Skill [`security-recon`](skills/security-recon/SKILL.md); [`kp-health`](bin/kp-health) `--target` (gate do Estágio 0); [`kp-recon`](bin/kp-recon) … [`kp-vuln-scan`](bin/kp-vuln-scan); [`kp-cve-lookup`](bin/kp-cve-lookup); TUI estágios 1–6 | **em uso.** Estágios mecânicos + correlação LLM |
| **blue-team** (código e supply chain) | [`kp-code-security`](bin/kp-code-security) (gitleaks, semgrep, osv-scanner, grype, bandit, shellcheck, zizmor, ruff — a config é lida da base confiável), [`kp-config-guard`](bin/kp-config-guard), [`kp-template-scan`](bin/kp-template-scan), [`kp-license-check`](bin/kp-license-check) | **em uso**; trivy/hadolint/kics na keen-platypus#420 (dev repo issues #420) |
| **orange-team** (code review) | Inspirado no Greptile e em ferramentas semelhantes — Determinístico [`kp-code-review`](bin/kp-code-review); **tier-0 CLJ** [`kp-review-clj-tier0`](bin/kp-review-clj-tier0) antes de escalar ao harness; matriz phased [`kp-review-phased`](bin/kp-review-phased), [`kp-issue-triage`](bin/kp-issue-triage), [`kp-validate-phased`](bin/kp-validate-phased); skill [`code-review`](skills/code-review/SKILL.md); **Estágio 4.5** ([ADR-0006](docs/adr/ADR-0006-validation-agent-stage-4-5.md): Layer C `go/kp-layer-c`, Layer A `fpc/kp-layer-a`, `bin/kp-stage45`) | **em uso.** Tier-0 pode fechar com zero chamadas LLM; caminhos LLM usam só harness/ACP ([ADR-0012](docs/adr/ADR-0012-model-access-harness-acp.md) Accepted) — sem ladder HTTP em Go |
| **red-team** (pentest) | Inspirado no Strix e em ferramentas semelhantes — Estágio 5: [`kp-striker`](go/kp-striker) — fase 1 nativa (recon e correlação em um alvo autorizado). Sem Strix, Docker ou Caido | **só fase 1.** Confirmação de ataque ao vivo, passagem CLJ entre estágios e comparação de duas famílias de modelo seguem abertas |
| **white-team** (governança e GRC) | Consentimento e autorização (`--confirm-escalate`, consentimento de egress), recibos ([`kp-receipt-validate`](bin/kp-receipt-validate)), redação ([`kp-redact`](bin/kp-redact)), exportações por audiência ([`kp-publish`](bin/kp-publish), [`kp-recon-export-audience`](bin/kp-recon-export-audience)); SARIF → Lynx → Tortoise → relatório GRC via **scribe-panda** (`docs/plans/PLAN_KP_SHARED_FINDINGS_SARIF_GRC.md`) | recibos/consentimento/redação **em uso**; SARIF → GRC via scribe-panda **planejado** |
| **purple-team** (loop red ↔ blue) | Achados red do `kp-striker` reexecutados contra o que o caminho blue observou e reportou, para mostrar quais ataques o lado blue pegaria e quais não | **Parcial:** blue → red em uso (`kp-striker --sast`/`--dast`); red → blue não construído (keen-platypus#423 (dev repo issues #423), apoia-se na keen-platypus#321 (dev repo issues #321) e na keen-platypus#320 (dev repo issues #320)) |

Cores: [docs/SOUL.md](docs/SOUL.md) (§ "O pipeline") e [ADR-0009](docs/adr/ADR-0009-mission-color-taxonomy.md).

**Harness:** [`zero`](https://github.com/gitlawb/zero) é a **recomendação atual** (evidência e testes
reais), mas o KP **não trava** nele — qualquer runner que cumpra o contrato de sessão/modelo/capacidades
funciona (`KP_HARNESS_CMD`, `fpc/common/kpharnessinvoke.pas`). **Chamadas LLM** em review phased,
triagem, validação e juízes do TUI passam por esse harness, de preferência sobre **ACP** (`go/kp-acp/`,
`KP_HARNESS_TRANSPORT=acp|exec`, `KP_HARNESS_ACP_*`) — não HTTP ad hoc a endpoints de modelo; a ladder
HTTP antiga em `go/kpreview/` foi removida. Ver [ADR-0004](docs/adr/ADR-0004-mission-domain-and-substrate.md)
e [ADR-0012](docs/adr/ADR-0012-model-access-harness-acp.md).

PentestGPT / PentAGI permanecem **fora** destas missões (pesquisa issue #2); nenhum é default.

**Decisões de arquitetura:** índice completo [`docs/adr/README.md`](docs/adr/README.md) (ADR-0000 a
ADR-0016 neste branch; 0016 Proposed até aceite do operador).

## Entrada principal — TUI

Interface principal hoje: **`kp-tui`** (Go + Bubble Tea, `tui/`): missão (`security-recon` /
`code-review`), stages 1–6. O Estágio 5 documentado é o `kp-striker` (fase 1). Fluxo, flags e CLI:
[`docs/USAGE.md`](docs/USAGE.md).

Instalação por pacote: [SETUP.pt_BR.md](SETUP.pt_BR.md#instalar-o-keen-platypus-0101). A partir do código: **`pipx install ./pywrap`** (console scripts) ou checkout + shims Python em `bin/kp-*` — ver
[`docs/deploy/DEPLOY.md`](docs/deploy/DEPLOY.md) e USAGE §1.

## Camadas opcionais (Stage 5 / consentimento)

- **`kp-sage-triage`**, **`kp-lynx-query`** — triagem / retrieval opcionais no Stage 5 (fallback embarcado

  quando indisponíveis). Pipe Quati → redact → Lynx → KP: [`docs/PIPE.md`](docs/PIPE.md) ·
  [PIPE.pt_BR.md](docs/PIPE.pt_BR.md).

- **Cliente ACP** (`tui/`, issue #164) — consentimento humano para elevação de permissão (rede/exec) quando

  o harness precisar; infra genérica, não amarrada a um stage fixo.

- **`kp-license-check`** — verifica JWTs de licença/grant Data Boar (`go/kp-license-check/`); pre-flight

  tier-0 Remora chama `-require-grant keen-platypus` antes do CLJ
  (`docs/plans/PLAN_KP_LICENSE_CHECK.md`; índice de planos:
  [docs/README.pt_BR.md](docs/README.pt_BR.md#planos-e-pmo-somente-em-inglês)).

## O que já existe (mapa rápido)

Wrappers determinísticos e export (`kp-recon-export`, `kp-recon-export-audience`, `kp-cve-lookup`,
`kp-redact`, `kp-code-review`, `kp-code-review-pr-comment`, recon passivo, notificações, checagem de
licença, ferramentas phased, etc.), skills em `skills/`, testes herméticos em `tests/`. **Orquestração:**
cada entrada `bin/kp-*` é um **shim Python** para binários nativos Go/Rust/FPC
([ADR-0008](docs/adr/ADR-0008-polyglot-orchestration-rust-opt-in.md),
`docs/plans/PLAN_KP_MULTILANG_REWRITE.md`) — rewrite **em progresso**, não
100% concluído.

**Substrato vs saúde do alvo:** `kp-health` sem alvo verifica **sua** máquina (harness, skills, substrato
Ollama); `kp-health --target <host>` é o gate barato antes do recon pesado (Stage 0 da skill).

**CI / segurança:** workflow [`security.yml`](.github/workflows/security.yml) (shellcheck, semgrep, zizmor,
gitleaks, osv-scanner, bats, …) — espelho local: `./scripts/check-all.sh` (inclui a guarda de colisão de nomes por caixa).

## Mapa de documentação

Detalhe nos guias linkados — não repetido aqui. Índice: **[`docs/README.md`](docs/README.md)** ·
**[`docs/README.pt_BR.md`](docs/README.pt_BR.md)**.

| Tema                    | Inglês                                             | Português (pt-BR)                                              |
| ---                     | ---                                                | ---                                                            |
| Índice de documentação  | [docs/README.md](docs/README.md)                   | [docs/README.pt_BR.md](docs/README.pt_BR.md)                   |
| CLI, TUI, stages        | [docs/USAGE.md](docs/USAGE.md)                     | [docs/USAGE.pt_BR.md](docs/USAGE.pt_BR.md)                     |
| Pipe Quati → Lynx → KP  | [docs/PIPE.md](docs/PIPE.md)                       | [docs/PIPE.pt_BR.md](docs/PIPE.pt_BR.md)                       |
| Types e labels de issue | [docs/ISSUE_TAXONOMY.md](docs/ISSUE_TAXONOMY.md)   | [docs/ISSUE_TAXONOMY.pt_BR.md](docs/ISSUE_TAXONOMY.pt_BR.md)   |
| Assurance / mapa OWASP  | [docs/ASSURANCE_CASE.md](docs/ASSURANCE_CASE.md)   | *par pendente*                                                 |
| Toolchain e layout      | [docs/TECH_GUIDE.md](docs/TECH_GUIDE.md)           | [docs/TECH_GUIDE.pt_BR.md](docs/TECH_GUIDE.pt_BR.md)           |
| Troubleshooting         | [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) | [docs/TROUBLESHOOTING.pt_BR.md](docs/TROUBLESHOOTING.pt_BR.md) |
| Deploy / pipx           | [docs/deploy/DEPLOY.md](docs/deploy/DEPLOY.md)     | *par pendente*                                                 |
| Missão copy-paste       | [QUICKSTART.md](QUICKSTART.md)                     | *par pendente*                                                 |
| Setup humano            | [SETUP.md](SETUP.md)                               | *par pendente*                                                 |

Runtime para agentes (`AGENTS.md`, `skills/*/SKILL.md`) permanece **somente em inglês**
([ADR-0007](docs/adr/ADR-0007-runtime-docs-english-only.md)).

## O que falta pra v1

1. **Comentários genéricos cross-plataforma** — review GitHub coberto (#6); faltam adaptadores glab/Bitbucket equivalentes.
1. **Contrato de publicação e integração** — envelope SARIF (`data-boar-sdk`), saídas por audiência, gates humanos;

   plano: `docs/plans/PLAN_KEEN_PLATYPUS_ROADMAP.md` (ver [Planos e PMO](docs/README.pt_BR.md#planos-e-pmo-somente-em-inglês)).

## Licença e posição no ecossistema

O Keen Platypus é **software proprietário**: uso só para avaliação, todos os direitos reservados. Leia
a [LICENSE](LICENSE). É um sidecar via `data-boar-sdk`, com a mesma Golden Key Ed25519 do operador.
Contratos de publicação e assinatura devem continuar explícitos e auditáveis; nenhum modo de
pentest ou gate de merge é implícito.

---
Liga: [[project_local_llm_bestiais_plan]] · [[DOCTRINE_bestiary-as-unix-pipeline]] ·
[[herding-vicuna-SOUL-and-doctrine.pt_BR]] · [[carrion-crow-SOUL-and-roadmap.pt_BR]] ·
[[project_zero_agent_harness_sandbox_degraded]].
