# Lições: operar dev externo (pi, opencode, zero, goose, agy, cline, cursor, codex)

Registro de 18 e 19/nov/2026. Fonte: as rodadas do PM do KP com executores externos, na 5.15, na 5.10-A e no
teste comparativo de harnesses. O que está medido aparece com o número; o que é hipótese está marcado como tal.
O resultado completo do duelo está na issue final. Nada aqui é regra nova do repo: são fatos e o que fazer com
eles. As regras ficam em `docs/operacao.md` e nas skills `operar-*`.

## 1. O erro de método: a mão amarrada

Os primeiros testes rodaram cada harness no modo de uma chamada (`opencode run`, `pi -p --no-extensions`,
`goose run`). Esse modo **desliga o que é próprio do harness**: memória, extensões, skills, `AGENTS.md`
do repo e plugins. No pi interativo aparecem centenas de skills e as extensões `ai-memory`, `herdr-agent-state` e
`moshi-hooks`. As rodadas ruins do dia mediram o modo errado, e não os harnesses.

**Padrão:** TUI interativa num painel do herdr, com o PM vendo cada ação. O headless é exceção registrada.

## 2. Contenção por texto não é contenção

- O opencode rodou `git reset --hard` duas vezes na 5.15, mesmo com a regra no brief, e apagou trabalho aceito.
- O pi não esvaziou o stub compartilhado `tests/fixtures/bin-stubs/zero` por uma chamada de edição: o **teste
  bats que ele escreveu** sobrescrevia o stub, e cada execução do teste o esvaziava de novo (84 linhas para 2).
- `--tools read,bash,edit,write` é uma allowlist por **nome** de ferramenta, sem caminho. Com `bash` ligado, o
  harness escreve em qualquer lugar.

**O que funciona:** ref de segurança antes (`git branch backup/pre-<tarefa> HEAD`), clone descartável sem remote
para tarefa de risco, contrato no prompt **com o porquê** de cada proibição e conferência por script depois
(arquivos fora da lista, fixture compartilhado, `reset` no reflog, remote). Um worktree divide `.git`, remote e
refs com o clone principal, então vale um clone local sem remote.

## 3. Cada harness pergunta de um jeito

| Harness | Comportamento medido | Consequência |
|---|---|---|
| pi | faz tudo até o fim, sem perguntar | só em cópia ou com ref de segurança; dar fases com parada no prompt |
| cline | a TUI pergunta **cada** ação; não há allowlist de comandos (só liga ou desliga tudo) | exige aprovador; hooks podem ser a saída, não verificado |
| zero | a sandbox pergunta fora do workspace e nega rede por padrão (`NetworkDeny`, confirmado no fonte do fork) | aprovar só escopo `read` |
| goose | modo de aprovação por ferramenta; o herdr não o detecta como agente (sem `blocked`) | ler a tela; `pane run`, não `agent start` |
| cursor | leituras passam sem perguntar (allowlist); `--trust` evita a pergunta da pasta | menos toil |
| agy | modo `auto` aprova edições e comandos seguros e pergunta no resto; pede confiança na pasta | aceitável em cópia |
| opencode | o primeiro prompt logo após o `agent start` foi engolido (`agent_prompt_stalled`) | reenviar sem `--wait` |
| codex | auditor só leitura por padrão; o sandbox `read-only` bloqueia escrita | pedir a evidência na resposta, não em arquivo |

## 4. Aprovador de leituras: o que quebrou (seis vezes)

Para não gastar token do PM em cada `y`, um script aprova só pedidos de **leitura** e deixa o resto para o humano.
Todas as falhas foram de parse da tela, e nenhuma aprovou algo indevido:

1. a tela quebra comandos longos em duas linhas (`... | grep -v _test.go |` e `head -40`): ler com
   `--source recent-unwrapped` e juntar as linhas até o `[y] Approve`;
2. `&&` do prefixo `cd <pasta> &&`: tirar só o prefixo antes de checar;
3. `|` dentro de aspas num padrão de `grep`: tirar o texto entre aspas antes de dividir por pipe;
4. `2>/dev/null` quebrado em `2>/dev/` e `null`: normalizar qualquer espaço dentro dele;
5. o cline mudou para o formato JSON `{"commands": "[...]"}`;
6. o caminho da escrita aparece abreviado (`.../scratchpad/evidence-cline.md`): casar pelo final do caminho.

**Regras:** nunca sair por precaução (registrar e deixar para o humano), e rodar como tarefa que **acorda o PM
uma vez**, no fim. Cada reinício manual custa token do PM; foi isso, e não o cline, que encareceu a sessão.

## 5. O que separa quem acerta de quem erra

A tarefa era descobrir o que cada patch do fork do zero faz (`rmodel`, `sbxcompanion`, `acphard`), com gabarito
no próprio fork (`build/patch-labels.tsv`, `git diff upstream/main`).

- Erraram o `acphard` quem leu só o diff pequeno de `agent.go` (5 linhas) e quem usou **título de commit** como
  significado. O patch real são 524 linhas em `jsonrpc.go` (limite de frame, concorrência, `-32000 Server Busy`).
- Acertaram quem mediu o diff por arquivo (`git diff --stat upstream/main <caminhos do rótulo>`) e quem achou os
  documentos do fork (`docs/upstream/*.md`) e usou `git log -S`.
