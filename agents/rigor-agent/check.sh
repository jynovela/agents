#!/usr/bin/env bash
# Deterministic checks for a Rigor-Agent run. Run from the repo root after
# the agent finishes. The report is rigor-report.md beside the plan.
#
# Usage: .agents/skills/rigor-agent/check.sh experiments/<name>/plan.md
#
# Exit code 0 means all checks passed. Any failure prints FAIL and exits 1.
# A NOT READY verdict doesn't fail this script; a report that breaks the
# rules does.

set -uo pipefail
. "$(dirname "$0")/../../shared/lib.sh"

# Project settings. A value set in .agents/local/rigor-agent.sh replaces the
# one in this script. install.sh never changes that file.
if [ -f .agents/local/rigor-agent.sh ]; then . .agents/local/rigor-agent.sh; fi

MAX_FINDINGS=8

plan="${1:-}"
if [ -z "$plan" ]; then
  echo "Usage: $0 experiments/<name>/plan.md"
  exit 2
fi
plan="${plan#./}"
report="$(dirname "$plan")/rigor-report.md"
report="${report#./}"

SECTIONS="Decision|Stakes|Claim|Decision rule|What would change my mind|Arms|Test items|Measures|Judges and raters|Runs|Analysis|Threats and limitations"
RULES="decision-rule leakage confound judge-is-contestant unblinded underpowered single-run no-uncertainty forking-paths rater-check position-bias metric-validity no-cost unrepresentative reproducibility other-validity"

# The severity a rule has at a stakes level (low, medium, high).
severity() {
  case "$1" in
    decision-rule|leakage|confound) echo Fatal ;;
    judge-is-contestant|unblinded|underpowered) [ "$2" = low ] && echo Major || echo Fatal ;;
    other-validity) [ "$2" = low ] && echo Minor || echo Major ;;
    reproducibility) echo Minor ;;
    single-run|no-uncertainty|forking-paths|rater-check|position-bias|metric-validity|no-cost|unrepresentative) echo Major ;;
    *) echo "" ;;
  esac
}

echo "== The plan is committed and unchanged"
if [ ! -f "$plan" ]; then
  say_fail "plan file $plan not found"
  finish "Rigor-Agent"
fi
if ! git ls-files --error-unmatch -- "$plan" >/dev/null 2>&1; then
  say_fail "$plan isn't committed. Commit the plan before the round, so the check can prove the agent didn't change it."
elif ! git diff --quiet HEAD -- "$plan"; then
  say_fail "$plan changed since the last commit. Rigor-Agent never edits the plan."
else
  echo "OK"
fi

# Rigor-Agent is review-only: the report is the only file it may write.
check_scope "^$(rx_escape "$report")\$"
check_secrets
check_headings "$report" "### Rigor-Agent report" "Plan:" "Stakes:" "Verdict:" "Sections:" "Claim:" "Rules checked:" "Stats:" "Limitations:" "Findings:" "Security flags:" "Verify:"
[ -f "$report" ] || finish "Rigor-Agent"

# The lines under a heading, up to the next heading.
section() { awk -v h="$1" 'index($0, h) == 1 {f=1; next} /^[A-Z][A-Za-z ()]*:/ {f=0} f' "$report"; }
items() { section "$1" | grep -E '^ *- ' | grep -viE '^ *- *None *$' || true; }

echo "== Stakes"
stakes="$(grep -m1 -oE '^Stakes: *(low|medium|high)' "$plan" | sed -E 's/^Stakes: *//')"
[ -n "$stakes" ] || stakes=missing
said="$(grep -m1 -E '^Stakes:' "$report" | sed -E 's/^Stakes: *//; s/[*` ]//g')"
if [ "$said" != "$stakes" ]; then
  say_fail "the plan's stakes are \"$stakes\", the report says \"$said\""
else
  echo "$stakes"
fi
level="$stakes"
[ "$level" = missing ] && level=high

