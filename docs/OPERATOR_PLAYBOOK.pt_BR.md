# Operator Playbook — supervisão de modelos locais

**English:** [OPERATOR_PLAYBOOK.md](OPERATOR_PLAYBOOK.md)

Este playbook registra mecanismos de supervisão comprovados na R&D que precedeu o Keen
Platypus. São procedimentos humanos e regras de operação, não ferramentas novas. A política
global de verificação exata está em `AGENTS.md`; os limites de recon estão em
`skills/security-recon/SKILL.md`.

## Os quatro mecanismos que funcionaram

### 1. Disciplina de ferramenta em `AGENTS.md`

Quando uma tarefa ou estágio prescrever uma ferramenta/comando exato, o agente deve executar
exatamente aquilo. Nunca trocar `gh` por `curl`, nem `kp-cve-lookup` por uma consulta improvisada.
Em falha transitória, repetir até três tentativas no total. Depois da terceira falha, registrar o
erro exato e marcar a conclusão como não verificada ou parcial; nunca transformar ausência de
verificação em certeza.

Esse mecanismo corrige desvio de processo. Ele não corrige incapacidade fundamental do modelo.

### 2. Terceirizar a decisão incerta para o humano

Se o estágio LLM não tiver evidência suficiente para concluir, ele deve perguntar. Apresente
candidatos explícitos — por exemplo, três linhas suspeitas, sendo uma hipótese real e duas
possíveis falsos positivos — e peça confirmação manual. Não deixe o modelo escolher uma hipótese
e declarar certeza apenas para encerrar o turno.

Use este padrão tanto para revisão de código quanto para correlação de explorabilidade,
mitigação ou severidade. A resposta humana deve ficar registrada junto da evidência que motivou a
pergunta.

### 3. Encerrar chamadas de ferramenta e responder somente em texto

Quando um estágio LLM entrar em loop de chamadas sem progresso, instrua explicitamente: **pare de
usar a tool e responda só em texto**. O modelo deve então produzir a conclusão com o que já foi
observado, distinguindo fatos, hipóteses e lacunas.

Este procedimento recuperou uma conclusão correta no experimento real de `latent-lynx#9` depois
de descoberta, verificação e tentativa de edição sem progresso. Não autoriza inventar evidência:
se a prova não foi coletada, a resposta continua não verificada.

### 4. Interromper loop travado com `Ctrl+C`

`Escape` cancela uma mensagem enfileirada, mas não necessariamente interrompe o turno em
execução. Para parar um loop travado, use `Ctrl+C` e confirme o estado “Run cancelled”. Depois,
registre o ponto de parada e não trate uma execução interrompida como execução concluída.

## Procedimento de supervisão

1. Confirmar a issue, o alvo e o escopo autorizado antes da execução.
1. Conferir qual ferramenta/comando o estágio prescreve.
1. Observar se a ferramenta real foi usada e se sua saída contém a evidência citada.
1. Após falha, contar as tentativas; na terceira, parar de tentar variações e declarar a lacuna.
1. Se houver incerteza, pedir escolha humana entre candidatos explícitos.
1. Se houver loop, tentar o modo texto-only; se continuar travado, interromper com `Ctrl+C`.
1. Publicar somente uma conclusão que diferencie verificado, parcial e não verificado.

## Defesa em profundidade: hook `PreToolUse` para Git perigoso

**Decisão:** vale recomendar a instalação do hook `PreToolUse` no harness do operador, de
preferência no escopo global para proteger todas as sessões. Ele deve ser tratado como uma lombada
mecânica adicional, não como código do Keen Platypus nem como substituto de revisão humana,
branch protection ou autorização de merge.

