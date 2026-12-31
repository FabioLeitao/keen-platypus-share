#!/usr/bin/env bats
# scripts/release/build-packages.sh, with a stub nfpm that keeps the config and the tree it got.
# The real install, use and removal run in scripts/release/smoke-packages.sh (needs podman).

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  BUILD="$ROOT/scripts/release/build-packages.sh"
  STAGE="$BATS_TEST_TMPDIR/stage"
  OUT="$BATS_TEST_TMPDIR/out"
  export SEEN="$BATS_TEST_TMPDIR/seen"
  mkdir -p "$STAGE/bin" "$STAGE/pywrap/src/keen_platypus/__pycache__" "$SEEN"
  printf 'x\n' | tee "$STAGE/LICENSE" "$STAGE/bin/kp" "$STAGE/bin/kp-health" "$STAGE/bin/kp-recon" "$STAGE/bin/kp-redact" \
    "$STAGE/bin/zero-review" "$STAGE/pywrap/src/keen_platypus/dispatch.py" \
    "$STAGE/pywrap/src/keen_platypus/__pycache__/dispatch.pyc" >/dev/null
  chmod 0640 "$STAGE/LICENSE"

  export KP_NFPM="$BATS_TEST_TMPDIR/nfpm"
  cat >"$KP_NFPM" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
while (($#)); do
  case "$1" in
    --packager) packager="$2" ;;
    --target) target="$2" ;;
  esac
  shift
done
cp nfpm.yaml "$SEEN/"
cp -a tree "$SEEN/tree-$packager"
echo "$KP_PKG_VERSION" >"$SEEN/version"
echo "$packager" >"$target/keen-platypus-$packager"
STUB
  chmod +x "$KP_NFPM"
}

build() { run "$BUILD" --stage "$STAGE" --out "$OUT"; }

@test "build-packages: three packages with the version of pywrap/pyproject.toml" {
  build
  [ "$status" -eq 0 ]
  [ -f "$OUT/keen-platypus-deb" ] && [ -f "$OUT/keen-platypus-rpm" ] && [ -f "$OUT/keen-platypus-archlinux" ]
  grep -qxF "version = \"$(cat "$SEEN/version")\"" "$ROOT/pywrap/pyproject.toml"
  [ -z "$(find "$OUT" -name '.work.*')" ]
}

@test "build-packages: every command becomes a /usr/bin symlink" {
  build
  [ "$status" -eq 0 ]
  [ "$(grep -c 'type: symlink' "$SEEN/nfpm.yaml")" -eq 5 ]
  grep -qxF '    dst: /usr/bin/kp' "$SEEN/nfpm.yaml"
  grep -qxF '    dst: /usr/bin/zero-review' "$SEEN/nfpm.yaml"
  grep -qxF '  - src: /usr/lib/keen-platypus/bin/kp-health' "$SEEN/nfpm.yaml"
}

@test "build-packages: modes do not depend on the umask and bytecode stays out" {
  umask 077
  build
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$SEEN/tree-deb/LICENSE")" = 644 ]
  [ "$(stat -c %a "$SEEN/tree-deb/bin/kp-health")" = 755 ]
  [ ! -e "$SEEN/tree-deb/pywrap/src/keen_platypus/__pycache__" ]
}

@test "build-packages: refuses a missing tree and an incomplete one" {
  run "$BUILD" --stage "$BATS_TEST_TMPDIR/nada" --out "$OUT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"árvore não encontrada"* ]]
  rm "$STAGE/LICENSE"
  build
  [ "$status" -eq 1 ]
  [[ "$output" == *"falta na árvore: LICENSE"* ]]
}

@test "build-packages: refuses native source code in the tree" {
  mkdir -p "$STAGE/go/kp-recon"
  echo 'package main' >"$STAGE/go/kp-recon/main.go"
  build
  [ "$status" -eq 1 ]
  [[ "$output" == *"código-fonte nativo"*"main.go"* ]]
  [ ! -e "$OUT/keen-platypus-deb" ]
}

@test "build-packages: refuses a binary that needs a newer glibc" {
  mkdir -p "$BATS_TEST_TMPDIR/stub"
  printf '#!/bin/sh\necho "  0x0010:   Name: GLIBC_2.39  Flags: none  Version: 3"\n' >"$BATS_TEST_TMPDIR/stub/readelf"
  chmod +x "$BATS_TEST_TMPDIR/stub/readelf"
  printf '\177ELF' >"$STAGE/bin/novo"
  PATH="$BATS_TEST_TMPDIR/stub:$PATH" build
  [ "$status" -eq 1 ]
  [[ "$output" == *"bin/novo (GLIBC_2.39)"* ]]
}
