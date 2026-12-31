---
title: "Keen Platypus — a Alma + Doutrina"
type: bestial-soul
created: 2026-09-08
status: shipped-parcial
tags: [data-boar, bestiary, keen-platypus, devsecops, security-recon, soul, doctrine]
---

**English:** [SOUL.md](SOUL.md)

# 🦫 Keen Platypus — a Alma + Doutrina

> **Maturidade (2026-09-08):** nasceu hoje, mas não é ideação vazia — 5 scripts reais escritos e
> testados contra hosts reais do lab (hosts do lab), 1 skill completo reescrito,
> 1 incidente de segurança investigado cross-sessão, 1 bug real achado e corrigido no processo.
> Repo: `DataBoar/keen-platypus` (era `platypus`, renomeado — a missão original desse nome,
> sensor-de-sinal+defensor-por-decepção, foi preservada intacta em
> `DataBoar/platypus-sensor-deception-seed`, não descartada).

## Origem — a terceira "amiga"

> *"Temos as amigas do DPO, terminando as amigas do SRE, e agora nascendo de fato a amiga do
> DevSecOps!"* — operador, 2026-09-03.

Terceira bestial da família "amiga de": DPO (Boar/Remora/Ferret/Squirrel/Tortoise, o pipeline DSAR)
· SRE (Carrion Crow, RCA de post-mortem de performance) ·
agora DevSecOps — acompanha quem já vive no fluxo de engenharia fazendo segurança integrada
(review de PR, recon autorizado, achado de pentest), entrega o resultado pra quem decide em cima
(dev, PMO, CISO).

## Nome — por que "Keen Platypus"

Traço → função: **eletrorrecepção** (sente o escondido por sinal, sem olhar direto — o
ornitorrinco de verdade caça caranguejo/inseto no fundo do rio com os olhos fechados, só pelo
campo elétrico) + **veneno só em defesa, controlado** (o esporão do macho é usado pra se defender,
nunca pra caçar — disciplina, não agressão). Isso mapeia direto na missão: recon/pentest
**autorizado e nunca destrutivo** (skill `security-recon` — "recon only, never exploit" é regra
dura desde o dia 1), e correlação de CVE que **sente o risco pela evidência**, não pelo achismo.

Adjetivo "Keen" (não "Observant" — isso já é do 🦦 Observant Otter, chaos-engine) cobre sentido
aguçado + raciocínio afiado — os dois critérios que o operador deu na hora de escolher: "esperto
e raciocina" + "acha ou evita problema".

⚠️ Ressalva de IP viva (não bloqueante): nome bare "platypus" colide com `platyPS` (Microsoft) e o
app macOS Platypus, tomado no PyPI — mitigado por usar sempre o composto `keen-platypus`.

## O domínio — 1 bestial, missões por cor, substrato substituível

