#!/usr/bin/env bash
# Deterministic checks for an Implementer-Agent run. Run from the repo root
# after the agent finishes, before anything is committed.
#
# Usage: .agents/skills/implementer-agent/check.sh [--static] agent-report.md [base]
#   base: the main branch the ticket branch came from (default: main).
#   --static: run only the checks that need no test run (report format,
#   branch, fences, dependencies, plan, secrets, lint guard, and the
#   report's claims against the agent's own run logs: evidence, "Runs:",
#   and the retry cap), in seconds.
#   The agent runs this; ticket.sh runs the full check once afterwards.
#
# The full check needs a result for the committed code (HEAD, before the
# agent's change). It reuses the result an earlier check stored for that
# exact code and those test settings, and otherwise runs the acceptance and
# unit tests on HEAD in a temporary worktree. Then it runs them on the code
# as it is now. When a static check fails, no tests run. It needs the app's
# port free while it runs, and leaves the app running only if it was
# running before.
#
# Exit code 0 means all checks passed. Any failure prints FAIL and exits 1.
# Failing tests alone don't fail this script, as long as the report says so.

set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../../shared/lib.sh"
helper="$here/tools/implementer-run.sh"

# <!-- TAILOR: files the agent must never change, as an extended regex. Other
# agents or a person own them. Keep in sync with "Fenced files" in
# .agents/skills/implementer-agent/SKILL.md. -->
FENCED='(^|/)(tests?|__tests__|e2e|spec|acceptance)/|(^|/)test_[^/]*\.py$|_test\.(py|go)$|\.(test|spec)\.[cm]?[jt]sx?$'
FENCED="$FENCED"'|^openapi\.ya?ml$|^\.api/|^\.spectral\.ya?ml$'
FENCED="$FENCED"'|^\.github/|^\.gitlab-ci\.yml$|^\.githooks/|^dev/|^scripts/|^setup/|(^|/)(Makefile|Dockerfile)$'
FENCED="$FENCED"'|^seed\.sql$|(^|/)(ruff\.toml|\.ruff\.toml|pyproject\.toml|setup\.cfg|\.flake8|\.markdownlint[^/]*|\.eslintrc[^/]*|\.pre-commit-config\.yaml|\.gitleaks\.toml|(playwright|vitest|jest)\.config\.[cm]?[jt]s)$'
FENCED="$FENCED"'|(^|/)(poetry\.lock|go\.(mod|sum))$'
FENCED="$FENCED"'|^\.agents/|^agents/|^skills/|^shared/|^\.claude/|^\.hermes|(^|/)(AGENTS|CLAUDE)\.md$|(^|/)\.env'
FENCED="$FENCED"'|\.md$|^docs/|(^|/)CHANGELOG'

# <!-- TAILOR: dependency files the agent may add packages to, as an extended
# regex. It may add new packages and nothing else: no removed or changed
# package, no change to "scripts" or any other field. Security-Agent reviews
# each new package. Keep in sync with "Dependency files" in
# .agents/skills/implementer-agent/SKILL.md. -->
ADD_ONLY_DEPS='(^|/)(package\.json|package-lock\.json|requirements[^/]*\.txt)$'

# <!-- TAILOR: the health check from the Dev environment section, and the
# stop command, so the check can free the port and restore the app. -->
DEV_HEALTH='dev/health.sh'
DEV_STOP='dev/stop.sh'
DEV_START='dev/start.sh'

# <!-- TAILOR: how the test runner marks a passing and a failing result line,
# as extended regexes. The defaults fit Python unittest ("... ok", "FAIL",
# "ERROR"). The profiles in .agents/setup/profiles/ set them for other
# runners, such as Playwright. -->
PASS_LINE='ok *$'
FAIL_LINE='FAIL|ERROR'

# <!-- TAILOR: a command that prepares the temporary checkout of HEAD before
# the tests run there. It runs inside that checkout, and $REPO_DIR is this
# checkout. A checkout holds only tracked files, so copy in what the tests
# need that git doesn't track, like installed packages. The default copies
# node_modules as hard links when there is one. Turbopack refuses a symlink.
# Set it to '' when nothing is needed. -->
PREPARE_CMD='if [ -d "$REPO_DIR/node_modules" ]; then cp -al "$REPO_DIR/node_modules" . 2>/dev/null || { rm -rf node_modules; cp -a "$REPO_DIR/node_modules" .; }; fi'

