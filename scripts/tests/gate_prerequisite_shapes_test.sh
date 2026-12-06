#!/usr/bin/env bash
# W128 test: prerequisite_present (scripts/gate_authorship_check.sh) evaluates
# every prerequisite shape in schema/beam4pm_hand_authored_source.tsv, returns
# 2 (UNVERIFIED) for non-evaluable shapes, never 1/0 by guess; and
# gate_m2_check.sh arms its cleanup trap before creating any temp resource.
# No mocks: the real function text is extracted from the real script and run
# against real files in a temp dir. Run: bash scripts/tests/gate_prerequisite_shapes_test.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPTS="$(cd "$HERE/.." && pwd)"
GATE="$SCRIPTS/gate_authorship_check.sh"
M2="$SCRIPTS/gate_m2_check.sh"
fails=0

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Load the real functions (prerequisite_present + prerequisite_clause).
sed -n '/^prerequisite_present() {/,/^echo "== GATE AUTHORSHIP/p' "$GATE" | sed '$d' > "$TMP/fns.sh"
[ -s "$TMP/fns.sh" ] || { echo "FAIL: could not extract functions from $GATE"; exit 1; }
# shellcheck disable=SC1090
. "$TMP/fns.sh"

expect() {
  # $1 = expected rc, $2 = label, $3 = prerequisite string
  local rc=0
  prerequisite_present "$3" || rc=$?
  if [ "$rc" -eq "$1" ]; then
    echo "ok   $2 (rc=$rc)"
  else
    echo "FAIL $2: expected rc=$1 got rc=$rc for: $3"
    fails=$((fails + 1))
  fi
}

cd "$TMP" || exit 1
mkdir -p a b
: > a/one.wasm
: > b/two.wasm
printf 'x\ny\n' > small.ex
seq 1 6000 > big.ex

expect 0 "test -f && test -f both present" "cmd:test -f a/one.wasm && test -f b/two.wasm"
expect 1 "test -f && test -f second absent" "cmd:test -f a/one.wasm && test -f b/missing.wasm"
expect 1 "test -f && test -f first absent" "cmd:test -f a/missing.wasm && test -f b/two.wasm"
expect 0 "wc -l under limit" 'cmd:test $(wc -l < small.ex) -lt 5000'
expect 1 "wc -l over limit" 'cmd:test $(wc -l < big.ex) -lt 5000'
expect 1 "wc -l missing file is absent" 'cmd:test $(wc -l < nope.ex) -lt 5000'
unset B4_W128_FLAG
expect 1 "env unset -> absent" 'cmd:test -n "${B4_W128_FLAG:-}" && test $(wc -l < small.ex) -lt 5000'
B4_W128_FLAG=1
expect 0 "env set + wc ok" 'cmd:test -n "${B4_W128_FLAG:-}" && test $(wc -l < small.ex) -lt 5000'
expect 1 "env set + wc over" 'cmd:test -n "${B4_W128_FLAG:-}" && test $(wc -l < big.ex) -lt 5000'
expect 0 "plain path present" "a/one.wasm"
expect 1 "plain path absent" "a/missing.wasm"

# Unevaluable shapes: typed UNVERIFIED (2), never absent, never present.
expect 2 "unknown shape" "cmd:curl http://example.invalid"
expect 2 "shell metachar shape" 'cmd:test -f a/one.wasm; rm -rf x'
expect 2 "dotdot path" "cmd:test -f ../etc/passwd"
expect 2 "unknown clause, no false clause" "cmd:test -f a/one.wasm && frobnicate"
# A false evaluable clause makes the conjunction truthfully absent.
expect 1 "unknown clause but a false clause" "cmd:test -f a/missing.wasm && frobnicate"

# Empty clause after a split (trailing, leading, doubled &&) is UNVERIFIED.
expect 2 "trailing && (empty remainder)" "cmd:test -f a/one.wasm && "
expect 2 "leading && (empty first clause)" "cmd: && test -f a/one.wasm"
expect 2 "doubled && (blank middle)" "cmd:test -f a/one.wasm &&  && test -f b/two.wasm"
expect 2 "only && separators" "cmd: &&  && "
# A false evaluable clause still wins over an empty clause.
expect 1 "trailing && but false clause" "cmd:test -f a/missing.wasm && "

# Every cmd: shape in the real TSV must evaluate to 0/1/2 without error; none
# of the six historic rows may be silently mapped to absent by shape alone.
TSV="$SCRIPTS/../schema/beam4pm_hand_authored_source.tsv"
if [ -f "$TSV" ]; then
  while IFS=$'\t' read -r p k d s e c pr x; do
    case "$pr" in cmd:test*) ;; *) continue ;; esac
    rc=0
    (cd "$SCRIPTS/.." && prerequisite_present "$pr") || rc=$?
    if [ "$rc" -eq 2 ]; then
      echo "FAIL real TSV shape not evaluated: $pr"
      fails=$((fails + 1))
    else
      echo "ok   real TSV shape evaluated rc=$rc: $pr"
    fi
  done < <(grep -v '^#' "$TSV" | grep -v '^[[:space:]]*$')
fi

# gate_m2_check.sh: early trap line precedes the first mktemp and touch.
trap_line="$(grep -n '^trap early_cleanup EXIT' "$M2" | head -1 | cut -d: -f1)"
mk_line="$(grep -n '^STASH_DIR="\$(mktemp -d)"' "$M2" | head -1 | cut -d: -f1)"
touch_line="$(grep -n '^touch "\$A2A_BOOTSTRAP_SENTINEL"' "$M2" | head -1 | cut -d: -f1)"
if [ -n "$trap_line" ] && [ -n "$mk_line" ] && [ -n "$touch_line" ] \
   && [ "$trap_line" -lt "$mk_line" ] && [ "$trap_line" -lt "$touch_line" ]; then
  echo "ok   m2 trap (line $trap_line) precedes mktemp ($mk_line) and sentinel touch ($touch_line)"
else
  echo "FAIL m2 trap ordering: trap=$trap_line mktemp=$mk_line touch=$touch_line"
  fails=$((fails + 1))
fi

if [ "$fails" -ne 0 ]; then
  echo "W128 TEST: FAIL ($fails)"
  exit 1
fi
echo "W128 TEST: PASS"