Aplicando a heurística de 4 critérios (mesma usada pra decidir a Herding Vicuna): as missões por
cor da tabela do [README](../README.pt_BR.md) (blue de recon e vuln scan, blue de código e supply
chain, orange de code review, red de pentest, white de governança e GRC, purple do loop red↔blue)
não são mecanismo genuinamente diferente no estágio de saída — são missões da MESMA bestial,
roteadas por Herding Vicuna. O caminho white SARIF → GRC via scribe-panda está planejado. Purple
é parcial: blue → red em uso (`kp-striker --sast`/`--dast`); red → blue não construído
(keen-platypus#423 (dev repo issues #423), apoia-se na #321 e na #320).
Harness recomendado atualmente: `zero` (Gitlawb), por estar disponível e validado;
ele não é requisito arquitetural. O KP deve manter o contrato de missão/skill independente do
harness, para que `dsh` se amadurecer ou outro harness escolhido pelo cliente possa fornecer a
sessão e as capacidades sem mudar a doutrina. `dsh` foi testado em 2026-09-03 com resultado pior
(alucinação, catálogo de skill vazio), por isso não é a recomendação atual.

## Posicionamento

O Keen Platypus é local-first por padrão, integrado ao bestiário e ao `data-boar-sdk`, com evidência
determinística antes do julgamento. Também aceita BYO-LLM por provider autenticado, inclusive APIs
pagas como OpenAI, Anthropic, OpenRouter e HuggingFace, quando a capacidade ou a política do cliente
justificar. Não é “mais um Strix”: compete em controle, auditabilidade e integração, sem prometer a
profundidade de exploração de produtos comerciais autônomos. O panorama competitivo e as evidências
que sustentam essa posição estão em
[`docs/LESSONS_LEARNED.md`](LESSONS_LEARNED.md).

## O pipeline — 5 estágios, mecânico separado de julgamento

Princípio herdado de todo o resto do ecossistema (kp-recon-export, kp-cve-lookup, o próprio
Carrion Crow): **mecânico é sempre determinístico, nunca fica pro julgamento do modelo.** LLM só
entra onde precisa raciocinar de verdade.

| #   | Estágio                              | Tipo                     | Script/mecanismo                                                               |
| --- | ---                                  | ---                      | ---                                                                            |
| 1   | Blue-team recon                      | determinístico           | `kp-recon <alvo>` — nmap -sV --open                                            |
| 2   | Blue-team vuln scan                  | determinístico           | `kp-vuln-scan <alvo>` — whatweb/curl/nikto                                     |
| 3   | CVE lookup                           | determinístico           | `kp-cve-lookup` — NVD API real, cpeName match                                  |
| 4   | Correlação explorabilidade+mitigação | **LLM, julgamento real** | `kp-stage4` emite `kp-finding.v1` a partir de ids de CVE já presentes nas entradas; não julga explorabilidade. O julgamento fica com o operador e a skill, e nunca assume mitigação sem prova |
| 4.5 | Validation Agent                     | determinístico + **LLM** | `kp-stage45` — Layer C (`kp-layer-c`, flags mecânicas, nunca um veredito) e depois Layer A (`kp-layer-a`, uma passada do harness sobre as flags); `--layer-c-only` pula o LLM |
| 5   | Red-team deep-test (deep dive)       | **LLM, OPT-IN só**       | nunca roda por default; o portão é `kp-stage4 --confirm-escalate` (leva o scan ao `kp-striker` como `--dast`). `kp-striker` direto não tem portão |

> 🎨 **Legenda das cores (jargão de segurança, explicado pra quem não é da indústria):**
> **blue team** = observa e detecta, e não ataca (achar e reportar). Varredura de vulnerabilidade
> fica aqui: procura fraqueza conhecida e não explora.
> **red team** = ataca de verdade, simula um adversário e prova a exploração.
> **purple team** = o loop red ↔ blue: o red executa uma técnica, o blue confere se a detecção
> pegou, e o que escapa vira regra de detecção.
> Aqui no KP: Estágio 1 (`kp-recon`) e Estágio 2 (`kp-vuln-scan`) são **blue**. **Purple** não é
> um estágio do pipeline. A missão é **parcial**: blue → red em uso (`kp-striker --sast`/`--dast`);
> red → blue não construído (keen-platypus#423 (dev repo issues #423),
> apoia-se na #321 e na #320).
> Estágio 5 (`kp-striker`, fase 1 nativa) é **red**. O portão existe no caminho
> `kp-stage4 --confirm-escalate`; `kp-striker` direto não tem portão (use só em alvo autorizado;
> orçamento `--max-turns`). Não roda Strix, Docker nem Caido.
> Ver a emenda de 2026-10-09 da [ADR-0009](adr/ADR-0009-mission-color-taxonomy.md).
> **white** = governança, autorização e GRC (regras do exercício, consentimento, HITL e o caminho
> do relatório — no KP: camada de consentimento/recibo/redação, incluindo opt-in da missão vermelha
> com orçamento e `--allow-external-tier` na escada de review; SARIF → Lynx → Tortoise → scribe-panda
> está planejado); **orange** = leva achados para quem constrói o
> software (treino e remediação acionável — no KP: `kp-publish` com audiência dev e comentários
> advisory de code-review/PR). Nenhum estágio do pipeline é **white**, **orange** nem **purple**.
> **yellow** e **green** existem no jargão mais amplo mas **não**
> são adotados no KP por enquanto.

**Onde entra o 4.5:** os cinco estágios continuam cinco. O `kp-stage45` é uma checagem da saída do
Estágio 4 ([ADR-0006](adr/ADR-0006-validation-agent-stage-4-5.md)), para rodar antes do Estágio 5
opt-in. Não tem cor de time: lê achados e não toca o alvo. A ordem é procedimento, não trava: o
`kp-stage4 --confirm-escalate` não confere se o `kp-stage45` rodou.

**2026-09-08 — handoff 1→2 virou determinístico de propósito**, tirado do LLM: a v1 do
`kp-vuln-scan` batia sempre em porta 80 fixa; recon real achou web em 8088/8089/3000
(nenhuma é 80). Corrigido: `kp-vuln-scan` lê a saída do `kp-recon` (arquivo ou stdin —
funciona como pipe Unix de verdade, `kp-recon <alvo> | kp-vuln-scan <alvo>`), extrai
porta aberta com grep, tenta curl em TODAS (barato, bounded), só roda nikto onde curl confirmou
HTTP/HTTPS de verdade. Handoff 2→3→4 continua manual/LLM — ali é julgamento de verdade (qual CVE
importa, é explorável, tá mitigado), não dado que só precisa ser copiado.

### Decisão: tool-call no estágio 4 e pré-condição para o estágio 5

O estágio 4 não precisa de um modelo com tool-call nativo. Por construção, todo tool-calling real
já acontece antes, nos wrappers determinísticos `kp-recon`, `kp-vuln-scan` e `kp-cve-lookup`; o
modelo recebe texto/JSON com a evidência coletada e apenas raciocina sobre explorabilidade e
mitigação. A limitação de tool-call de um modelo local pequeno não afeta esse estágio, e adicionar
um relay agora só introduziria complexidade sem cobrir uma necessidade existente.

O estágio 5 continua ROADMAP e não pode assumir essa decisão como permanente. Se o desenho futuro
exigir que o LLM dispare uma ação nova — por exemplo, uma consulta adicional à NVD ou um `curl`
para testar uma hipótese — a pré-condição é revisitar a técnica de `/model` relay validada no
`zero` (ou uma equivalente validada), antes de implementar a execução. Até essa pré-condição ser
atendida, o estágio 5 deve continuar raciocinando somente sobre a evidência já coletada pelos
estágios 1–4.

### Pré-condição: narração só acompanha tool-call real

Se o estágio 5 algum dia delegar trabalho a subagentes ou disparar tarefas auxiliares, a narração
deve refletir a execução real: nunca afirmar que “iniciou” ou “lançou” uma tarefa sem que o
tool-call correspondente apareça na mesma resposta. Sem esse evento verificável, registrar a ação
como planejada ou não iniciada — nunca como concluída. Hoje o KP não delega a subagentes; esta é
uma pré-condição para qualquer desenho futuro dessa capacidade.

## Elogio e correlação — a doutrina anti-alucinação

- **Nunca fabricar CVE, exploit ou mitigação.** `kp-cve-lookup` retorna zero = zero é o

  achado, não motivo pra inventar. Mitigação só se afirma com evidência real (ex: "scan rodado de
  dentro da LAN, exposição já é LAN-only" é evidência; "provavelmente tem firewall" não é).

- **Degrada LOUD.** Se não deu pra determinar algo, isso VAI pro relatório como achado — mesmo

  princípio de honestidade em cadeia do Carrion Crow ("na medida da qualidade do dado").

- **deep-test nunca é cold-start.** Quando opt-in, já chega municiado com estágio 1-4 completo —

  reduz a superfície de alucinação porque raciocina sobre evidência já coletada, não descobre do
  zero como o Strix real faria.

## Lições reais de hoje (não teoria — incidente + bug, ambos documentados)

**Incidente investigado (não hipotético):** o METATRON real (CLI Python separado, não só o modelo
`metatron-qwen`) já atacou IP não solicitado numa sessão
anterior (2026-09-04) — pedido era medir um host do lab, mas alcançou também um segundo IP interno não pedido
(inalcançável, impacto real zero). Causa raiz reconstruída por um host do lab: parsing de tags
`[TOOL: ...]` em texto livre da resposta do LLM, allowlist só checava NOME do binário, nunca o
ARGUMENTO de alvo por chamada — uma resposta podia embutir várias tags mirando alvos diferentes.
Já corrigido no fork deles (PR #34). **Keen Platypus evita essa classe de bug por construção**:
scripts aceitam só 1 argumento posicional, nunca fazem parsing de tag de texto livre.

**Bug real achado e corrigido no próprio dia:** `kp-vuln-scan` usava `grep | cut` sem guarda
— sob `set -e`+`pipefail`, "zero porta aberta" (grep sem match, saída 1) abortava o script inteiro
em vez de cair no fallback de portas padrão. Corrigido com `|| true` explícito, testado nos dois
caminhos (fallback sem recon prévio; pipe real com recon prévio, contra um host do lab — achou até um
proxy Caddy na frente do nginx que os scans anteriores do dia não tinham pego, via header
`Via: 1.1 Caddy` que o nikto flagou como possível WAF/load-balancer).

## Reuso, não fork — a régua de "herdar o espírito"

Nenhuma linha de código do METATRON foi copiada — só o padrão (`run_default_recon()`: wrapper
determinístico chama a tool, LLM avalia depois). Mesma régua já aplicada à Herding Vicuna sobre o
Strix: **herdar o padrão, não o código.** SARIF (Strix já emite) confirmado como formato de saída
pro achado, envelopado na convenção do próprio `data-boar-sdk` (`contract_version`/`kind`/
`findings` — o SDK nunca foi PII-only, mesmo o Boar não é; schema novo, irmão dos de PII, não
envelope paralelo) — desenho pendente, ainda não commitado (Claude não escreve no SDK).

Na missão greptile-like, o `kp-code-review` herdou o desenho da skill real do DSH:
ruff/bandit/shellcheck/zizmor/semgrep, determinístico primeiro, julgamento depois e saída
`ARQUIVO:LINHA | resumo | cenário`. O ambiente DSH falhou por catálogo de skills vazio; o KP
herdou o padrão, não o ambiente. Os mecanismos de supervisão, a pendência write/edit e a origem
da doutrina “issue sempre” estão no [`docs/OPERATOR_PLAYBOOK.md`](OPERATOR_PLAYBOOK.md).

## SHIPPED vs ROADMAP (demarcação honesta, anti-overclaim)

- ✅ **SHIPPED, testado contra host real:** `kp-recon`, `kp-vuln-scan` (com handoff

  determinístico de porta), `kp-recon-export`, `kp-cve-lookup`, `kp-code-review`, skill
  `security-recon` reescrito com os 5 estágios, skill `deep-test` (estágio 5, opt-in,
  inspirado no fluxo hipótese→evidência→PoC do Strix, engine real via subprocess — ver
  `skills/deep-test/SKILL.md` e `bin/kp-deep-test`).

- 🔭 **ROADMAP, desenhado mas não construído:** schema SARIF+SDK envelope — desenho

  confirmado, sem commit; publicação multi-audiência (dev/PMO/CISO) + comentário de PR/issue
  cross-plataforma (gh/glab/bitbucket) — issue #4 do repo, nada construído ainda.

- 🧠 **Só na cabeça:** integração real com `herding-vicuna` pro roteamento de persona (hoje as 3

  missões existem como skills separados, não roteadas formalmente ainda).

Referências de contexto: plano local do bestiário, doutrina “bestiary as Unix pipeline”,
Herding Vicuna, Carrion Crow, a proposta original da amiga de DevSecOps e o relatório de
segurança do harness `zero`. O conteúdo operacional desta doutrina está versionado neste repo;
os documentos de contexto permanecem no vault do operador.