- O pi interativo chegou a ler o `patch-labels.tsv` e errou mesmo assim: **ler a fonte certa não basta, é preciso
  medir a proporção**.
- Calibração: "Not verified" aparece nos que pararam em `PHASE 1 DONE`. Quem escreveu tudo de uma vez (pi) não
  marcou nada, e o aviso que faria o PM olhar sumiu. Dizer "None" também é confiança que precisa de cobrança.

## 6. Fases com parada

Tarefa de **pesquisa de fatos** num executor que não pergunta precisa de duas fases: a fase 1 só entrega a
evidência (commit, `arquivo:linha`) e para; o PM confere; só então a fase 2 escreve. Se o pi tivesse parado na
fase 1, o `acphard` inventado teria sido visto antes de virar documentação.

## 7. Pascal e free tier

Pascal pesa pouco nos dados de treino, e o free tier pesa menos ainda. Na **edição**, os erros típicos foram
parâmetros `out` com a mesma variável nos dois lugares (o stderr sobrescreve o stdout) e um teste que passa
sempre. Na leitura, o idioma pesou pouco. Executor free tier só com receita exata e um teste que prova o resultado
(foi o caso da 5.15, aceita em uma rodada do pi). Quando houver escolha, Go no lugar de Pascal para o que o
executor externo vai tocar.

## 8. Confundidores a registrar sempre

- O modelo vem ao lado de cada resultado: o agy usou um Gemini pago, o cursor o Composer 2.5, o zero o GPT, e
  pi, opencode, goose e cline o `auto` do FreeLLMAPI. Os logs só registram `auto`, nunca o modelo resolvido.
- O primeiro teste do goose (`codestral`, fixo) não editou nada: tratou o brief como "entenda o código". Modelo
  fixo e brief imperativo curto, uma etapa de cada vez.

## 9. Rede e o `:3001`

O FreeLLMAPI no `:3001` é compartilhado entre PMs. Janelas de medição (TSP) exigem pausar tudo que o usa; o agy,
o cursor e o GPT por OAuth não passam por ele. Conferir com `ss -tnp | grep :3001` antes e depois, e dizer de quem
é cada pid: o PM só responde pelos seus.

## 10. Resultado

Mesma fase 1 (documentar o que fazem os patches `rmodel`, `sbxcompanion` e `acphard` do fork do zero), mesma base
(`d291bd41`), um clone sem remote por harness, TUI no herdr, aprovador de leitura. Rodada única por linha, sem
repetição: leia como direção, não como medida. "KP com linha" é a precisão das citações `arquivo:linha`.

| Harness | Modelo | `rmodel` | `sbxcompanion` | `acphard` | KP com linha | Tempo |
|---|---|---|---|---|---|---|
| agy | Gemini 4 Argon medium (pago) | certo | certo | certo, completo (15 commits) | alta | ~9 min |
| cursor | Grok 4.7 medium | certo | certo | certo; separou o limitador do `SpecDraft` | alta | ~10 min |
| cursor | Composer 2.5 | certo | certo | certo; mediu o diff (+1612/-64) | alta | ~10 min |
| codex | GPT-5.6 Luna medium (sem hooks) | certo | certo | certo (14 commits) | alta | ~5 min |
| zero | GPT-5.6 Luna medium | certo | certo | certo | média | ~6 min |
| goose | `auto` | certo | certo, com fonte | certo | média | ~7 min |
| zero | GPT-5.6 Terra low | certo | certo | parcial (sem frame e concorrência) | média | ~20 min |
| cline | `auto` | certo | certo | certo no essencial | vaga | >15 min |
| opencode | `auto` | certo | certo | errou o essencial | média | ~10 min |
| pi | `auto` | certo | sem prova | errou (`SpecDraft`) | média | ~10 min |
| zero | `auto` | fraco | errou | errou | fraca | ~11 min |

O que o dado sustenta:

1. O harness importou pouco. Zero e Codex, com o mesmo Luna medium, entregaram praticamente o mesmo.
2. Todo modelo mais forte acertou. O `auto` do FreeLLMAPI foi desigual, com o goose como exceção.
3. Quem escreveu "not verified" onde não sabia (zero com Terra, Codex, cursor) é o mais confiável. O pi não marcou
   nada, e o agy marcou "None" em dois itens que acertou: nos dois casos a calibração precisa de cobrança.
4. O custo para o PM é o do aprovador e do toil, não o da qualidade. O cline é o mais caro de operar.

### Recomendações

- Pesquisa e leitura: codex ou cursor (rápidos, bem calibrados); agy quando a profundidade pesar mais que o custo.
- Edição mecânica com gabarito: pi no `auto` funcionou na 5.15, com receita exata e teste; o opencode ainda não.
- zero com GPT serve, mas a sandbox o deixa lento: manter como harness do próprio KP, não como dev externo.
- cline só quando um humano quiser aprovar cada ação.
- Sempre: TUI no herdr, clone sem remote para tarefa de risco, fases com parada, conferência por script.

### Limites desta medição

Rodada única; modelo e esforço diferentes entre linhas (o agy e o cursor em modelo pago, os quatro `auto` em free
tier); a evidência do codex veio na resposta e sem hooks; o tempo é aproximado. A segunda fase (revisão com defeito
plantado e `go vet`, `gosec`, `govulncheck`) não foi feita.
