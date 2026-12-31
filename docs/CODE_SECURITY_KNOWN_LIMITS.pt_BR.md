# Limites conhecidos de code-security (PR 1)

**English:** [CODE_SECURITY_KNOWN_LIMITS.md](CODE_SECURITY_KNOWN_LIMITS.md)

Esta página descreve o que a release atual de `kp-code-security` pre-PR **não** garante; não é promessa de roadmap.

1. **Só auto-revisão pre-PR.** `kp-code-security` e `--base` servem para revisar a **sua** árvore antes de abrir um PR. Não use para julgar um PR de autor não confiável. Baseline, supressões, política e o manifesto de dados sintéticos são lidos da **working tree** hoje. O modelo de confiança em que esses arquivos só contam quando vêm da ref **base** está decidido, mas **ainda não implementado**.

2. **Saídas de relatório.** Execute com `--out` apontando para um diretório que você controla (o gravador recusa `--out` como symlink e substitui arquivos de saída que são symlink sem seguir o destino). Além de `receipt.json`, `report.md` e `report.sarif`, cada run grava `modules/<module>.json` (recibos por módulo no schema 1.5 com `run_id`, 1.6 quando uma ferramenta está `not_configured`, ou 1.7 quando um achado traz `commit`; o agregado fica no minor mínimo que os campos exigem). Células de tabela Markdown escapam campos não confiáveis. O SARIF traz `kp_verdict` / `kp_complete` no run, URIs de artefato codificadas com `%SRCROOT%`, achados dismissed/sintéticos com `suppressions`, e em runs **incomplete** notificações de cobertura mais um result sintético; o **texto** de mensagem SARIF dos scanners pode ainda exigir endurecimento além da codificação de URI.