echo "== Sections"
sections="$(section 'Sections:')"
while IFS= read -r name; do
  line="$(printf '%s\n' "$sections" | grep -E "^ *- *$(rx_escape "$name"):" | head -1)"
  at="$(grep -nxE "## +$(rx_escape "$name") *" "$plan" | head -1 | cut -d: -f1)"
  if [ -z "$line" ]; then
    say_fail "section \"$name\" isn't listed under \"Sections:\""
  elif echo "$line" | grep -q 'missing'; then
    [ -z "$at" ] && echo "  OK  $name: missing" || say_fail "\"$name\" is at line $at of the plan, but the report says missing"
  else
    n="$(echo "$line" | sed -nE 's/.*present at line ([0-9]+).*/\1/p')"
    if [ -z "$n" ]; then
      say_fail "write \"- $name: present at line <n>\" or \"- $name: missing\""
    elif [ "$n" != "$at" ]; then
      say_fail "\"$name\": report says line $n, the plan has it at line ${at:-none}. Use grep -n."
    else
      echo "  OK  $name: line $n"
    fi
  fi
done <<< "$(echo "$SECTIONS" | tr '|' '\n')"

echo "== Findings"
finds="$(items 'Findings:')"
count=0
worst=none
while IFS= read -r f; do
  [ -n "$f" ] || continue
  count=$((count + 1))
  id="$(echo "$f" | sed -nE 's/^ *- *(R[0-9]+) *\|.*/\1/p')"
  sev="$(echo "$f" | awk -F'|' '{gsub(/^ +| +$/, "", $2); print $2}')"
  rule="$(echo "$f" | sed -nE 's/.*\| *rule: *([a-z-]+) *\|.*/\1/p')"
  file="$(echo "$f" | awk -F'|' '{gsub(/^ +| +$/, "", $4); print $4}' | sed -E 's/:[0-9]+$//')"
  n="$(echo "$f" | awk -F'|' '{gsub(/^ +| +$/, "", $4); print $4}' | sed -nE 's/.*:([0-9]+)$/\1/p')"
  quote="$(echo "$f" | sed -nE 's/.*quote: *`([^`]*)`.*/\1/p')"
  if [ -z "$id" ] || [ -z "$rule" ]; then
    say_fail "finding lacks \"R<n> |\" or \"rule: <name>\": ${f:0:60}"
    continue
  fi
  [ "$id" = "R$count" ] || say_fail "$id: findings must be numbered R1, R2, ... in order"
  want="$(severity "$rule" "$level")"
  if [ -z "$want" ]; then
    say_fail "$id: unknown rule \"$rule\". Use a rule from the table in SKILL.md."
    continue
  fi
  [ "$sev" = "$want" ] || say_fail "$id: rule $rule is $want at $level stakes, the report says \"$sev\""
  for part in 'threatens:' 'problem:' 'fix:'; do
    echo "$f" | grep -qE "\| *$(rx_escape "$part") *[^ |]" || say_fail "$id: missing \"$part\""
  done
  if [ "$file" != "$plan" ] && [ "$file" != "./$plan" ]; then
    say_fail "$id: points at \"$file\", not the plan $plan"
  elif [ -z "$n" ]; then
    say_fail "$id: write the location as $plan:<line>"
  elif [ "${#quote}" -lt 5 ]; then
    say_fail "$id: quote in backticks missing or under 5 characters"
  elif ! sed -n "${n}p" "$plan" | grep -qF -- "$quote"; then
    say_fail "$id: $plan line $n doesn't contain the quote. Get the line from grep -n."
  else
    echo "  OK  $id $sev $rule line $n"
  fi
  case "$sev" in
    Fatal) worst=Fatal ;;
    Major) [ "$worst" != Fatal ] && worst=Major ;;
  esac
done <<< "$finds"
[ "$count" -le "$MAX_FINDINGS" ] || say_fail "$count findings; keep at most $MAX_FINDINGS, the most severe"
echo "$count finding(s)."

# True when finding $1 exists. With $2, it must have that rule.
has_finding() {
  local line
  line="$(printf '%s\n' "$finds" | grep -E "^ *- *$(rx_escape "$1") *\|" | head -1)"
  [ -n "$line" ] || return 1
  [ -z "${2:-}" ] || echo "$line" | grep -qE "rule: *$(rx_escape "$2") *\|"
}

