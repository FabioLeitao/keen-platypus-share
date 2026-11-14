# kp-config-guard

Detector determinístico para o **modelo de confiança B** em revisões de code-security (issue #271):
configuração de scanners, listas de ignore, arquivos de política em `.kp/code-security/` e o manifesto
`.kp-synthetic-data` só são confiáveis quando vêm da **base de merge**, não do head do PR. Esta
ferramenta não aplica mudanças do head nesses caminhos; ela as reporta como findings para o pipeline
de revisão expor tentativas de silenciar achados.

Veja [Modelo de confiança B — config do repositório a partir da base](USAGE.pt_BR.md#modelo-de-confiança-b--config-do-repositório-a-partir-da-base-271).

## O que detecta

1. **Mudanças em arquivos do catálogo** — Qualquer caminho do catálogo embutido (por exemplo
   `.gitleaks.toml`, `.semgrepignore`, `trivy.yaml`, `.kp-synthetic-data` e tudo sob
   `.kp/code-security/`) que apareça na lista de arquivos alterados base..head, inclusive remoções.
   Regras: `kp/scanner-config-changed` (config de scanner de terceiros) e `kp/kp-config-changed`
   (sob `.kp/code-security/`). Nomes hierárquicos (`pyproject.toml`, `ruff.toml`, `.shellcheckrc`,
   `osv-scanner.toml` e variantes com ponto) casam em **qualquer** profundidade; um
   `pyproject.toml` aninhado também dispara o aviso.

2. **Marcadores de supressão em linhas adicionadas** — Marcadores inline só em linhas **adicionadas** no
   diff (não em contexto nem em linhas removidas), como `nosemgrep`, `# nosec` / `#nosec`, `# noqa`,
   `gitleaks:allow`, `//nolint`, `# shellcheck disable`, `# hadolint ignore`, `NOSONAR`,
   `# pragma: allowlist secret` e `// #nosec`. Regra: `kp/suppression-marker-added`. As mensagens
   citam só o nome do marcador; nunca repetem a linha inteira.

## CLI

```bash
kp-config-guard --diff-json diff.json --out findings-fragment.json
```

O JSON de entrada estende a saída do `kp-diff-prep` com o array `added_lines`:

```json
{
  "base_sha": "<40-char>",
  "head_sha": "<40-char>",
  "changed_files": [{"status": "modified", "filename": "path"}],
  "added_lines": [{"path": "file.go", "line": 10, "text": "..."}]
}
```

Sai com **0** quando a análise termina (pode haver findings). Sai com **2** em erro de uso ou I/O.
Sai com **4** quando `changed_files` ou `added_lines` está ausente. Um array vazio é completo.

## Limites

- Detecta **que** um caminho do catálogo mudou ou **que** um marcador conhecido foi adicionado; **não**
  avalia se a supressão é justificada.
- Sintaxes de supressão desconhecidas não são detectadas.
- `kp-code-security run` com uma ref de base, e o recibo faseado, chamam este detector com as duas
  listas (#429). Falha do git é erro. O recibo registra que o guarda rodou e as contagens de arquivo
  e de linha. A #236 continua sendo a superfície agnóstica (Markdown, SARIF, hook genérico, modelo de CI).