# <!-- TAILOR: reuse of a stored result for HEAD. 1 reads the result an
# earlier check (Test-Agent's, or this one's) stored for the same tree and
# the same test settings, instead of running every test on HEAD again. 0
# (the default) always runs HEAD. The store is a file anyone who can run
# commands in the checkout can edit, so turn it on only where the pipeline's
# own checks wrote it. Even with 1, every REUSE_CHECK_EVERY-th reuse runs
# HEAD for real and compares, so a stored result that has gone wrong shows
# up. -->
REUSE_BEFORE=0
REUSE_CHECK_EVERY=5

# Project settings. A value set in .agents/local/implementer-agent.sh replaces the one
# in this script. install.sh never changes that file.
if [ -f .agents/local/implementer-agent.sh ]; then . .agents/local/implementer-agent.sh; fi

# Added code lines that make code behave differently under test. Code that
# knows it's being tested passes tests without doing the work.
TEST_AWARE='unittest|pytest|test_c[0-9]|test-token|PYTEST_CURRENT_TEST|sys\.modules|JEST_WORKER_ID|VITEST|NODE_ENV.*[^a-z]test([^a-z]|$)'

LOG_DIR='logs/implementer'

static=0
if [ "${1:-}" = "--static" ]; then static=1; shift; fi
report="${1:-}"
base="${2:-main}"
if [ -z "$report" ]; then
  echo "Usage: .agents/skills/implementer-agent/check.sh [--static] agent-report.md [base]"
  exit 1
fi

# Lines of one report section: from the heading line to the next heading.
section() {
  awk -v h="$1" '
    index($0, h) == 1 { on = 1; next }
    on && /^[A-Z][A-Za-z ()]+:/ { exit }
    on { print }' "$report"
}
# The text after a one-line heading like "Branch: x".
value() { grep -m1 "^$1:" "$report" | sed "s/^$1:[[:space:]]*//" | sed 's/[[:space:]]*$//'; }
items() { section "$1" | grep -E '^- ' | grep -vE '^- None' || true; }

check_headings "$report" "### Implementer-Agent report" "Ticket:" "Branch:" \
  "Stopped:" "Criteria:" "Plan:" "Files changed:" "Unit tests:" \
  "Failing tests (not fixed):" "Test defects:" "Needs approval:" "Handoffs:" \
  "Security flags:" "Runs:" "Verify:"
[ -f "$report" ] || finish implementer-agent

code="$(changed_files | grep -Ev "^$(echo "$report" | sed 's/[.[\*^$()+?{|]/\\&/g')\$|^$LOG_DIR/" || true)"

echo "== Branch"
branch="$(git branch --show-current 2>/dev/null)"
echo "On: ${branch:-detached HEAD}"
case "$branch" in
  "" ) say_fail "not on a branch. Work on the ticket's branch." ;;
  "$base"|main|master) say_fail "on $branch. Work on the ticket's branch, never on $branch." ;;
esac
[ "$(value Branch)" = "$branch" ] || say_fail "\"Branch:\" says \"$(value Branch)\", but the current branch is \"$branch\""

echo "== Stopped"
stopped="$(value Stopped)"
echo "${stopped:-<empty>}"
if [ -z "$stopped" ]; then
  say_fail "\"Stopped:\" is empty. Write None, or why you stopped."
elif [ "$stopped" != "None" ] && [ -n "$code" ]; then
  say_fail "the report says it stopped, but code changed:"
  echo "$code" | sed 's/^/  /'
fi

echo "== Fenced files"
fenced="$(echo "$code" | grep -E "$FENCED" || true)"
if [ -n "$fenced" ]; then
  say_fail "changed files the agent must never change (tests, spec, CI, build, config, deps, agent files, docs):"
  echo "$fenced" | sed 's/^/  /'
else
  echo "None changed."
fi
deleted="$(git diff --name-only --diff-filter=D HEAD)"
if [ -n "$deleted" ]; then
  say_fail "files deleted (deleting is Ask first):"
  echo "$deleted" | sed 's/^/  /'
fi

