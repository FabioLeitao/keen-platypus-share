# keen-platypus (pipx)

Wrapper **fino** (ADR-0008 item 2): localiza o binário nativo da plataforma e
chama `subprocess.run`. **Não** orquestra scan, harness ou LLM.

```bash
pipx install ./pywrap
kp-health --help
kp kp-recon 127.0.0.1
```

No checkout, `bin/kp-health` (e os demais listados na issue #138) são o mesmo
dispatcher via `PYTHONPATH=pywrap/src`. Compile os nativos antes:

```bash
./scripts/build-native-bins.sh
```

Payloads de wheel (quando o CI empacota): `keen_platypus/payloads/<os>-<arch>/`.
Instalação de `zero`/`ollama` **não** fica neste pacote — está em
`kp-health --install-missing --yes` / `kp-harness-setup --install-deps --yes`
(FPC, gerenciadores nativos; ver `SETUP.md`).
