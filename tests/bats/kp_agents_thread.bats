#!/usr/bin/env bats

load test_helper

@test "AGENTS.md requires complete issue/PR thread reading (data-boar#1953)" {
  local text
  text="$(cat "$KP_ROOT/AGENTS.md")"
  [[ "$text" == *"every paginated comment"* ]]
  [[ "$text" == *"inline"* ]]
  [[ "$text" == *"Closes"* ]]
  [[ "$text" == *"Fixes"* ]]
}
