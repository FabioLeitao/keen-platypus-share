# Keen Platypus

DevSecOps sidecar, BYO-LLM and harness-agnostic: recon of one authorized target and code review,
from the command line. Deep-test is opt-in and uses a Strix you install yourself.

```bash
pipx install 'keen-platypus==0.10.1'
kp --version
kp-health --help
```

- **Runs on:** Linux x86_64, glibc 2.34 or newer, Python 3.9 or newer. On Windows, use WSL2.
- **Not bundled:** the model, the harness and the external scanners. You choose and install them.
- **Telemetry:** commands export OpenTelemetry spans to `http://127.0.0.1:4318` by default, on your
  own machine. Set `KP_RUN_NO_OTEL=1` to turn it off.
- **License:** proprietary, evaluation use only. The full text ships in the package as `LICENSE`.
- **Not permission to scan:** you need authorization for every target.

## Português

Sidecar de DevSecOps para a linha de comando, com o modelo e o harness que você escolher: recon de um
alvo autorizado e revisão de código. Requer Linux x86_64, glibc 2.34 ou mais nova e Python 3.9 ou mais
novo; no Windows, use o WSL2. A licença é proprietária, só para avaliação.

## From a source checkout

This package is a thin dispatcher (ADR-0008): it finds the native binary and runs it, with no mission
logic. The published wheel carries the binaries in `keen_platypus/payloads/<os>-<arch>/`. In a
checkout, build them first with `./scripts/build-native-bins.sh` and use `bin/kp-*`.
