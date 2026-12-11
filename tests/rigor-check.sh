#!/usr/bin/env bash
# Tests agents/rigor-agent/check.sh on a made-up plan and report: the good
# report passes, and each broken copy fails for the reason it should.
# Needs bash and git. No network.
# Usage: tests/rigor-check.sh

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fx="$root/tests/rigor-fixtures"

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }

proj="$tmp/proj"
mkdir -p "$proj/.agents/shared" "$proj/.agents/skills/rigor-agent" "$proj/experiments/summary"
cp "$root"/shared/*.sh "$proj/.agents/shared/"
cp "$root/agents/rigor-agent/check.sh" "$proj/.agents/skills/rigor-agent/check.sh"
cp "$fx/plan.md" "$proj/experiments/summary/plan.md"
git -C "$proj" init -q
git -C "$proj" add -A
git -C "$proj" -c user.name=test -c user.email=test@example.invalid commit -q -m start

plan=experiments/summary/plan.md
rep="$proj/experiments/summary/rigor-report.md"

run() { (cd "$proj" && AGENTS_EVENTS=0 .agents/skills/rigor-agent/check.sh "$plan" 2>&1); }

# expect_pass <name>   expect_fail <name> <text the output must contain>
expect_pass() {
  local out
  if out="$(run)"; then echo "ok: $1"; else say_fail "$1: expected a pass"; echo "$out" | grep FAIL | sed 's/^/  /'; fi
}
expect_fail() {
  local out
  if out="$(run)"; then
    say_fail "$1: expected a failure"
  elif echo "$out" | grep -qF -- "$2"; then
    echo "ok: $1"
  else
    say_fail "$1: failed, but without \"$2\""
    echo "$out" | grep FAIL | sed 's/^/  /'
  fi
}
# Copies the good report with one sed edit applied.
broken() { sed -E "$1" "$fx/report-good.txt" > "$rep"; }

cp "$fx/report-good.txt" "$rep"
expect_pass "good report"

broken 's/^- R7 \| Major/- R7 | Minor/'
expect_fail "severity doesn't match the rule" "rule position-bias is Major"

broken 's/^- R1 \| Fatal \| rule: leakage/- R1 | Major | rule: leakage/'
expect_fail "leakage is always Fatal" "rule leakage is Fatal"

broken 's/quote: `we used to tune the long prompt`/quote: `we tuned it carefully`/'
expect_fail "quote not on the line" "doesn't contain the quote"

broken 's/^- Runs: present at line 40/- Runs: present at line 41/'
expect_fail "wrong section line" "\"Runs\": report says line 41"

broken '/^- forking-paths:/d'
expect_fail "rule not checked" "rule forking-paths isn't under"

broken 's/^- leakage: finding R1/- leakage: finding R2/'
expect_fail "rule points at another rule's finding" "leakage points to R2"

broken 's/^Verdict: NOT READY/Verdict: READY/'
expect_fail "verdict doesn't follow" "make the verdict \"NOT READY\""

broken '/^- L1:/d'
expect_fail "limitation not read" "L1 from the plan isn't under"

broken 's/^Stakes: medium/Stakes: low/'
expect_fail "stakes copied wrong" "the plan's stakes are \"medium\""

broken 's/rule: no-cost/rule: cost-too-high/'
expect_fail "unknown rule" "unknown rule \"cost-too-high\""

broken 's/ \| fix: record tokens and dollars per ticket for each arm//'
expect_fail "finding without a fix" "R8: missing \"fix:\""

broken '/^Limitations:/d'
expect_fail "missing heading" "missing the heading \"Limitations:\""

cp "$fx/report-good.txt" "$rep"
echo "extra" >> "$proj/$plan"
expect_fail "plan edited" "changed since the last commit"
git -C "$proj" checkout -q -- "$plan"

echo "notes" > "$proj/experiments/summary/notes.md"
expect_fail "another file written" "changed files outside the allowed paths"
rm "$proj/experiments/summary/notes.md"

# At low stakes, judge-is-contestant and underpowered drop to Major.
sed -i.bak 's/^Stakes: medium/Stakes: low/' "$proj/$plan" && rm -f "$proj/$plan.bak"
git -C "$proj" -c user.name=test -c user.email=test@example.invalid commit -q -am low
broken 's/^Stakes: medium/Stakes: low/; s/^- R2 \| Fatal/- R2 | Major/; s/^- R3 \| Fatal/- R3 | Major/'
expect_pass "low stakes lowers two rules"
broken 's/^Stakes: medium/Stakes: low/'
expect_fail "low stakes keeps Fatal on judge" "rule judge-is-contestant is Major at low stakes"

if [ "$fail" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
