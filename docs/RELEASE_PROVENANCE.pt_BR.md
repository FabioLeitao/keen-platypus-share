# Proveniência de release (Keen Platypus)

**English:** [RELEASE_PROVENANCE.md](RELEASE_PROVENANCE.md)

## Dois documentos (não misturar)

| Artefato                                                               | O que é                                                                                                             | O que não é                                                              |
| --------                                                               | -------                                                                                                             | -----------                                                              |
| `scripts/.cache/provenance.json` ou `provenance/local-provenance.json` | JSON local: commit, versão, digests do SBOM, hashes opcionais de binários, `workflow_inputs` opcional de `GITHUB_*` | Não é SLSA, não é Sigstore, não é chave de assinatura                    |
| `provenance/kp.intoto.jsonl`                                           | DSSE in-toto do OIDC do GitHub (`actions/attest-build-provenance`)                                                  | Não é produzido no laptop; não há chave privada Cosign neste repositório |

Este fluxo **não** afirma um nível numerado SLSA Build além de “atestação de proveniência de build emitida pelo GitHub para os subjects listados”. A verificação criptográfica do bundle do GitHub é `gh attestation verify`. `scripts/verify-slsa.sh --require-signature` só verifica se o array `signatures` do DSSE **existe** e se os **SHA-256 dos subjects coincidem com arquivos no disco**.

## Subjects vinculados

Sempre:

- `sbom/sbom-application.cdx.json`
- `sbom/sbom-runtime.cdx.json`
- `provenance/local-provenance.json` (emitido no CI com `KP_PROVENANCE_OUT`)

No job de release (`--require-binaries`): todo caminho nativo no inventário do SBOM
(`GO_BINS`, crates Rust de `build-native-bins.sh`, `FPC_BINS`), incluindo
`go/kp-license-check/kp-license-check`. Esses binários são as **saídas linux/amd64 daquele job**,
não builds cross de Windows/macOS. Quando já existe GitHub Release para a tag,
`release-upload-paths` anexa **os mesmos arquivos atestados** mais os sidecars do bundle DSSE
(`kp.intoto.jsonl`, `release-subjects.json`, `attest-subject-paths.txt`). O `check-all` local ainda
executa `verify-slsa.sh` **sem** `--require` / `--require-binaries`.

## Quando roda

`.github/workflows/release-slsa.yml` em tags `v*`, GitHub Releases publicados e `workflow_dispatch`.

## Revisão do operador (issue #196)

O job `supply-chain` em `security.yml` envia `kp-dual-sbom-local-provenance` (CycloneDX duplo +
`provenance/local-provenance.json`) via `actions/upload-artifact` com pin de SHA. Isso é
**evidência de workflow**, não GitHub Release nem GHAS. O anexo de release continua sendo
`release-slsa.yml` quando existe Release.

`GITHUB_SHA` na proveniência local deve coincidir com `git rev-parse HEAD` ou `emit-provenance` falha.

## Gate local

`./scripts/check-all.sh` executa `verify-slsa.sh` **sem** `--require`, para que um clone sem bundle
continue fail-closed em SBOM/proveniência local e não finja Sigstore. Unittests cobrem ausência,
mismatch de digest, DSSE sem assinatura, subjects JSON coincidentes, nativos ausentes e mismatch de
digest de nativo.

## Verificação de install offline (`kp-release-verify`, #245 / escopo (a) do #223)

Para installs air-gapped ou offline, copie a **árvore de release** (binários, os dois SBOMs e
`provenance/local-provenance.json` do GitHub Release ou espelho interno) para um diretório de
install. Depois execute (sem rede):

```bash
kp-release-verify --install-dir /caminho/do/install --provenance /caminho/do/install/provenance/local-provenance.json
```

O comando recalcula SHA-256 de cada artefato listado no JSON de proveniência e dos dois SBOMs; sai
com erro se faltar arquivo, houver mismatch de digest ou proveniência inválida. **Não** chama
`gh attestation verify` nem baixa material de confiança — verificação de atestação exige um passo
online único ou bundle de confiança pré-espelhado (veja `verify-slsa.sh` / docs de release). Após
verify OK, aponte `KP_BIN` (ou seu layout) para os nativos desempacotados.

`kp-install` e setup do harness assumem rede; sites air-gapped preparam o release manualmente.

### Questões em aberto (empacotamento — fora deste PR)

- Se deb/rpm/Homebrew/container devem embutir hooks de `kp-release-verify`
- Raiz de install padrão vs layout só pipx em hosts offline
- Se units systemd pós-install devem rodar verify automaticamente

A exportação SPDX JSON é a **issue #197** (`PLAN_KP_SPDX_EVALUATION.md`): adiada; não é gerada
aqui. SLSA/OIDC é a **issue #198**.