3. **Manifesto de dados sintéticos.** Apenas caminhos exatos relativos ao repo (sem `* ? [ ] { } \\` nem segmento `..`). Sem `--base` (ref confiável) o manifesto é **ignorado**, exceto com `--dev-trust-working-tree-manifest` (só desenvolvimento local; o diagnóstico do adaptador de privacidade cita essa flag). Com `--base`, um caminho listado só isenta achados enquanto `git diff` não mostra alteração entre essa ref e a working tree nesse arquivo. Achados sintéticos declarados continuam usando o sufixo `.synthetic` em `rule_id`, sem proveniência estruturada (#273 (dev repo issues #273) C7).

4. **Execução do scanner.** O filho do scanner recebe ambiente filtrado com entradas absolutas em `PATH` apenas (`/usr/local/bin:/usr/bin:/bin` quando não restar nenhuma absoluta), mais `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1` e `LC_ALL=C`. `HOME` continua herdado (ferramentas podem ler `~/.gitconfig`, `~/.semgrep` e caches no diretório home; isolar `HOME` ficou de fora porque quebra caches do trivy/osv). Um neto que chama `setsid` pode escapar do grupo de processos do adaptador; o teto de stdout/stderr dispara quando os bytes escritos atingem `>=` o limite.

5. **Não verificado neste repositório.** Nenhum scanner real foi executado ponta a ponta contra um alvo real nos testes (só stubs e execução injetada). Nada foi executado em Windows ou macOS para esta missão. O caminho real do adaptador de privacidade exige uma release Data Boar com `--export-l1`.

6. **Veredito do harness vs `confirmed` de missão (#239, ADR-0015).** Tokens do harness de revisão phased são **julgamento**, não prova determinística. `go/kpcandidate.FromHarnessVerdict` mapeia para orquestração code-security; não altera as units da revisão phased (`kpreviewphased.pas` e `kpphased*.pas`; a leitura do veredito está na `kpphasedclaims.pas`).

   | Veredito do harness | `candidate_state` de missão (mapa auxiliar) |
   | --- | --- |
   | `REFUTED` | `dismissed` |
   | `UNVERIFIABLE`, `UNPARSEABLE` | `inconclusive` |
   | `CONFIRMED` | `validating` (nunca `confirmed` de missão) |

7. **Issues de acompanhamento.** A lista completa de defeitos está em keen-platypus#273 (dev repo issues #273) (defeitos conhecidos). O que **fica fora do PR 1** está em keen-platypus#272 (dev repo issues #272). Documentação externa pode citar essas issues; não deve linkar para `docs/plans/`.

8. **Corpus de prompt injection (#241).** `go/kpinject/testdata` é a cópia única de strings adversariais (título/corpo de PR, corpo de issue, linhas de diff, banners de scanner, etc.). Os gates herméticos cobrem só **observáveis do KP**: construtores de prompt mantêm texto não confiável dentro de fences com til, não reexpandem `{placeholder}` dentro de valores, sanitizam título de PR em uma linha, e a linha `/skill` vem só da skill da matriz; runs do orquestrador preservam escopo/SHAs e egress local quando o texto do achado carrega payloads do corpus; `--validate-candidates` não promove achado a `confirmed` de missão por linguagem “confirmed” no estilo harness nem por token `CONFIRMED` sem entrada determinística em `confirmations[]`. O corpus **não** prova que um modelo real obedecerá às instruções — só que o KP não trata texto de injection como autoridade.

9. **Integridade do bundle offline (#290).** O bundle air-gapped é autoatestado: `sha256` por arquivo em `metadata.json` detecta corrupção acidental e bloqueia escape por caminho/symlink; **não** prova que o banco de vulnerabilidades não foi adulterado. Use bundles só de fonte em que você confia.

10. **Questões em aberto (F3.4 / #242, fora deste slice).**
   - **Roteador de skills:** se `skills/code-security` (ou entrada equivalente no harness) passa a ser o ponto de operador para runs por módulo — sem alterar `SKILL.md` até a decisão.
   - **Inventário agente / arquivos de prompt (recon 242-5):** sinais de quais prompts e papéis de agente entram em módulos com LLM ficam em trabalho separado; não documentados aqui.

11. **Imagens base fora de suporte (#443).** Nenhum adaptador varre imagem. O `kp-code-security` só compara cada `FROM` de Dockerfile com `go/kp-inventory/baseimage/eol_table.json`, sem rede.
   - **Data usada:** o último dia de suporte público e gratuito de segurança, que no Debian é o fim do LTS. Suporte pago (ESM, ELTS) não conta. Cada distribuição da tabela traz a URL e a data da fonte.
   - **Avaliadas:** Docker Official Images e os repositórios das próprias distribuições, inclusive tags que citam a distribuição (`python:3.8-slim-buster`). Todos os estágios contam. O valor padrão de `ARG` declarado antes do primeiro `FROM` é expandido; o valor de `--build-arg` não é conhecido.
   - **Não avaliadas:** outras imagens, digest sem tag, `ARG` sem valor e `COPY --from=<imagem>`. As três primeiras são declaradas no recibo. Com tag e digest, vale a tag.
   - **Tags móveis** (`debian:stable`, `latest`) contam como suportadas, mesmo que a imagem em cache local seja antiga.
   - **Tabela vencida:** passados 180 dias sem nova conferência, uma execução com Dockerfile avisa no `coverage_reason`. Para renovar, confira de novo cada `source` e atualize `verified_at`.

12. **Dependências Clojure (#442).** `osv-scanner` e `grype` não leem `deps.edn`, `project.clj`, `bb.edn` nem `shadow-cljs.edn`. Quando só há esses manifestos e nenhum lockfile, o `osv-scanner` fica `failed` e o `grype` fica `not_run`, então a execução é `incomplete`. Quando há outro manifesto ou lockfile, o recibo não avisa que as dependências Clojure ficaram de fora.

13. **Segredos fora dos commits (#442).** `gitleaks git` lê só commits. Um segredo em arquivo não rastreado, modificado ou no stage não é achado, e a execução ainda pode terminar `clean`, **sem aviso**. O escopo `git-tracked-and-untracked-not-ignored` não vale para o gitleaks. Faça o commit antes de uma execução em cujo veredito você vai confiar, ou rode também `gitleaks dir .`.
