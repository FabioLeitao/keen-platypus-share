# Registro de mudanças

**English:** [CHANGELOG.md](CHANGELOG.md)

As versões seguem o [Versionamento Semântico](https://semver.org/lang/pt-BR/). Antes da 1.0.0, uma
versão menor pode mudar comandos ou formatos de saída.

## [0.10.1] - 2026-12-31

É a versão seguinte à 0.1.0. Nenhuma versão foi publicada entre as duas.

- O `kp-tui` recusa argumento desconhecido com código de saída 2, em vez de abrir a interface.

## [0.1.0] - 2026-12-31

Primeiro corte. **DevSecOps sidecar, BYO-LLM / harness-agnóstico.** A missão é estreita: recon e code
review. O deep-test é opt-in.

### O que faz

- **Recon de um alvo autorizado.** O `kp-recon` roda RDAP e `nmap`. O `kp-vuln-scan` roda verificações
  com `curl`, `whatweb`, `nikto` e `openssl`, e `tshark` como opt-in. Faixas, listas e curingas são
  recusados.
- **Consulta de CVE.** O `kp-cve-lookup` consulta a NVD. O `kp-stage4` cruza os ids de CVE já presentes
  na evidência e não julga explorabilidade.
- **Code review.** O `kp-code-review` roda verificações determinísticas. O `kp-review-phased` revisa um
  PR ou um diff em fases pelo harness configurado, e tier externo de modelo exige consentimento
  explícito (`--allow-external-tier`).
- **Varredura de código e supply chain.** O `kp-code-security` aciona scanners que você instala
  (gitleaks, semgrep, osv-scanner, grype, bandit, shellcheck, zizmor, ruff e outros) e registra quais
  rodaram.
- **Seu modelo, seu harness.** As chamadas de modelo passam pelo comando em `KP_HARNESS_CMD` (padrão
  `zero`). O KP não traz modelo nem chave de API.
- **Saída com evidência.** O `kp-redact` mascara valores sensíveis, o `kp-receipt-validate` confere
  recibos e o `kp-publish` gera relatórios para dev, PMO e CISO (PDF e DOCX exigem `pandoc`).
- **Deep-test, opt-in.** O `kp-deep-test` aciona um Strix que você mesmo instala. Ele nunca começa
  sozinho e exige alvo, escopo, orçamento e limite de turnos.

### Empacotamento

- Linux x86_64 com glibc 2.34 ou mais nova e Python 3.9 ou mais novo.
- Canais: PyPI (wheel com os binários compilados, sem sdist), deb, rpm, Arch e Void glibc (xbps).
- FreeBSD 15 amd64: um `.pkg` nativo, testado em VM. Nele o `kp-template-scan` recusa o scan, porque não
  há hash do nuclei fixado para FreeBSD. O FreeBSD 14 não é coberto.
- Windows só via WSL2, com o deb ou o rpm.
- Scanners externos, harness e modelos não vêm no pacote. Veja [SETUP.pt_BR.md](SETUP.pt_BR.md).

### Licença

- A [LICENSE](LICENSE) passa a ser o texto proprietário público: uso só para avaliação, todos os
  direitos reservados.

### Roadmap, fora da 0.1.0

- Pacotes para Alpine e Void musl.
- macOS (Homebrew) está em estudo, sem data.
- O `kp-striker`, motor nativo de deep-test, tem a fase 1 no código-fonte. Ele não está entre os
  comandos instalados, e a confirmação de ataque ao vivo não foi construída.
- O ciclo red para blue e o relatório de SARIF para GRC.
- Comentários de PR no GitLab e no Bitbucket. Hoje só o GitHub é coberto.

### O que não é

- Não é scanner multi-tenant, serviço web nem painel.
- Não substitui pentest nem revisor humano. A saída é evidência, não conclusão jurídica ou de
  conformidade.
- Não é permissão para escanear. Cada alvo exige autorização.
- Não é atacante autônomo nem gate de merge implícito.
- Não é open source.