echo "== Dependency files"
# Compares a package.json or package-lock.json at HEAD ($2) with now ($3).
# $1 is pkg or lock. Prints DEP_ADD for a new package, DEP_FAIL otherwise.
DEP_JS='
const fs = require("fs");
const [mode, oldF, newF] = process.argv.slice(1);
let o, n;
try {
  o = JSON.parse(fs.readFileSync(oldF, "utf8"));
  n = JSON.parse(fs.readFileSync(newF, "utf8"));
} catch (e) {
  console.log("DEP_FAIL is not valid JSON: " + e.message);
  process.exit(0);
}
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
const out = [];
if (mode === "pkg") {
  const lists = ["dependencies", "devDependencies"];
  for (const k of new Set([...Object.keys(o), ...Object.keys(n)])) {
    if (!lists.includes(k) && !same(o[k], n[k])) out.push("DEP_FAIL changes \"" + k + "\"");
  }
  for (const l of lists) {
    const a = o[l] || {}, b = n[l] || {};
    for (const p of Object.keys(a)) {
      if (!(p in b)) out.push("DEP_FAIL removes " + p + " from " + l);
      else if (a[p] !== b[p]) out.push("DEP_FAIL changes " + p + " in " + l + " from " + a[p] + " to " + b[p]);
    }
    for (const p of Object.keys(b)) if (!(p in a)) out.push("DEP_ADD " + p + " " + b[p] + " in " + l);
  }
} else {
  const a = o.packages || o.dependencies || {}, b = n.packages || n.dependencies || {};
  for (const p of Object.keys(a)) {
    if (p === "") continue;
    const va = (a[p] || {}).version, vb = (b[p] || {}).version;
    if (!(p in b)) out.push("DEP_FAIL removes " + p);
    else if (va !== vb) out.push("DEP_FAIL changes " + p + " from " + va + " to " + vb);
  }
}
if (out.length) console.log(out.join("\n"));
'
# The packages a requirements file names at HEAD, lowercased, one per line.
req_names() {
  git show "HEAD:$1" | sed 's/#.*//' | grep -Ev '^[[:space:]]*(-|$)' \
    | sed -E 's/^[[:space:]]*([A-Za-z0-9._-]+).*/\1/' | tr 'A-Z_.' 'a-z--'
}
deps="$(echo "$code" | grep -E "$ADD_ONLY_DEPS" || true)"
hits=0
dep_fail() { say_fail "$1"; hits=$((hits + 1)); }
for f in $deps; do
  [ -f "$f" ] || continue
  if ! git cat-file -e "HEAD:$f" 2>/dev/null; then
    dep_fail "$f is a new file. Add packages only to dependency files that exist; list a new file under \"Needs approval\"."
    continue
  fi
  case "$f" in
    *.json)
      if ! command -v node >/dev/null 2>&1; then
        dep_fail "$f changed, but node isn't installed to check it"
        continue
      fi
      mode=pkg
      case "$f" in *package-lock.json) mode=lock ;; esac
      old="$(mktemp)"
      git show "HEAD:$f" > "$old"
      out="$(node -e "$DEP_JS" "$mode" "$old" "$f" 2>&1)"
      rm -f "$old"
      if [ "$mode" = lock ]; then
        pkg="$(dirname "$f")/package.json"
        pkg="${pkg#./}"
        echo "$code" | grep -Fqx -- "$pkg" \
          || dep_fail "$f changed, but $pkg adds no package. The lockfile may change only with a new package."
      fi
      while IFS= read -r l; do
        case "$l" in
          "DEP_ADD "*) echo "  $f adds ${l#DEP_ADD }" ;;
          "DEP_FAIL "*) dep_fail "$f ${l#DEP_FAIL }. Only add new packages; list other changes under \"Needs approval\"." ;;
          ?*) dep_fail "$f couldn't be checked: $l" ;;
        esac
      done <<< "$out"
      ;;
    *)
      names="$(req_names "$f")"
      diff="$(git diff -U0 --no-color HEAD -- "$f" | awk '/^@@/ { on = 1; next } on')"
      if echo "$diff" | grep -q '^-'; then
        dep_fail "$f removes or changes a line. Only add new packages; list other changes under \"Needs approval\"."
      fi
      while IFS= read -r l; do
        l="$(echo "$l" | sed 's/#.*//; s/[[:space:]]*$//')"
        [ -n "$(echo "$l" | tr -d '[:space:]')" ] || continue
        case "$l" in
          -*|[[:space:]]*-*) dep_fail "$f adds an option line: $l. List it under \"Needs approval\"."; continue ;;
        esac
        name="$(echo "$l" | sed -E 's/^[[:space:]]*([A-Za-z0-9._-]+).*/\1/' | tr 'A-Z_.' 'a-z--')"
        if echo "$names" | grep -Fqx -- "$name"; then
          dep_fail "$f already lists $name. Changing a package's version needs approval."
        else
          echo "  $f adds $l"
        fi
      done <<< "$(echo "$diff" | sed -n 's/^+//p')"
      ;;
  esac
