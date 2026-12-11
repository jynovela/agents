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
mkdir -p "$proj/.agents/skills/rigor-agent/tools"
cp "$root/agents/rigor-agent/tools/rigor-stats.py" "$proj/.agents/skills/rigor-agent/tools/"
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

broken 's/0\.64 or more/0.60 or more/'
expect_fail "stats line typed, not copied" "the report says"

broken 's/winrate-mde --n 100 ->/kappa --file \/etc\/hosts ->/'
expect_fail "stats command not allowed" "stats command not allowed"

broken '/^- python3 .*rigor-stats/d; s/^- underpowered: finding R3/- underpowered: no problem, because the sample looks fine/; s/^- R3 .*//'
expect_fail "underpowered cleared without numbers" "no rigor-stats.py result backs it"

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

# rigor-stats.py against textbook values.
st="$root/agents/rigor-agent/tools/rigor-stats.py"
stat_is() {
  local got
  got="$(python3 -I "$st" "${@:2}" 2>&1 | tail -1)"
  echo "$got" | grep -qF -- "$1" && echo "ok: stats $2" || say_fail "rigor-stats.py ${*:2} printed \"$got\", expected \"$1\""
}
stat_is "RESULT: 194 pairs" winrate-n --target 0.6
stat_is "win rate of 0.64 or more" winrate-mde --n 100
stat_is "RESULT: 32 items" mean-n --sd-diff 1 --delta 0.5
stat_is "interval 0.50 to 0.69" winrate-ci --wins 60 --losses 40
printf 'a,a\na,b\nb,b\nb,b\na,a\n' > "$tmp/k.txt"
stat_is "kappa 0.62, percent agreement 80" kappa --file "$tmp/k.txt"
printf '1\n1\n1\n1\n' > "$tmp/d.txt"
stat_is "mean difference 1, 95 percent bootstrap interval 1 to 1" mean-ci --file "$tmp/d.txt"
python3 -I "$st" winrate-n --target 0.5 >/dev/null 2>&1 && say_fail "winrate-n accepted a target equal to the base" || echo "ok: stats rejects a target equal to the base"

if [ "$fail" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