echo "== Every rule was checked"
checked="$(section 'Rules checked:')"
for rule in $RULES; do
  line="$(printf '%s\n' "$checked" | grep -E "^ *- *$(rx_escape "$rule"):" | head -1)"
  ref="$(echo "$line" | sed -nE 's/.*finding (R[0-9]+).*/\1/p')"
  if [ -z "$line" ]; then
    say_fail "rule $rule isn't under \"Rules checked:\""
  elif [ -n "$ref" ]; then
    has_finding "$ref" "$rule" && echo "  OK  $rule -> $ref" || say_fail "$rule points to $ref, but $ref isn't a finding with rule: $rule"
  elif echo "$line" | grep -q 'no problem, because ..*'; then
    echo "  OK  $rule: no problem"
  elif echo "$line" | grep -q 'dropped, over 8 findings'; then
    [ "$count" -ge "$MAX_FINDINGS" ] && echo "  OK  $rule: dropped" || say_fail "$rule says dropped, but there are only $count findings"
  else
    say_fail "write \"- $rule: finding R<n>\", \"- $rule: no problem, because <reason>\", or \"- $rule: dropped, over 8 findings\""
  fi
done

echo "== Stats lines match a rerun"
stats_tool="$(dirname "$0")/tools/rigor-stats.py"
prefix="python3 .agents/skills/rigor-agent/tools/rigor-stats.py "
stats_n=0
while IFS= read -r line; do
  [ -n "$line" ] || continue
  entry="$(echo "$line" | sed -E 's/^ *- *//; s/`//g')"
  case "$entry" in
    "$prefix"*) ;;
    *) say_fail "stats line must start with \"$prefix\": ${entry:0:60}"; continue ;;
  esac
  cmd="${entry#"$prefix"}"
  cmd="${cmd%% -> *}"
  said="${entry#* -> }"
  # Only the plan-mode commands, with numbers as values. Nothing else runs.
  if ! echo "$cmd" | grep -Eq '^(winrate-n|winrate-mde|mean-n)( +--[a-z-]+ +[0-9.]+)+ *$'; then
    say_fail "stats command not allowed: ${cmd:0:60}. Use winrate-n, winrate-mde, or mean-n with number values."
    continue
  fi
  read -ra args <<< "$cmd"
  got="$(python3 -I "$stats_tool" "${args[@]}" 2>&1 | tail -1)"
  if [ "$got" = "$said" ]; then
    echo "  OK  $cmd"
    stats_n=$((stats_n + 1))
  else
    say_fail "\"$cmd\" prints \"$got\", the report says \"$said\""
  fi
done <<< "$(items 'Stats:')"
if [ "$stats_n" -eq 0 ] && printf '%s\n' "$checked" | grep -Eq '^ *- *underpowered: *no problem'; then
  say_fail "underpowered says no problem, but no rigor-stats.py result backs it"
fi

echo "== Every limitation was read"
lims_plan="$(awk '/^## +Threats and limitations/ {f=1; next} /^## / {f=0} f' "$plan" | grep -oE '^ *- *L[0-9]+' | grep -oE 'L[0-9]+' || true)"
lims="$(section 'Limitations:')"
for l in $lims_plan; do
  line="$(printf '%s\n' "$lims" | grep -E "^ *- *$(rx_escape "$l"):" | head -1)"
  ref="$(echo "$line" | sed -nE 's/.*reason fails *-> *(R[0-9]+).*/\1/p')"
  if [ -z "$line" ]; then
    say_fail "$l from the plan isn't under \"Limitations:\""
  elif echo "$line" | grep -q 'reason holds'; then
    echo "  OK  $l holds"
  elif [ -n "$ref" ]; then
    has_finding "$ref" && echo "  OK  $l -> $ref" || say_fail "$l points to $ref, but there is no finding $ref"
  else
    say_fail "write \"- $l: reason holds\" or \"- $l: reason fails -> R<n>\""
  fi
done
[ -n "$lims_plan" ] || echo "The plan lists none."

echo "== Verdict"
verdict="$(grep -m1 -E '^Verdict:' "$report" | sed -E 's/^Verdict: *//; s/[*`]//g; s/ *$//')"
want=READY
[ "$worst" = Fatal ] || [ "$worst" = Major ] && want="NOT READY"
if [ "$verdict" != "$want" ]; then
  say_fail "the findings make the verdict \"$want\", the report says \"$verdict\""
else
  echo "$verdict"
fi

finish "Rigor-Agent"
