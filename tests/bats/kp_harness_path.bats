#!/usr/bin/env bats
# Issue #355: production code must not prefer a home-directory harness binary over PATH.

load test_helper

@test "production code does not pin a harness path" {
  cd "$KP_ROOT"
  run grep -R -n -E 'Projects/dev/zero|ZERO_REVIEW_BIN|\.nvm/' \
    --include='*.pas' --include='*.go' --include='*.rs' --include='*.py' --include='*.sh' \
    --exclude-dir=target --exclude-dir=.cache --exclude-dir=tests \
    fpc go rust pywrap/src bin scripts
  [ "$status" -eq 1 ]
}
