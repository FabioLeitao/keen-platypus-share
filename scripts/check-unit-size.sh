#!/usr/bin/env bash
# Source size gate (ADR-0023, design 5.29 contract 6).
#
# Usage: scripts/check-unit-size.sh [REPO_DIR]
#
# Every source file tracked by git (.pas .pp .lpr .go .rs .py .sh, plus every file under bin/, tests
# included) stays at or under LIMIT lines, as `wc -l` counts them. Files under testdata/ and vendor/ and
# the generated files listed in GENERATED are out of scope. A file above the limit is allowed only by a
# line in scripts/unit-size-exceptions.tsv (path<TAB>ceiling<TAB>#issue<TAB>reason); its ceiling only goes
# down. Prints nothing and exits 0 when all is well; otherwise prints one message per problem on stderr,
# all of them in one run, and exits 1.
#
# The gate cannot tell a raised ceiling from a new one, because it does not read history: a new entry or a
# higher ceiling needs its own issue opened by the project manager, and the review checks that diff.
set -Eeuo pipefail

LIMIT=1200
EXCEPTIONS_REL="scripts/unit-size-exceptions.tsv"
# Generated files that are out of scope, one "path<TAB>reason" per entry. None today.
GENERATED=()

ROOT="${1:-.}"
if ! REPO_ROOT="$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null)"; then
  echo "unit-size: not inside a git work tree: $ROOT" >&2
  exit 1
fi

# path<TAB>lines for every in-scope file present in the work tree.
sizes() {
  local path gen skip
  while IFS= read -r path; do
    [[ "$path" =~ (^|/)(testdata|vendor)/ ]] && continue
    [[ "$path" =~ \.(pas|pp|lpr|go|rs|py|sh)$ || "$path" == bin/* ]] || continue
    skip=0
    for gen in "${GENERATED[@]}"; do
      [[ "${gen%%$'\t'*}" == "$path" ]] && skip=1
    done
    (( skip )) && continue
    [[ -f "$REPO_ROOT/$path" ]] || continue
    printf '%s\t%s\n' "$path" "$(wc -l <"$REPO_ROOT/$path")"
  done < <(git -C "$REPO_ROOT" -c core.quotepath=off ls-files)
}

exceptions_file="$REPO_ROOT/$EXCEPTIONS_REL"
[[ -f "$exceptions_file" ]] || exceptions_file=/dev/null

# The sizes go first (FILENAME "-"), then the exception list; awk joins them and reports every problem.
sizes | awk -F'\t' -v limit="$LIMIT" -v list="$EXCEPTIONS_REL" '
  FILENAME == "-" { lines[$1] = $2 + 0; next }
  /^#/ || /^[[:space:]]*$/ { next }
  {
    bad = ""
    if (NF != 4 || $1 == "" || $2 == "" || $3 == "" || $4 == "") bad = "expected 4 non-empty TAB-separated fields (path, ceiling, #issue, reason)"
    else if ($2 !~ /^[0-9]+$/ || $2 + 0 <= limit) bad = "ceiling \"" $2 "\" must be an integer above " limit
    else if ($3 !~ /^#[0-9]+$/) bad = "issue \"" $3 "\" must be #<n>"
    else if ($1 in ceiling) bad = "duplicate path " $1
    if (bad != "") { print "unit-size: " list ":" FNR ": " bad > "/dev/stderr"; failed = 1; next }
    ceiling[$1] = $2 + 0
  }
  END {
    for (p in ceiling) {
      if (!(p in lines) || lines[p] <= limit) {
        print "unit-size: drop the stale exception for " p > "/dev/stderr"; failed = 1
      } else if (lines[p] > ceiling[p]) {
        print "unit-size: " p " has " lines[p] " lines (ceiling " ceiling[p] " in " list "); the ceiling does not go up" > "/dev/stderr"; failed = 1
      } else if (lines[p] < ceiling[p]) {
        print "unit-size: " p " shrank to " lines[p] "; lower its ceiling to " lines[p] > "/dev/stderr"; failed = 1
      }
    }
    for (p in lines) {
      if (!(p in ceiling) && lines[p] > limit) {
        print "unit-size: " p " has " lines[p] " lines (limit " limit "); put new code in a new unit (ADR-0023)" > "/dev/stderr"; failed = 1
      }
    }
    exit failed
  }
' - "$exceptions_file"