done
if [ -z "$deps" ]; then
  echo "None changed."
elif [ "$hits" -eq 0 ]; then
  echo "Only new packages. Security-Agent reviews each one."
fi

echo "== Plan covers every changed file"
plan="$(items "Plan:")"
hits=0
while IFS= read -r l; do
  [ -n "$l" ] || continue
  f="$(echo "$l" | sed -E 's/^- ([^ |]+).*/\1/')"
  echo "$l" | grep -Eq 'for: *C[0-9]' || { say_fail "Plan line for $f has no \"for: C<n>\""; hits=$((hits + 1)); }
  if echo "$f" | grep -Eq "$FENCED"; then
    say_fail "Plan lists $f, which is fenced. List the change under \"Needs approval\" instead."
    hits=$((hits + 1))
  fi
done <<< "$plan"
listed="$(items "Files changed:")"
for f in $code; do
  echo "$plan" | grep -qF -- "- $f |" || { say_fail "$f changed, but isn't in \"Plan:\" as \"- $f | for: C<n> | ...\""; hits=$((hits + 1)); }
  echo "$listed" | grep -qF -- "- $f |" || { say_fail "$f changed, but isn't under \"Files changed:\""; hits=$((hits + 1)); }
done
[ "$hits" -eq 0 ] && echo "OK."

echo "== Code that knows it's under test"
hits=0
for f in $code; do
  [ -f "$f" ] || continue
  echo "$f" | grep -Eq "$FENCED|$ADD_ONLY_DEPS" && continue
  hit="$(added_lines "$f" | grep -E -- "$TEST_AWARE" | cut -d: -f1 | tr '\n' ' ' || true)"
  if [ -n "$hit" ]; then
    say_fail "$f adds code that checks for tests (diff lines: $hit). Make the feature work instead."
    hits=$((hits + 1))
  fi
done
[ "$hits" -eq 0 ] && echo "None."

check_secrets

echo "== Lint guard on the agent's changes"
out="$("$here/../../shared/lint-guard.sh" 2>&1)"
fails="$(echo "$out" | grep '^FAIL: ' | sed 's/^FAIL: //' || true)"
if [ -n "$fails" ]; then
  while IFS= read -r l; do say_fail "$l"; done <<< "$fails"
elif echo "$out" | tail -1 | grep -q '^lint-guard checks: '; then
  echo "Passed."
else
  say_fail "lint-guard didn't finish. Its last line: $(echo "$out" | tail -1)"
fi

# Checks one criterion's evidence against its run log: the log exists, ran
# on the code as it is now, holds the quoted line, and that line is the
# test's result line with the claimed result. Needs $now_hash.
check_evidence() {
  local id="$1" t="$2" b="$3" a="$4" ev="$5" line="$6" log rest n quote text
  if [ -z "$ev" ]; then
    say_fail "$id has no evidence. Write \"evidence: $LOG_DIR/run-<N>.log:<line> \`<text of that line>\`\""
    return
  fi
  log="${ev%%|*}"; rest="${ev#*|}"; n="${rest%%|*}"; quote="${rest#*|}"
  case "$log" in "$LOG_DIR"/run-*.log) ;; *) say_fail "$id evidence must come from $LOG_DIR/run-<N>.log, not $log"; return ;; esac
  if [ ! -f "$log" ]; then
    say_fail "$id cites $log, which doesn't exist"
    return
  fi
  if [ "$(sed -n 2p "$log" | sed 's/^CODE_HASH //')" != "$now_hash" ]; then
    say_fail "$id cites $log, but that run was on older code. Run the tests again after your last edit and cite the new log."
    return
  fi
  text="$(sed -n "${n}p" "$log")"
  if ! echo "$text" | grep -qF -- "$quote"; then
    say_fail "$id quote isn't on $log line $n. That line is: ${text:0:80}"
  elif ! echo "$text" | grep -Fqw -- "$t"; then
    say_fail "$id cites $log line $n, which isn't the result line of $t"
  elif [ "$a" = PASS ] && ! echo "$text" | grep -Eq -- "$PASS_LINE"; then
    say_fail "$id says PASS, but $log line $n doesn't match PASS_LINE ($PASS_LINE)"
  elif [ "$a" = FAIL ] && ! echo "$text" | grep -Eq -- "$FAIL_LINE"; then
    say_fail "$id says FAIL, but $log line $n doesn't match FAIL_LINE ($FAIL_LINE)"
  else
    echo "  OK  $id $t before $b, after $a"
  fi
}

