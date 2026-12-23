#!/usr/bin/env bash
# Tests skills/experiment-plan/tools/rigor-log.py through one full loop on a
# made-up plan: check the plan, add a round, close findings each way, and
# the stop rule. Needs bash and python3. No network.
# Usage: tests/rigor-log.sh

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fx="$root/tests/rigor-fixtures"
log="$root/skills/experiment-plan/tools/rigor-log.py"

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }

plan="$tmp/e/plan.md"
mkdir -p "$tmp/e"
cp "$fx/plan.md" "$plan"

# expect <name> <exit code> <text the RESULT line must contain> <args...>
expect() {
  local name="$1" code="$2" want="$3" out got
  shift 3
  out="$(python3 -I "$log" "$@" 2>&1)"
  got=$?
  if [ "$got" != "$code" ]; then
    say_fail "$name: exit $got, expected $code. Output: $(echo "$out" | tail -1)"
  elif ! echo "$out" | tail -1 | grep -qF -- "$want"; then
    say_fail "$name: last line \"$(echo "$out" | tail -1)\" lacks \"$want\""
  else
    echo "ok: $name"
  fi
}
report() { sed -E "s#experiments/summary/plan.md#$plan#" "$1" > "$tmp/e/rigor-report.md"; }

expect "fixture plan passes" 0 "has every section" check-plan "$plan"
expect "template fails until filled" 1 "FAIL" check-plan "$root/skills/experiment-plan/ref/plan-template.md"
sed 's/55 of 100/most/' "$plan" > "$tmp/e/nonum.md"
expect "decision rule needs numbers" 1 "FAIL" check-plan "$tmp/e/nonum.md"
grep -v '^## Runs' "$plan" > "$tmp/e/norun.md"
expect "missing section fails" 1 "FAIL" check-plan "$tmp/e/norun.md"

expect "no rounds yet" 0 "RUN ROUND: no rounds yet" status "$plan"
expect "add-round needs a report" 1 "rigor-report.md not found" add-round "$plan"

report "$fx/report-good.txt"
expect "round 1 added" 0 "round 1 added" add-round "$plan"
grep -qx 8 <<< "$(grep -c '^- F[0-9]* | round 1 ' "$tmp/e/findings.md")" && echo "ok: 8 findings logged" || say_fail "findings.md should hold 8 findings"
expect "open findings block the next round" 0 "CLOSE FINDINGS: F1" status "$plan"
expect "can't add a round with open findings" 1 "close every open finding" add-round "$plan"

expect "fixed needs the quote in the plan" 1 "isn't in the plan" close "$plan" F1 fixed --quote "Draw 100 new tickets"
sed -i.bak 's/^The same 100 tickets we used to tune the long prompt\./Draw 100 new tickets nobody used for tuning./' "$plan" && rm -f "$plan.bak"
expect "fixed with a quote" 0 "F1 closed as fixed" close "$plan" F1 fixed --quote "Draw 100 new tickets"
expect "can't close twice" 1 "already closed" close "$plan" F1 fixed --quote "Draw 100 new tickets"
expect "rejected needs a reason" 1 "needs --reason" close "$plan" F7 rejected
expect "accepted with a reason" 0 "F8 closed as accepted" close "$plan" F8 accepted --reason "Cost is known from the price list"
grep -q '^- L2 | accepted | F8 no-cost: .* | reason: Cost is known from the price list$' "$plan" && echo "ok: L2 added to the plan" || say_fail "accepted finding didn't add an L2 line to the plan"
expect "plan still passes after L2" 0 "has every section" check-plan "$plan"
for f in F2 F3 F4 F5 F6 F7; do
  python3 -I "$log" close "$plan" "$f" rejected --reason "Out of scope for this test" >/dev/null
done
grep -q '^- L8 | rejected | F7 ' "$plan" && echo "ok: rejected findings numbered L3 to L8" || say_fail "rejected findings should be L3 to L8"
expect "all closed, round 2 next" 0 "RUN ROUND: round 2" status "$plan"

# Round 2 comes back READY: the loop stops.
sed -E 's/^Verdict: NOT READY/Verdict: READY/; /^- R[0-9]+ \|/d' "$fx/report-good.txt" > "$tmp/ready.txt"
report "$tmp/ready.txt"
expect "round 2 added" 0 "round 2 added" add-round "$plan"
expect "READY round stops the loop" 0 "STOP READY" status "$plan"

# Four NOT READY rounds hit the cap.
cp "$fx/plan.md" "$tmp/e/plan.md"
rm -f "$tmp/e/findings.md"
sed -E '/^- R[2-8] \|/d' "$fx/report-good.txt" > "$tmp/one.txt"
for r in 1 2 3 4; do
  report "$tmp/one.txt"
  python3 -I "$log" add-round "$plan" >/dev/null
  id="$(grep -oE '^- F[0-9]+ \| round '"$r"' ' "$tmp/e/findings.md" | grep -oE 'F[0-9]+')"
  python3 -I "$log" close "$plan" "$id" accepted --reason "Testing the cap" >/dev/null
done
expect "four bad rounds stop at the cap" 0 "STOP CAP" status "$plan"

if [ "$fail" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
