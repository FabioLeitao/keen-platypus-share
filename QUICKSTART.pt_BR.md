# QUICKSTART — uma missão completa, do gate ao relatório

**English:** [QUICKSTART.md](QUICKSTART.md)

Caminho humano, copy-paste, contra **um alvo de lab autorizado** (troque `127.0.0.1`
pelo seu alvo — mesma validação single-target dos wrappers). Testado de ponta a
ponta em **2026-09-10** (gate → recon → vuln-scan → CVE → envelope → 9 artefatos
publicados). Detalhe por ferramenta: `SETUP.md` (§5 verificação, §6 Signal,
§7 webhook, §8 OTel, §9 health, §10 publish). Caminho do agente (LLM):
`skills/security-recon/SKILL.md`.

## Escolha o caminho

Uma linha por cor. A tabela completa está no [README](README.pt_BR.md). O portão do red existe só no `kp-stage4 --confirm-escalate`. `kp-striker` direto não tem portão.

| Cor | Primeiro comando | Autorização |
| --- | --- | --- |
| blue (recon + vuln scan) | `kp-health --target 127.0.0.1 --port 443 --https` | alvo de lab; as seções abaixo seguem este caminho |
| blue (código e supply chain) | `kp-code-security run --root . --out /tmp/kp-cs-out` | só o repositório que você aponta |
| orange (code review) | `kp-code-review <path>` | nenhuma |
| red (pentest) | `kp-stage4 --cve FILE --evidence PATH --confirm-escalate --target 127.0.0.1` | este é o caminho com portão; ele só inicia o `kp-striker` depois de `--confirm-escalate` |
| white (governança e GRC) | `kp-receipt-validate <receipt.json>` | nenhuma; SARIF → GRC via scribe-panda está planejado |
| purple (red ↔ blue) | `kp-stage4 --cve FILE --evidence PATH --confirm-escalate --target 127.0.0.1` | mesmo portão do red; red → blue não construído ([keen-platypus#423](https://github.com/FabioLeitao/keen-platypus-share/issues/423)) |

`kp-striker` direto ataca o alvo que você der, sem portão; use só em alvo que você está autorizado a testar. Orçamento: `--max-turns`.

## 0. Gate pré-scan (recomendado)

```bash
kp-health --target 127.0.0.1 --port 443 --https
```

Exit 0 = o alvo responde, prossiga. Diferente de zero = pare; não queime
tempo de nmap/nikto contra alvo morto. (`kp-health` sozinho checa SUA máquina,
não o alvo.)

## 1. Recon — inventário de portas/serviços

```bash
kp-recon 127.0.0.1 | tee recon.txt
```

`nmap -sV --open` com timeout próprio (padrão 60s; localhost cheio precisa mais:
`KP_RECON_NMAP_TIMEOUT=280 kp-recon ...`). No teste real: 15 portas abertas
(22/OpenSSH 9.6p1, 80/nginx 1.31.4, …). Timeout **não** é falha do wrapper —
`runNmap` imprime linha de timeout e `kp-recon` ainda sai com exit 0 (`go/kp-recon/nmap.go`).

## 2. Vuln-scan — fingerprint web + misconfigs

```bash
kp-vuln-scan 127.0.0.1 --nmap-output recon.txt | tee vuln.txt
```

whatweb + `curl -I` + nikto nas portas do estágio 1 (ou pipe:
`kp-recon <alvo> | kp-vuln-scan <alvo>` sem arquivo). Timeouts:
`KP_VULN_SCAN_{WHATWEB,CURL,NIKTO}_TIMEOUT` (padrões 20/8/120s em `go/kp-vuln-scan/vuln.go`).
Redação de segredo (`kp-redact`) já roda embutida aqui — invisível, fail-closed.

## 3. CVE — NVD decide, você nunca adivinha

Um lookup por serviço+versão observados nos estágios 1–2:

```bash
kp-cve-lookup --product openssh --version 9.6p1
kp-cve-lookup --product nginx --version 1.31.4
```

No teste real: OpenSSH → 20 CVEs (incl. CVE-2024-6387 regreSSHion, HIGH 8.1);
nginx 1.31.4 → zero (“nenhum CVE encontrado” — a ausência É o achado, não lacuna).

## 4. Correlação (você, ou o LLM no estágio 4 da skill)

Por CVE: evidência (linha exata do output) → explorabilidade plausível →
mitigação (só com evidência; “possivelmente mitigado, não confirmado” é honesto).

## 5. Publicação — envelope → 3 audiências

Escreva os achados como envelope `security-finding` (chaves obrigatórias:
`contract_version`, `kind: "security-finding"`, `sarif_version`, `producer`,
`findings` não vazia; por achado: `finding_id`, `rule_id`, `level`
`error|warning|note|none` = Alta/Média/Baixa/Informativa, `message`):

```bash
kp-publish --findings envelope.json --name lab-127 --audience all --format all
```

Gera dev/PMO/CISO × md/pdf/docx e imprime os paths. `--comment-to
pr|issue:OWNER/REPO#NUM` posta o resumo condensado SÓ com aprovação explícita
(`--dry-run` previne sem postar). Caminho legado (`kp-recon-export`, MD único)
só sob pedido explícito — e o PDF dele exige `md2pdf-igeti`, ausente aqui.

## Opcionais

```bash
kp-health --mark-scan-ok                                   # registra último scan ok
KP_NOTIFY_SIGNAL=1 kp-recon-export --target <nome> --file r.md   # avisa no fim
[OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318] kp-otel --stage 1 -- kp-recon <alvo>  # span OTLP
```