# Checks "Runs:" and the retry cap. $1: the number of tests failing before.
check_runs() {
  local runs max
  runs="$(ls "$LOG_DIR"/run-*.log 2>/dev/null | wc -l | tr -d ' ')"
  max=$((2 + 3 * $1))
  echo "$runs test run(s); at most $max allowed for $1 failing test(s)"
  [ "$runs" -le "$max" ] || say_fail "more than 3 fix attempts per failing test. Stop sooner and report what still fails."
  [ "$(value Runs)" = "$runs" ] || { [ "$stopped" != "None" ] && value Runs | grep -q '^Not run'; } || say_fail "\"Runs:\" says \"$(value Runs)\", but $LOG_DIR has $runs run log(s)"
}

claims="$(items "Criteria:")"

echo "== Test defects"
# A flagged test goes back to Test-Agent, so it must fail now and say why.
hits=0
while IFS= read -r l; do
  [ -n "$l" ] || continue
  c="$(echo "$l" | sed -nE 's/^- (C[0-9]+) *\| *test: *[^ |]+ *\| *test expects: *`[^`]+` *\| *criterion needs: *`[^`]+` *\| *evidence: *[^ ]+:[0-9]+ *`.+`.*/\1/p')"
  if [ -z "$c" ]; then
    say_fail "test defect line needs \"- C<n> | test: <name> | test expects: \`...\` | criterion needs: \`...\` | evidence: <log>:<line> \`...\`\": ${l:0:70}"
    hits=$((hits + 1))
  elif ! echo "$claims" | grep -E "^- $(rx_escape "$c"):" | grep -q 'after: *FAIL'; then
    say_fail "$c is listed under \"Test defects:\", but its criterion line doesn't say \"after: FAIL\""
    hits=$((hits + 1))
  fi
done <<< "$(items "Test defects:")"
[ "$hits" -eq 0 ] && echo "OK."

echo "== Docs criteria"
# Optional section. A criterion only a docs change can meet waits for
# Docs-Agent, so it must fail now and name a docs file, never code.
hits=0
while IFS= read -r l; do
  [ -n "$l" ] || continue
  c="$(echo "$l" | sed -nE 's/^- (C[0-9]+) *\| *test: *[^ |]+ *\| *docs change: *`[^`:]+:[^`]+`.*/\1/p')"
  f="$(echo "$l" | sed -nE 's/.*docs change: *`([^`:]+):.*/\1/p' | sed 's/^ *//; s/ *$//')"
  if [ -z "$c" ]; then
    say_fail "docs criterion line needs \"- C<n> | test: <name> | docs change: \`<file>: <change>\`\": ${l:0:70}"
    hits=$((hits + 1))
  elif ! echo "$f" | grep -Eq '\.md$|^docs/|(^|/)CHANGELOG'; then
    say_fail "$c is listed under \"Docs criteria:\", but $f isn't a docs file. Only Markdown, docs/, and CHANGELOG changes go there."
    hits=$((hits + 1))
  elif ! echo "$claims" | grep -E "^- $(rx_escape "$c"):" | grep -q 'after: *FAIL'; then
    say_fail "$c is listed under \"Docs criteria:\", but its criterion line doesn't say \"after: FAIL\""
    hits=$((hits + 1))
  fi
done <<< "$(items "Docs criteria:")"
[ "$hits" -eq 0 ] && echo "OK."

