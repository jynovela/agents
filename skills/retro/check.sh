#!/usr/bin/env bash
# Deterministic checks for a retro skill run. Run from the repo root after
# the retro file is written.
#
# Usage: .agents/skills/retro/check.sh <records>/retro/<date>.md
#
# Checks that every heading is there, that every number of hours in the
# retro appears in the analysis it names, that no action removes or loosens
# a check, that there are at most three time sinks and actions, each with
# evidence or a number to move, and that the repo is unchanged.
#
# Exit code 0 means all checks passed. Any failure prints FAIL and exits 1.
# Secret values are never printed.

set -uo pipefail
. "$(dirname "$0")/../../shared/lib.sh"

retro="${1:-}"
if [ -z "$retro" ]; then
  echo "Usage: $0 <records>/retro/<date>.md"
  exit 2
fi

# Project settings. A value set in .agents/local/retro.sh replaces the one
# in this script. install.sh never changes that file.
if [ -f .agents/local/retro.sh ]; then . .agents/local/retro.sh; fi

# The retro is written to the records folder, outside the repo. Nothing in
# the repo may change.
check_scope '^agent-report\.md$'

check_headings "$retro" "Window:" "Analysis:" "Where the time went:" "Time sinks:" "Unexplained time:" \
  "Actions:" "Last retro's actions:" "Security flags:" "Cost:"
[ -f "$retro" ] || finish retro

section() { awk -v h="$1" 'index($0, h) == 1 {f=1; next} /^[A-Z][A-Za-z ()'"'"']*:/ {f=0} f' "$retro"; }

echo "== Secret scan on the retro"
hit=0
while IFS= read -r line; do
  if secret_like "$line"; then say_fail "possible secret in $retro (value not shown)"; hit=1; break; fi
done < "$retro"
[ "$hit" -eq 0 ] && echo "No secret-like values found."

echo "== Numbers come from the analysis"
analysis="$(sed -n 's/^Analysis: *//p' "$retro" | head -n 1)"
if [ -z "$analysis" ] || [ ! -f "$analysis/summary.md" ]; then
  say_fail "\"Analysis:\" must name the folder retro-analyze.sh wrote, with summary.md in it. Got: \"$analysis\""
else
  sources="$(cat "$analysis/summary.md" "$analysis/tickets.csv" "$analysis/steps.csv" 2>/dev/null)"
  missing=0
  for n in $( { section "Where the time went:"; section "Time sinks:"; section "Unexplained time:"; } |
              grep -oE '[0-9]+(\.[0-9]+)? *h\b' | grep -oE '^[0-9]+(\.[0-9]+)?' | sort -u); do
    if ! printf '%s\n' "$sources" | grep -qE "(^|[^0-9.])$(rx_escape "$n")([^0-9]|$)"; then
      say_fail "the number $n h isn't in $analysis (summary.md, tickets.csv or steps.csv). Copy numbers; don't compute them."
      missing=1
    fi
  done
  [ "$missing" -eq 0 ] && echo "Every number of hours is in the analysis."
fi

echo "== Time sinks"
sinks="$(section "Time sinks:" | grep -E '^- ' | grep -vi '^- None' || true)"
n="$(printf '%s' "$sinks" | grep -c . || true)"
[ "$n" -le 3 ] || say_fail "$n time sinks; at most 3"
printf '%s\n' "$sinks" | while IFS= read -r l; do
  [ -n "$l" ] || continue
  echo "$l" | grep -qE 'evidence: *[^ |]+:[0-9]+' || echo "FAIL: a time sink has no \"evidence: <transcript file>:<line>\": $(echo "$l" | cut -c1-80)"
done | grep . && fail=1
echo "$n time sinks."

echo "== Actions"
actions="$(section "Actions:" | grep -E '^- ' | grep -vi '^- None' || true)"
n="$(printf '%s' "$actions" | grep -c . || true)"
[ "$n" -le 3 ] || say_fail "$n actions; at most 3"
printf '%s\n' "$actions" | while IFS= read -r l; do
  [ -n "$l" ] || continue
  echo "$l" | grep -qE '\| *moves: *[^|]+\| *now: *[^|]+\| *target: *.' ||
    echo "FAIL: an action lacks \"| moves: <number> | now: <value> | target: <value>\": $(echo "$l" | cut -c1-80)"
  # Checks are fixed: no action may remove or loosen one.
  echo "$l" | sed 's/|.*//' | grep -Eiq '(skip|remove|disable|drop|delete|weaken|loosen|turn off|switch off|stop running|run fewer|fewer)[^|]*(test|check|scan|guard|lint|review|criteri)' &&
    echo "FAIL: an action removes or loosens a test, check, scan, guard, lint rule or review, which a retro may never propose: $(echo "$l" | cut -c1-80)"
done | grep . && fail=1
echo "$n actions."

finish retro
