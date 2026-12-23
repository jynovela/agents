#!/usr/bin/env bash
# Checks a set of tickets before they start together, so the questions that
# would stop a run halfway reach the person first, in one message.
#
# Usage, from the project root:
#   .agents/flow/wave-check.sh [--base <branch>] <ticket-file>...
#
# For each ticket file it prints:
#   - every line under "## Open questions" that isn't "None"
#   - every draft under "## Depends on", and whether it has landed on the
#     base branch (a commit whose subject starts "<id>: "), or is in this
#     same set, which means it can't start yet
#   - how many lines "## Assumptions" has, so the person can skim them
#
# It doesn't read design records. Comparing a ticket with the design is the
# coordinator's job; see "Before a wave" in .agents/flow/pipeline.md.
#
# Ends with "QUESTIONS: <n>" and "NOT READY: <n>". Exits 0 when both are 0,
# 1 when either isn't, and 2 on a usage error.

set -uo pipefail

base="main"
files=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --base) shift; base="${1:-}" ;;
    -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) files+=("$1") ;;
  esac
  shift
done
[ "${#files[@]}" -gt 0 ] || { echo "usage: .agents/flow/wave-check.sh [--base <branch>] <ticket-file>..."; exit 2; }

# The base branch as origin has it, when there is one, so "landed" means
# landed for everyone.
ref="$base"
if git remote get-url origin >/dev/null 2>&1 && git fetch -q origin "$base" 2>/dev/null &&
   git rev-parse --verify -q "refs/remotes/origin/$base" >/dev/null; then
  ref="origin/$base"
fi
git rev-parse --verify -q "$ref" >/dev/null || { echo "ERROR: no branch $ref here."; exit 2; }
subjects="$(git log --format=%s "$ref")"

# The lines under one "## <heading>" of a ticket file.
section() {
  awk -v h="## $2" '
    $0 == h { on = 1; next }
    on && /^## / { exit }
    on { print }' "$1"
}
id_of() { basename "$1" .md; }

ids=" "
for f in "${files[@]}"; do
  [ -f "$f" ] || { echo "ERROR: no file $f"; exit 2; }
  ids="$ids$(id_of "$f") "
done

questions=0
not_ready=0
for f in "${files[@]}"; do
  id="$(id_of "$f")"
  echo "== $id ($f)"
  # A question can wrap onto indented lines under its "- ".
  q="$(section "$f" "Open questions" | awk '
    /^- / { on = ($0 !~ /^- [Nn]one\.?$/) }
    /^[^ -]/ { on = 0 }
    on && (/^- / || /^  +[^ ]/) { print }')"
  if [ -n "$q" ]; then
    echo "Open questions:"
    echo "$q" | sed 's/^/  /'
    questions=$(( questions + $(echo "$q" | grep -c '^- ') ))
  fi
  deps="$(section "$f" "Depends on" | grep -E '^- ' | grep -viE '^- None\.?$' |
    sed -nE 's/^- *([A-Za-z]+-[0-9]+).*/\1/p' || true)"
  if [ -n "$deps" ]; then
    echo "Depends on:"
    for d in $deps; do
      case "$ids" in
        *" $d "*) echo "  - $d: NOT READY, it is in this same set; start it first"; not_ready=$(( not_ready + 1 )) ;;
        *)
          if grep -qxF -- "$d:" <<< "$(echo "$subjects" | cut -d' ' -f1)"; then
            echo "  - $d: landed on $ref"
          else
            echo "  - $d: NOT READY, no commit for it on $ref"
            not_ready=$(( not_ready + 1 ))
          fi ;;
      esac
    done
  fi
  a="$(section "$f" "Assumptions" | grep -E '^- ' | grep -vciE '^- None\.?$' || true)"
  [ "${a:-0}" -gt 0 ] && echo "Assumptions: $a (read them in the file)"
done

echo "QUESTIONS: $questions"
echo "NOT READY: $not_ready"
[ "$questions" -eq 0 ] && [ "$not_ready" -eq 0 ]