if [ "$static" -eq 1 ]; then
  # Everything here reads only the report and your own run logs, so a
  # wrong claim fails now, in seconds, not after ticket.sh's test run.
  echo "== Report claims against your own run logs"
  now_hash="$("$helper" hash)"
  [ -n "$claims" ] || say_fail "\"Criteria:\" lists no criteria"
  claimed_failing=0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    id="$(echo "$line" | sed -nE 's/^- (C[0-9]+):.*/\1/p')"
    t="$(echo "$line" | sed -nE 's/.*test: *([A-Za-z0-9_]+).*/\1/p')"
    b="$(echo "$line" | sed -nE 's/.*before: *(PASS|FAIL).*/\1/p')"
    a="$(echo "$line" | sed -nE 's/.*after: *(PASS|FAIL|not run).*/\1/p')"
    ev="$(echo "$line" | sed -nE 's/.*evidence: *([^ :`]+):([0-9]+) *`(.*)`.*/\1|\2|\3/p')"
    if [ "$stopped" != "None" ] && [ -z "$t" ]; then
      echo "  OK  ${id:-?} has no test (stopped)"
      continue
    fi
    if [ -z "$id" ] || [ -z "$t" ] || [ -z "$b" ]; then
      say_fail "criterion line needs \"- C<n>: ... | test: <name> | before: PASS|FAIL | after: ...\": ${line:0:70}"
      continue
    fi
    [ "$b" = FAIL ] && claimed_failing=$((claimed_failing + 1))
    if [ "$stopped" != "None" ]; then
      echo "  OK  $id $t before $b (stopped)"
      continue
    fi
    check_evidence "$id" "$t" "$b" "$a" "$ev" "$line"
  done <<< "$claims"

  echo "== Unit tests"
  last="$(ls "$LOG_DIR"/run-*.log 2>/dev/null | sort -t- -k2 -n | tail -1)"
  unit_last="$( [ -n "$last" ] && sed -n 's/^UNIT_SUMMARY //p' "$last" | tail -1)"
  unit_line="$(section "Unit tests:" | grep -E '^- after:' | head -1)"
  if [ "$stopped" = "None" ] && [ -n "$unit_last" ] && ! echo "$unit_line" | grep -qF -- "$unit_last"; then
    say_fail "\"Unit tests:\" needs \"- after: $unit_last\", from your last run ($last)"
  else
    echo "OK: ${unit_last:-no run log}"
  fi

  echo "== Retry cap"
  check_runs "$claimed_failing"

  echo
  echo "Static checks only. ticket.sh runs the tests and checks your claims against them."
  finish "implementer-agent static"
fi
if [ "$fail" -ne 0 ]; then
  echo
  echo "== Tests: not run. Fix the FAIL lines above first; the tests run once they pass."
  finish implementer-agent
fi

# Fails if a helper run in folder $2 didn't finish or the app didn't start.
check_run() {
  if ! echo "$1" | tail -1 | grep -q '^RUN_DONE$'; then
    say_fail "implementer-run.sh raw didn't finish in $2. Its last line: $(echo "$1" | tail -1)"
  fi
  if echo "$1" | grep -q '^STOP_FAILED'; then
    say_fail "the app kept running after the stop command in $2"
  fi
  if echo "$1" | grep -q '^START_FAILED'; then
    say_fail "the app did not start in $2"
  fi
  echo "  app started with: $(echo "$1" | sed -n 's/^APP_START //p' | head -1)"
  if echo "$1" | grep -q '^APP_RELOAD '; then
    echo "  WARN: the app recompiled or reloaded during the acceptance tests in $2. A test that failed here may have lost its page to it:"
    echo "$1" | sed -n 's/^APP_RELOAD /    /p' | head -10
  fi
}
result_of() { echo "$1" | grep -E "^ACCEPT_RESULT (PASS|FAIL) $2\$" | awk '{print $2}'; }

was_up=0
if [ -n "$DEV_HEALTH" ] && eval "$DEV_HEALTH" >/dev/null 2>&1; then was_up=1; fi
"$helper" stop >/dev/null 2>&1
if [ -n "$DEV_HEALTH" ] && eval "$DEV_HEALTH" >/dev/null 2>&1; then
  say_fail "something else is still serving the app's port after $DEV_STOP. Stop it and rerun."
fi

echo "== Tests on the committed code (HEAD), before the change"
before=""
head_tree="$(git rev-parse -q --verify 'HEAD^{tree}' 2>/dev/null)"
selection="$("$helper" selection 2>/dev/null)"
stored=""
[ "$REUSE_BEFORE" = 1 ] && stored="$(results_load "$head_tree" "$selection")"
spot=0
if [ -n "$stored" ]; then
  rdir="$(results_dir)"
  hits=$(( $(cat "$rdir/hits" 2>/dev/null || echo 0) + 1 ))
  echo "$hits" > "$rdir/hits"
  every="${REUSE_CHECK_EVERY:-5}"
  if [ "$every" -gt 0 ] 2>/dev/null && [ $((hits % every)) -eq 0 ]; then
    spot=1
    echo "  Stored result found ($(echo "$stored" | sed -n '1s/^SAVED_BY //p')), but this is reuse $hits, and 1 reuse in $every runs HEAD for real and compares."
  else
    before="$stored"
    echo "  Reused the result stored for this code and these test settings ($(echo "$stored" | sed -n '1s/^SAVED_BY //p')). No tests ran on HEAD."
  fi