Use o `block-dangerous-git.sh` da skill de guardrails de Git como fonte confiável, instale-o em um
caminho estável do ambiente do harness e torne-o executável. Em seguida, registre-o no settings do
harness com um matcher para chamadas `Bash`, preservando hooks já existentes:

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "/caminho/estavel/scripts/block-dangerous-git.sh"
          }
        ]
      }
    ]
  }
}
```

O hook deve retornar `exit 2` e uma explicação quando reconhecer padrões como `git push --force`,
`reset --hard`, `clean -f`, `branch -D` ou `checkout/restore .`; caso contrário, retorna `exit 0`.
Antes de ativá-lo, valide a mesclagem com o arquivo de settings real e faça um teste controlado de
bloqueio e de passagem.

**Limite obrigatório:** essa defesa casa regex sobre a string do comando e não é à prova de bypass.
Variações de espaçamento, encadeamento como `cd ... && git reset --hard` ou outra forma de shell
podem escapar do matcher. Portanto, o hook reduz acidentes e falhas comuns, mas não autoriza
afirmar que Git perigoso é impossível nem substitui as demais camadas de governança.

## Requisito de produto: sandbox nativo do harness

O harness usado pelo KP deve oferecer isolamento nativo para o processo e seus recursos antes de
qualquer implantação de produto. O pipeline processa saída de alvos não confiáveis e pode ser
executado autonomamente, sem aprovação humana a cada passo; prompt injection, erro do modelo,
fadiga e engenharia social não podem transformar a disciplina textual em única barreira. Isso é
especialmente importante para um cliente que acione um modo “run all” sem revisar cada etapa, mas
também protege um operador experiente em um momento ruim.

O sandbox não pode travar a missão de recon por padrão. A rede deve ser uma decisão controlada:
gate de aprovação ou allowlist explícita para o alvo autorizado, com escopo de host/porta conforme
a missão; nunca um bloqueio cego que torne recon autorizado impossível. O perfil de controle pode
ser mais permissivo para uso interno consciente e mais conservador/gated em operação de cliente,
mas ambas as posturas precisam preservar o isolamento nativo e a autorização do alvo.

Validado ao vivo contra o `zero` 0.8.0 (issue #61, 10/set/2026 — quatro sessões
`zero exec` reais contra stub HTTP de lab em `127.0.0.1:8899`, política
`mode=enforce network=deny`, backend `linux-bwrap`): **trava a missão** com
enforcement ligado. (1) Sem grant, `exec_command` com rede cai no gate de aprovação
e a sessão não-interativa nunca executa o `curl`. (2) Com grant persistente
`exec_command (*) [allow]`, continua bloqueado — o grant é por ferramenta, rede é
eixo separado sem concessão persistente. (3) Com `--skip-permissions-unsafe`, o gate
vira negação dura ("Sandbox block [network]"). (4) Com o mecanismo correto por chamada
(`sandbox_permissions: with_additional_permissions` +
`additional_permissions: {"network": {"enabled": true}}`, 3 tentativas), rejeitado:
"approval unavailable" — o adaptador que concederia rede não existe nesta build, só
aprovação interativa destrava. Conceitos `NetworkAllow`/`toolNetworkExempt` não existem
na superfície real de config (`sandbox: {}` vazio = defaults embutidos). Veredito:
**bloqueador documentado, não recomendação** — enforcement ligado por padrão inviabiliza
o pipeline autônomo de recon no `zero` 0.8.0; a falha é LOUD (sem execução, o agente
reportou o bloqueio honestamente nas 4 sessões, sem stdout inventado). Grant de teste
revogado (`grants list` vazio), stub desligado. Reavaliar quando o harness oferecer
allowlist de rede persistente por alvo autorizado; a postura audience-aware (interno
permissivo, cliente gated) segue levantada pelo operador, não decidida.

## Higiene do catálogo Ollama: checar sessões vivas antes de renomear/deletar tag compartilhada

Antes de renomear ou deletar qualquer tag Ollama compartilhada — não só no KP, qualquer bestial
ou sessão que dependa do catálogo local — checar as sessões vivas que possam referenciá-la. Em
08/set, a tag `qwen3-5-9b-latest-enfixed-agent-gpu75:latest` foi deletada após confirmação por
hash de que era o mesmo blob do `qwen3.5:9b-gpu75`, sem verificar que a sessão `zero-review`
(tmux, ativa o dia inteiro) ainda tinha essa tag exata como provider configurado. A sessão ficou
com diagnóstico bloqueado e badge apontando para a tag já deletada; `ollama ps` estava vazio no
momento, mas a próxima inferência naquela sessão teria falhado. O conserto foi recriar a tag
velha como alias temporário (`ollama cp`) até a sessão migrar para o nome novo.

Procedimento obrigatório, manual e sem automação:

1. `tmux list-sessions` + `tmux capture-pane` nas sessões relevantes (`zero-review`,

   `codex-t14`, qualquer harness ativo) — procurar o nome da tag no badge/config visível.

1. `ollama ps` mostra apenas o modelo carregado agora; não prova que nenhuma sessão depende do

   nome depois — uma sessão idle pode voltar a carregar a qualquer momento.

1. Só deletar depois de confirmar que nenhuma sessão viva referencia o nome antigo; ou renomear

   primeiro para o nome novo mantendo o alias velho até todas as sessões migrarem, removendo o
   alias depois (`ollama rm`).

Vale para qualquer operação de faxina de nomes no catálogo local, não apenas para a tag citada
aqui como exemplo do incidente real (issue #34).

## Pendência real: write/edit no DSH nunca foi removido

No preset `greptile-like` do DSH, a remoção da tool genérica de escrita/edição nunca foi
implementada de verdade. A leitura do código JavaScript mostrou que
`@deepseek-ai/dsh-tool-fs` registrava `read`, `write` e `edit` juntos e incondicionalmente; não
havia toggle para remover `write`/`edit` isoladamente. O modelo repetiu a tentativa de edição
fora de escopo dias depois, e o teste foi abortado sem uma conclusão final.

Isto é um **risco conhecido, ainda sem teste resolutivo**, não um sucesso a ser reivindicado. O
Keen Platypus evita a classe hoje porque seus wrappers chamam ferramentas específicas e não
oferecem ao LLM uma tool genérica de `write`/`edit` sobre o alvo. Se o estágio 4/5 ganhar uma
tool de ação no futuro, o teste obrigatório deverá inspecionar a composição real do pacote/runtime
e provar que a capacidade de escrita foi removida — não basta conferir YAML ou configuração
declarada.

## Linhagem do `kp-code-review`

O `~/.dsh/skills/code-review/SKILL.md` foi o blueprint da missão greptile-like: mesma tabela de
ruff, bandit, shellcheck, zizmor e semgrep, mesma ordem “determinístico primeiro, julgamento
depois” e o formato `ARQUIVO:LINHA | resumo | cenário`. O ambiente DSH não produziu uma revisão
confiável porque o catálogo de skills vazio confundiu o modelo; o `kp-code-review` herda o desenho
da skill, não o ambiente que falhou.

### Hábito de dogfooding — decisão A.2 (#86)

**Evidência (A.1):** No PR #81 mergeado (`bin/kp-recon` e `bin/kp-vuln-scan`), o
`kp-code-review` pegou **0 dos 3** achados reais do Bugbot (ShellCheck mais Semgrep
`--config auto`; exit 0, sem linhas acionáveis).

**Decisão do operador (2026-09-11, #86):** Com base nessa evidência — bugs de fluxo, redação e
ordem de probes que ShellCheck e Semgrep `--config auto` não modelam — **manter o
`kp-code-review` como baseline mecânico pré-Bugbot vira hábito padrão**, não substituto. Rodar
antes de abrir PR (o `check-all.sh` já cobre parte disso) e **sempre complementar com Bugbot**
para lógica, fluxo e segurança de trust-boundary.

**Lacuna:** O critério de aceite 1 da issue #86 pedia dogfood nos PRs #81, #83 e #84; só o
**#81** foi executado — **#83 e #84 não foram rodados**.

**Correção de histórico (2026-09-14):** o reteste real de 07/set no DSH (preset `greptile-like`,
modelo `qwen3:8.2B throttled`) NÃO foi uma validação bem-sucedida — achou o bug certo de novo, mas
repetiu 3x uma tentativa de `edit` fora do escopo read-only (bug arquitetural do pacote
`dsh-tool-fs`, que registra read+write+edit juntos sem toggle) e o operador abortou o teste depois
de ~6h de relógio de parede sem conclusão fechada (detalhe completo: CHIRP_SESSION_HANDOFF §132,
vault `lab-op/infra`). Um comentário em `bin/kp-code-review` chamava isso de "combo vencedora" —
estava errado; foi corrigido nesta mesma data.

## A camada de julgamento LLM da missão greptile-like nunca foi validada de ponta a ponta

### Estado real e como testar (2026-09-14)

`bin/kp-code-review` e `bin/kp-code-review-pr-comment` são 100% determinísticos (nenhum LLM). A
skill `code-review` (`skills/code-review/SKILL.md`) precisa ser instalada com
`zero skills add ./skills/code-review` antes de qualquer sessão `zero` conseguir vê-la (mesma
doutrina do #102). Invocação correta dentro de uma sessão `zero`:

```
/code-review <path>
```

Não escreva uma instrução própria por cima — `/<skill-name> [args]` já injeta o conteúdo completo
da skill (Hard rules etc.) verbatim; `AGENTS.md` do repo é carregado automaticamente pelo `zero`
em toda sessão (`projectContextFiles` em `internal/agent/system_prompt.go`), não precisa referenciar
à mão. (`/<skill-name>` já era documentado e testado no DSH duas semanas antes desta data —
CHIRP_SESSION_HANDOFF_2026-08-31 — "equivalente exato do slash-invocation do Claude Code"; o que é
novo aqui é só confirmar que o `zero` segue a mesma convenção.)

## Testes reais 2026-09-14 (harness completo, `zero`), triangulados variável por variável:

| Variável testada                                                | Configuração correta usada                                                     | Resultado                                                                                                                                                                                                                                                                                                                                                                      |
| ---                                                             | ---                                                                            | ---                                                                                                                                                                                                                                                                                                                                                                            |
| Provider `zero`                                                 | `zero-review-qwen3-8b-ctx16k-latest` (nome do provider, não a tag Ollama crua) | timeout mesmo assim                                                                                                                                                                                                                                                                                                                                                            |
| Modelo                                                          | `qwen3-8b-ctx16k:latest` (tool-caller real confirmado em preflight)            | timeout mesmo assim                                                                                                                                                                                                                                                                                                                                                            |
| Contexto carregado                                              | 16384 (`ollama ps` confirmado, tag específica)                                 | timeout mesmo assim                                                                                                                                                                                                                                                                                                                                                            |
| Binário/timeout                                                 | `zero-patched` + `ZERO_RESPONSE_HEADER_TIMEOUT=300s`                           | aguentou os 300s completos, sem resposta                                                                                                                                                                                                                                                                                                                                       |
| Máquina                                                         | confirmada limpa (sem `cargo`/`rustc`, load ~2-3)                              | timeout mesmo assim                                                                                                                                                                                                                                                                                                                                                            |
| `think:false` no payload OpenAI-compat (`/v1/chat/completions`) | testado direto via curl, mesmo prompt trivial                                  | **timeout mesmo assim (30s, sem resposta)** — `think:false` é documentado como funcional no endpoint nativo `/api/chat` do Ollama (não testado aqui), não confirmado no endpoint OpenAI-compat que o `zero` usa. Não assumir que resolve só porque resolveu em outro contexto — ver `reference_ollama_local_llm_optimization_tricks_2026-09-02` (memória) pro achado original. |

Achado de sandbox real: `gh pr diff`/`gh pr view` chamados de dentro do `zero` falham com
`"permission denied"` lendo `~/.config/gh/hosts.yml` — mesmo arquivo legível fora do `zero` pelo
mesmo usuário. Mesma família do bloqueador já documentado (issue #61, `linux-bwrap`,
`network=deny` por padrão) — aqui é o acesso a config de `gh`, não só rede crua. O modelo se
recuperou sem alucinar: leu os arquivos direto do checkout local em vez de inventar o diff.

Rate-limit real do free tier OpenRouter: `nemotron-3-ultra-550b`, `nemotron-3-super-120b` e
`gemma-4-31b-it` bateram em erro de overload/rate-limit em 3/3 tentativas dentro de ~30min — não é
bug nosso, é congestionamento real do provider naquele horário.

**Correção de enquadramento:** "não viável" acima é sobre uso interativo/com prazo. Se o resultado
não tiver pressa e for de graça (hardware ocioso do cliente, sem custo de API), esperar horas por
uma resposta correta pode ser o trade-off certo — bate com a doutrina local-first do produto. Não
testado se a chamada eventualmente completa dado tempo suficiente sem supervisão.

`bin/kp-review` (real, harness completo, mesmo padrão do `kp-validate`) e `bin/kp-review-phased`
(spike, bypass) estão ambos no repo (`keen-platypus#108`, draft). O bypass provou que não funciona
pra esta missão — o modelo tenta emitir uma tool call mesmo sem nenhuma declarada; esta missão
precisa do harness real, sem exceção. Achado completo e replicável: `keen-platypus#8`, comentário
2026-09-14 (<https://github.com/FabioLeitao/keen-platypus-share/issues/8#issuecomment-5672032285>).

`kp-code-review-pr-comment` deve funcionar mesmo contra um PR já mergeado (a API de review comment
do GitHub aceita isso enquanto commit/diff resolverem) — não testado ao vivo ainda porque postar é
uma ação visível que pede confirmação explícita antes. `bin/kp-notify-signal`/`bin/kp-notify-webhook`
(issues #55/#56) são um caminho alternativo/complementar de notificação, já reais e opt-in.

## Por que toda tarefa começa em issue

Em 07/set, um PR real foi aberto sem autorização por interpretar “gh está autenticado” como luz
verde. O PR foi fechado, mas o GitHub preservou o número e o registro no histórico do fork. Esse
incidente originou a doutrina **issue sempre**: toda tarefa despachada para um agente deve nascer
como issue rastreável antes do trabalho; autenticação disponível nunca equivale a autorização
para abrir PR, comentar, publicar ou alterar estado externo.

Esta regra é de processo e governança. Não cria uma exceção para tarefas “pequenas” e não
substitui a aprovação explícita para merge.
