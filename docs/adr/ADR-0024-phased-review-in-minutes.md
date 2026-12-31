# ADR 0024 — Phased review in minutes: deterministic first, set scanners once, bounded parallelism, hunks and batches

- **Status:** Proposed
- **Date (UTC):** 2026-12-02
- **Authors:** arquiteto-senior (Claude Code, keen-platypus)
- **Deciders:** operador

## Status history

- **2026-11-25:** Proposed in the design of task 5.36 (comment on
  #515 (dev repo issues #515)), items 1 to 5. Slices 1 and 2 (item 1, stage 1 in
  parallel, LLM budget from the end of stage 1) shipped in PR #517 (`e30cac3a`).
- **2026-12-02:** Items 6 to 9 added (`docs/desenho/5.36.md`, Part II), after the measurement of 2026-12-01.
- **2026-12-03:** Items 10 to 17 from `docs/desenho/5.45.md` (#533); item 12 states the `status` rule for an omitted file; the per-call ceiling default is 100 % by the operator's decision (ADR-0021, 2026-12-03).

## Context

A PR review took more than 60 minutes (PR #508). After #517, a cyber review via the cano (`--pr`, deadline 300 s)
still ends `inconclusive · budget_exhausted`.

Measured on 2026-12-01, `docs/desenho/5.36.md`, Part II:
- **Stage 1 in `--base`:** 226 s of the 240 s budget, because it runs serially and its budget counts from the
  start of the run.
- **Stage 1 in `--pr`:** about 55 s, in parallel and outside the LLM budget. The budget runs out inside the
  serial LLM questions, at 61 to 97 s per call on the free tier.
- **Cost per file:** about 8 s, almost all of it fixed per-process cost repeated for every file:
  - semgrep: about 4.8 s per process, which is loading `p/default`, not downloading it;
  - trusted gitleaks: one bare clone of the whole repository and a full-history `gitleaks git .` for every
    file, with an identical result each time.
- **One semgrep process over 26 files:** 3.6 s, with the same finding as the 26 single-file runs.

## Decision

1. Stage 1 is a result of its own: printed to stdout and written to a provisional report before stage 2.
2. `--pr` has a default deadline of 300 s (amends ADR-0021 item 2). It is not wired in production yet. The cano
   passes the deadline explicitly.
3. LLM calls run through one coordinator and N channels (processes), with no threads, and results are applied in
   a deterministic order.
4. The matrix rows gain `tools`, `batch` and `on_unverifiable`. `pr.json` sends only hunks, and the whole file
   only on demand.
5. The defaults S14 to S19 wait for the operator.
6. **Set scanners once.** In stage 1, semgrep (one process per rule-pack group: rust, python, default, always with
   `p/secrets`) and gitleaks run once over the whole file set, through `kp-code-review --set <NUL-separated list>`.
   - The per-file linters stay in the stage-1 pool. Their children run with
     `KP_CODE_REVIEW_SET_SCANNERS=deferred`.
   - The scanner logic stays in `kp-code-review` (new unit `kpcodereviewset`), not duplicated in the phased
     review.
   - A failure of the set job is a `stage1_failed` refusal, like the failure of a file.
7. **Equivalence with the serial run is defined on `signals[]`** (as a set, ordered by file and line), not on the
   stage-1 text. A gitleaks finding appears once, not once per file.
8. **Every entry point that runs stage 1 (`--pr` and `--base`) uses the same routine.** In both, the LLM budget
   starts at the end of stage 1, and a run with stage 1 complete and the LLM partial ends `partial` with exit 0.
9. **The report separates the two clocks.** `budget` gains `stage1_s` and `llm_elapsed_s` (additive, optional).

10. **A parte do LLM do `--pr` roda numa pool de P canais exec** (`KP_REVIEW_PHASED_PARALLEL`; o padrão S22 vale no `--pr`, e 1 nos outros modos). Um coordenador único, sem threads, decide todo o estado: tier, disjuntor, orçamento, teto da 5.44, consentimento e log. Os canais só executam a chamada. O coordenador e o `RunLadder` usam a mesma máquina de passos (`LadderNext`/`LadderApply`). P = 1 é o caminho de hoje, byte a byte.
11. **Na pool, toda chamada abre sessão nova e vai pelo exec,** qualquer que seja o `KP_HARNESS_TRANSPORT`: o `kp-acp` é serial e tem um agente por perfil. O `ZERO_PROVIDER` vai no ambiente de cada filho, nunca no do processo.
12. **O `candidates` pergunta por lote** (`batch {max_bytes, max_files}` na matriz), na ordem do diff, e cada arquivo do lote precisa de resposta própria: um `CLAIM` com o caminho ou um `NO_CLAIMS|<arquivo>`. O arquivo omitido fica sem resposta (`format_error`) e nunca conta como revisado sem defeito, e a rodada com um arquivo do Estágio 2 sem resposta nunca sai `status: ok` (sai `partial`), mesmo quando a chamada do lote respondeu (revisão de 03/dez). Um lote que falha deixa todos os seus arquivos sem resposta.
13. **O risco de injeção entre os arquivos de um lote é aceito,** com o limite de 8 arquivos e a cobertura por arquivo. O `batch` é opcional: quem não aceitar o risco tira o campo da matriz.
14. **As linhas da `pr.json` vão sem as tools de leitura** (`tools: none`, `max_turns: 2`): o prompt já leva os hunks e o trecho numerado. No ACP, que não restringe tools, o efeito só existe pela pool.
15. **(revisão de 03/dez, aprovada pelo operador na #533) Uma alegação CONFIRMED só vira REFUTED por sintaxe** (`falso_positivo_sintaxe` ou `redaction_artifact`) **se o texto inteiro casar a gramática fechada de "o arquivo não parseia"** (desenho 5.45, contrato 17). Fora dela, a alegação que só menciona sintaxe continua CONFIRMED, com a nota `sintaxe_citada_arquivo_compila` quando o arquivo Python compila. Não há mais lista de palavras de vulnerabilidade: depois de três rodadas, uma lista aberta continuava refutando achado real.
16. **(revisão de 03/dez) O estado de uma chamada mora na escada, nunca num global do processo.** A sonda é marcada por `TLadderContext.IsProbe`, ocupa o canal P enquanto vive e nunca muda o teto, a nova tentativa nem o `calls[]` das perguntas. O `job`, o `slot`, o prompt enviado e o "fez chamada" vêm da escada que terminou.
17. **(revisão de 03/dez) A saída de cada filho da pool tem teto** (`KP_REVIEW_PHASED_MAX_OUTPUT_BYTES`, 8 MiB por padrão, de 64 KiB a 64 MiB). Se estoura, o filho morre, a saída é descartada sem ser lida e a chamada falha como `harness_error`, que não é timeout e não ganha a nova tentativa da 5.44.

**Consequência medida (passo 0 da 5.45):** a latência do tier `freellmapi-auto` depende do modelo que o roteador sorteia, não do tamanho da entrada. Com um modelo cuja espera pelo primeiro byte passa do teto por chamada (60 s com o 25 % da 5.44; desde 03/dez o padrão é 100 %, o orçamento inteiro) ou do limite do próprio harness (120 s), nenhuma chamada termina, e o paralelismo e os lotes não mudam isso. Fixar no perfil do cano um modelo grátis rápido é decisão do operador, fora desta ADR.

**Medida com o hy3 (`opencode-go`, 02/dez):** a espera é de 3 a 4 s, mas a geração, quase toda raciocínio, a ~49 tokens/s, cresce com o lote: 107 s com 5 arquivos, 209 s com 6, e mais de 240 s com 10. Com esse modelo, o teto de 60 s por chamada (o 25 %, hoje opcional) só comporta perguntas de um arquivo, e o orçamento de 240 s não comporta uma PR de ~27 arquivos com P = 4. Lotes e paralelismo só fecham a conta junto com um limite ao raciocínio (o `effort` chegando ao modelo, ou um teto de tokens de saída), que fica como premissa a confirmar (P11) da 5.45.

   The `- orçamento: ` stdout line shows both, and `elapsed_s` keeps its meaning.

## Consequences

- **Stage 1 time:** it drops from about 8 s per file to roughly one semgrep run plus one gitleaks run (8 to 15 s
  for about 30 files, projected). The peak in `/tmp` (tmpfs) drops from P1 bare clones to one.
- **The set job is a single point of failure for stage 1.** Its timeouts must be calibrated on the largest
  repository (data-boar) before the slice ships.
- **The per-file `{scanner}` text of semgrep is rendered from JSON.** The prompt format changes, and `signals[]`
  do not.
- **`--base` changes exit status on an LLM cut:** `failed`/1 becomes `partial`/0. The cano calibration must know
  (FabioLeitao/projectAgents#117).
- **This does not make the cyber review conclusive by itself.** With the current tier, only items 3 and 4 (slice
  4) fit about 27 questions in 240 s.