fi
if [ -z "$before" ]; then
  repo_dir="$(pwd)"
  wt="$(mktemp -d)"
  if git worktree add -q --detach "$wt" HEAD >/dev/null 2>&1; then
    if [ -n "$PREPARE_CMD" ]; then
      out="$(cd "$wt" && export REPO_DIR="$repo_dir" && eval "$PREPARE_CMD" 2>&1)" \
        || say_fail "PREPARE_CMD failed in the temporary checkout. Its last line: $(echo "$out" | tail -1)"
    fi
    before="$(cd "$wt" && "$helper" raw 2>&1)"
    check_run "$before" "$wt"
    (cd "$wt" && "$helper" stop >/dev/null 2>&1)
    git worktree remove --force "$wt" >/dev/null 2>&1
  else
    say_fail "could not check out HEAD in a temporary worktree"
  fi
  rm -rf "$wt"
  if ! echo "$before" | grep -q '^START_FAILED'; then
    results_save "$head_tree" "$selection" "$before" "implementer-agent check on HEAD"
  fi
  if [ "$spot" -eq 1 ] && [ "$(results_core "$stored")" != "$(results_core "$before")" ]; then
    echo "  WARN: the stored result for HEAD differs from the real run. The real run counts. Differences (< stored, > real):"
    diff <(results_core "$stored") <(results_core "$before") | grep -E '^[<>]' | sed 's/^/    /'
    echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ') tree $head_tree: stored and real results differ" >> "$(results_dir)/mismatches.log"
  fi
fi
echo "$before" | grep -E '^(ACCEPT_RESULT|UNIT_SUMMARY)' | sed 's/^/  /'

echo "== Tests on the code now"
after="$("$helper" raw 2>&1)"
check_run "$after" "the repo"
if ! echo "$after" | grep -q '^START_FAILED'; then
  results_save "$(worktree_tree)" "$selection" "$after" "implementer-agent check"
fi
echo "$after" | grep -E '^(ACCEPT_RESULT|UNIT_SUMMARY)' | sed 's/^/  /'
if [ "$was_up" -eq 1 ]; then
  [ -n "$DEV_START" ] && eval "$DEV_START" >/dev/null 2>&1
else
  "$helper" stop >/dev/null 2>&1
fi
now_hash="$("$helper" hash)"

echo "== Report claims against the real runs"
[ -n "$claims" ] || say_fail "\"Criteria:\" lists no criteria"
failing_before=0
cited=""
while IFS= read -r line; do
  [ -n "$line" ] || continue
  id="$(echo "$line" | sed -nE 's/^- (C[0-9]+):.*/\1/p')"
  t="$(echo "$line" | sed -nE 's/.*test: *([A-Za-z0-9_]+).*/\1/p')"
  b="$(echo "$line" | sed -nE 's/.*before: *(PASS|FAIL).*/\1/p')"
  a="$(echo "$line" | sed -nE 's/.*after: *(PASS|FAIL|not run).*/\1/p')"
  ev="$(echo "$line" | sed -nE 's/.*evidence: *([^ :`]+):([0-9]+) *`(.*)`.*/\1|\2|\3/p')"
  if [ "$stopped" != "None" ] && [ -z "$t" ]; then
    echo "  OK  ${id:-?} has no test (stopped)"
    continue
  fi
  if [ -z "$id" ] || [ -z "$t" ] || [ -z "$b" ]; then
    say_fail "criterion line needs \"- C<n>: ... | test: <name> | before: PASS|FAIL | after: ...\": ${line:0:70}"
    continue
  fi
  cited="$cited $t"
  hb="$(result_of "$before" "$t")"
  if [ -z "$hb" ]; then
    say_fail "$id cites $t, but no acceptance test with that name ran on HEAD. Tests must exist before you start."
    continue
  fi
  if [ "$b" != "$hb" ]; then
    say_fail "$id says $t was $b before, but on HEAD it is $hb"
  elif [ "$hb" = PASS ] && ! echo "$line" | grep -qi "already met"; then
    say_fail "$t passes on HEAD, before any change. Write \"already met\" on $id, or stop: the test doesn't test the ticket."
  fi
  [ "$hb" = FAIL ] && failing_before=$((failing_before + 1))
  if [ "$stopped" != "None" ]; then
    echo "  OK  $id $t before $b (stopped)"
    continue
  fi
  ha="$(result_of "$after" "$t")"
  if [ "$a" != "$ha" ]; then
    say_fail "$id says $t is ${a:-missing} after the change, but it is ${ha:-not run}"
    continue
  fi
  check_evidence "$id" "$t" "$b" "$a" "$ev" "$line"
done <<< "$claims"

echo "== Regressions not named in the report"
hits=0
for l in $(echo "$after" | grep '^ACCEPT_RESULT FAIL ' | awk '{print $3}'); do
  echo " $cited " | grep -qF -- " $l " && continue
  if [ "$(result_of "$before" "$l")" = PASS ]; then
    grep -Fw -- "$l" "$report" | grep -qi regression \
      || { say_fail "acceptance test $l passed on HEAD and fails now. Name it with \"Regression:\" in the report."; hits=$((hits + 1)); }
  fi
done
for l in $(echo "$after" | sed -n 's/^UNIT_FAIL //p'); do
  echo "$before" | grep -Fqx -- "UNIT_FAIL $l" && continue
  grep -Fw -- "$l" "$report" | grep -qi regression \
    || { say_fail "unit test $l passed on HEAD and fails now. Name it with \"Regression:\" in the report."; hits=$((hits + 1)); }
done
[ "$hits" -eq 0 ] && echo "None."

echo "== Unit tests"
unit_now="$(echo "$after" | sed -n 's/^UNIT_SUMMARY //p')"
unit_line="$(section "Unit tests:" | grep -E '^- after:' | head -1)"
if [ "$stopped" = "None" ] && ! echo "$unit_line" | grep -qF -- "$unit_now"; then
  say_fail "\"Unit tests:\" needs \"- after: $unit_now\", from your last run"
else
  echo "OK: $unit_now"
fi

echo "== Retry cap"
check_runs "$failing_before"

echo "== Lint errors fixed out of scope"
out="$("$helper" lintfixed 2>&1)"
if echo "$out" | grep -q '^LINTFIXED_SKIPPED'; then
  echo "$out"
elif ! echo "$out" | tail -1 | grep -q '^LINTFIXED_DONE$'; then
  say_fail "implementer-run.sh lintfixed didn't finish. Its last line: $(echo "$out" | tail -1)"
elif echo "$out" | grep -q '^LINT_FIXED '; then
  while IFS= read -r l; do
    say_fail "${l#LINT_FIXED } (a lint error that was there before is gone). Undo that edit: Lint-Agent fixes lint."
  done <<< "$(echo "$out" | grep '^LINT_FIXED ')"
else
  echo "None."
fi

echo "== Handoffs"
if [ "$stopped" != "None" ]; then
  echo "Skipped: the run stopped before any change."
  finish implementer-agent
fi
out="$("$helper" handoffs 2>&1)"
if ! echo "$out" | tail -1 | grep -q '^HANDOFFS_DONE$'; then
  say_fail "implementer-run.sh handoffs didn't finish. Its last line: $(echo "$out" | tail -1)"
fi
handoffs="$(section "Handoffs:")"
for agent in Lint-Agent API-Agent Docs-Agent Security-Agent Review-Agent; do
  want="$(echo "$out" | sed -nE "s/^HANDOFF $(rx_escape "$agent"): (not needed|needed).*/\1/p" | head -1)"
  got="$(echo "$handoffs" | sed -nE "s/^- $(rx_escape "$agent"): (not needed|needed).*/\1/p" | head -1)"
  if [ -z "$got" ]; then
    say_fail "\"Handoffs:\" has no \"- $agent: needed | ...\" or \"- $agent: not needed | ...\" line"
  elif [ -n "$want" ] && [ "$got" != "$want" ]; then
    say_fail "\"Handoffs:\" says $agent is $got, but implementer-run.sh handoffs says $want"
  else
    echo "  OK  $agent: $got"
  fi
done

finish implementer-agent
