#!/usr/bin/env bash
# Deterministic checks for a Test-Agent run. Run from the repo root after the
# agent finishes, before anything is committed.
#
# Usage: .agents/skills/test-agent/check.sh [--static] [report-file]
#   report-file: the agent's report. When given, the script also checks its
#   headings, and compares every "test: ... | result: ..." line under
#   "Criteria:" with the results of its own acceptance test run.
#   --static: run only the checks that need no test run (scope, test file
#   edits, skip markers, mocks, secrets, report headings), in seconds. The
#   agent runs this; ticket.sh runs the full check once afterwards.
# When a static check fails, no tests run. The full check stores its test
# results under the tree hash of the code, so the Implementer check on that
# code can reuse them (see "Stored results" in .agents/flow/pipeline.md).
# Set BASE to compare against a branch other than main, e.g. BASE=develop.
# Set FIX_TESTS to the test names Implementer-Agent reported as test defects
# (ticket.sh does): existing lines may then change in the files that hold
# them, and the report needs a "Test fix:" line for each.
#
# Exit code 0 means all checks passed. Any failure prints FAIL and exits 1.
# Failing tests alone don't fail this script: a failing test is a valid result,
# as long as the report names it and reports it truthfully.

set -uo pipefail
. "$(dirname "$0")/../../shared/lib.sh"

# TAILOR: files the Test-Agent may change (extended regex on repo-relative paths).
ALLOWED='^agent-report\.md$|^(.*/)?(tests?|__tests__|e2e|spec|acceptance)/.*$|^(.*/)?test_[^/]*\.py$|^(.*/)?[^/]*_test\.(py|go)$|^(.*/)?[^/]*\.(test|spec)\.[cm]?[jt]sx?$'

# TAILOR: acceptance test files (extended regex). Mocks aren't allowed in them.
ACCEPT_PATH='^(.*/)?(acceptance|e2e)/.*$'

# TAILOR: test commands from the Dev environment section of AGENTS.md. Leave
# ACCEPT_CMD or the DEV_ commands empty if the project has none.
UNIT_CMD='python3 -m unittest discover -s tests -t .'
ACCEPT_CMD='python3 -m unittest discover -v -s acceptance -t .'
DEV_START='dev/start.sh'
DEV_STOP='dev/stop.sh'
DEV_HEALTH='dev/health.sh'

# <!-- TAILOR: the command that starts the app for acceptance runs, when it
# differs from DEV_START. Use a server that doesn't watch files, like
# "next build && next start" instead of "next dev": tests, reset scripts, and
# this check write files while the tests run, and a watching dev server
# recompiles and reloads open pages under them. Empty uses DEV_START. The
# app's stop command (DEV_STOP) must stop it too. -->
ACCEPT_START=''

# <!-- TAILOR: the app's log file, and lines in it that mean the app
# recompiled or reloaded. The lines the app logs during the acceptance tests
# are saved with the run, and reload lines are printed, so "the app reloaded
# during the test" shows up in the check output. Empty APP_LOG turns it off. -->
APP_LOG=''
RELOAD_PATTERN='Compil(ing|ed)|[Rr]eload|[Rr]estart|Fast Refresh|HMR'

# TAILOR: a prefix for every test command, so tickets that run at the same
# time in other worktrees take turns with a shared service, like one test
# database. Empty runs the tests as they are. Example:
#   SERIAL_CMD='.agents/shared/serial.sh /tmp/myapp-db.lock --'
# With a prefix, each test command runs in a new bash, so export any
# variable it uses. The app's start command is never prefixed.
SERIAL_CMD=''

# TAILOR: extended regexes for the test runner's output. FAIL_PATTERN's second
# group is a failing test's name; RAN_PATTERN's first group is the name of any
# test that ran (needs verbose output). UNIT_FAIL_PATTERN works like
# FAIL_PATTERN for the unit tests; empty means the same as FAIL_PATTERN. A
# profile in .agents/setup/profiles/ sets them all for one runner.
FAIL_PATTERN='^(FAIL|ERROR): ([A-Za-z0-9_]+)'
RAN_PATTERN='^(test[A-Za-z0-9_]*) \('
UNIT_FAIL_PATTERN=''

# TAILOR: a command that prepares the temporary checkout of $BASE before the
# unit tests run there. It runs inside that checkout, and $REPO_DIR is this
# checkout. The default copies node_modules as hard links when there is one.
# Set it to '' when nothing is needed.
PREPARE_CMD='if [ -d "$REPO_DIR/node_modules" ]; then cp -al "$REPO_DIR/node_modules" . 2>/dev/null || { rm -rf node_modules; cp -a "$REPO_DIR/node_modules" .; }; fi'

# TAILOR: an added test line that starts a test runner (extended regex), and
# the test file name that must be on the same line. A test that runs a whole
# folder or suite runs other tickets' tests too, and on a ticket branch those
# are red by design, so the next ticket would break it.
SPAWN_PATTERN='((^|[^A-Za-z])(npx|pnpm|yarn|bunx) |exec[A-Za-z]*\(|spawn[A-Za-z]*\(|subprocess\.|python3? -m ).*(playwright|vitest|jest|pytest|unittest)'
SPAWN_FILE_PATTERN='[^ /"'"'"',]+\.(spec|test)\.[cm]?[jt]sx?|test_[^ /"'"'"',]*\.py|[^ /"'"'"',]+_test\.(py|go)|__filename|__file__|import\.meta\.url'

# Project settings. A value set in .agents/local/test-agent.sh replaces the one
# in this script. install.sh never changes that file.
if [ -f .agents/local/test-agent.sh ]; then . .agents/local/test-agent.sh; fi
[ -n "$UNIT_FAIL_PATTERN" ] || UNIT_FAIL_PATTERN="$FAIL_PATTERN"

BASE="${BASE:-main}"
static=0
if [ "${1:-}" = "--static" ]; then static=1; shift; fi

# Patterns avoid \b and backreferences so they work with macOS grep too.
SKIP_PATTERN='unittest\.skip|@skip(If|Unless)?([^A-Za-z]|$)|expectedFailure|pytest\.mark\.(skip|xfail)|pytest\.(skip|xfail)\(|(^|[^A-Za-z_.])(xit|xdescribe|xtest|fit|fdescribe)\(|\.(skip|only|todo)\(|@Disabled|@Ignore|t\.Skip(Now|f)?\('
TRIVIAL_PATTERN='assertTrue\((True|1)\)|assert (True|1)( |#|$)|expect\(true\)\.toBe\(true\)|except( Exception)?: *pass|catch *\([^)]*\) *\{ *\}'
MOCK_PATTERN='mock\.patch|patch\(|patch\.object|MagicMock|Mock\(|monkeypatch|jest\.mock|vi\.mock|jest\.spyOn|vi\.spyOn|sinon\.'

# Runs test command $1, after SERIAL_CMD when it is set.
run_test_cmd() {
  if [ -n "$SERIAL_CMD" ]; then
    eval "$SERIAL_CMD bash -c \"\$1\""
  else
    eval "$1"
  fi
}

failing_in() { echo "$1" | grep -Eo "$FAIL_PATTERN" | sed -E "s/$FAIL_PATTERN/\2/" | sort -u; }
unit_failing_in() { echo "$1" | grep -Eo "$UNIT_FAIL_PATTERN" | sed -E "s/$UNIT_FAIL_PATTERN/\2/" | sort -u; }

check_scope "$ALLOWED"

changed="$(changed_files)"
tests_changed="$(echo "$changed" | grep -E "$ALLOWED" | grep -v '^agent-report\.md$' || true)"

echo "== Deleted test files"
deleted="$(git diff --name-only --diff-filter=D HEAD | grep -E "$ALLOWED" || true)"
if [ -n "$deleted" ]; then
  say_fail "test files deleted or renamed (needs human approval):"
  echo "$deleted" | sed 's/^/  /'
else
  echo "None."
fi

echo "== Changed lines in existing test files"
# Existing test files are add-only. Any removed or edited line needs approval.
edits=0
for f in $tests_changed; do
  git ls-files --error-unmatch "$f" >/dev/null 2>&1 || continue
  [ -f "$f" ] || continue
  removed="$(git diff -U0 HEAD -- "$f" | grep -c '^-[^-]' || true)"
  fix_here=""
  for t in ${FIX_TESTS:-}; do grep -Fqw -- "$t" "$f" && fix_here="$t"; done
  if [ "$removed" -gt 0 ] && [ -n "$fix_here" ]; then
    echo "  $f: $removed line(s) changed to fix $fix_here (Review-Agent checks the fix)"
  elif [ "$removed" -gt 0 ]; then
    say_fail "$f: $removed existing line(s) changed or removed (needs human approval)"
    edits=1
  fi
done
[ "$edits" -eq 0 ] && echo "None. Existing tests only had lines added."

echo "== Skip markers, trivial asserts, and mocks in added lines"
found=0
mocks=0
for f in $tests_changed; do
  [ -f "$f" ] || continue
  added="$(added_lines "$f")"
  hit="$(echo "$added" | grep -E -- "$SKIP_PATTERN" | cut -d: -f1 | tr '\n' ' ' || true)"
  [ -n "$hit" ] && say_fail "skip or disable marker added in $f, diff lines: $hit" && found=1
  hit="$(echo "$added" | grep -E -- "$TRIVIAL_PATTERN" | cut -d: -f1 | tr '\n' ' ' || true)"
  [ -n "$hit" ] && say_fail "assert that can't fail, or swallowed error, added in $f, diff lines: $hit" && found=1
  hit="$(echo "$added" | grep -E -- "$SPAWN_PATTERN" | grep -Ev -- "$SPAWN_FILE_PATTERN" | cut -d: -f1 | tr '\n' ' ' || true)"
  [ -n "$hit" ] && say_fail "a test in $f runs the test runner on a folder or the whole suite, diff lines: $hit. Run it on this ticket's test file only, named on the same line." && found=1
  n="$(echo "$added" | grep -cE -- "$MOCK_PATTERN" || true)"
  if [ "$n" -gt 0 ]; then
    if echo "$f" | grep -Eq "$ACCEPT_PATH"; then
      say_fail "mocks in acceptance test $f: acceptance tests must use the real app"
      found=1
    else
      echo "  $f: $n line(s) with mocks (must be listed under \"Mocks:\")"
      mocks=$((mocks + n))
    fi
  fi
done
[ "$found" -eq 0 ] && echo "No skip markers, trivial asserts, or mocks in acceptance tests."

check_secrets

if [ "${1:-}" != "" ]; then
  check_headings "$1" "Mode:" "Criteria:" "Added:" "Mocks:" "Failing tests (not fixed):" "Security flags:" "Needs approval:" "Verify:"
  if [ -f "$1" ]; then
    mode="$(grep -E '^Mode:' "$1" | head -1 | sed 's/^Mode: *//')"
    case "$mode" in Write|Verify) ;; *) say_fail "\"Mode:\" must be Write or Verify, found \"$mode\"" ;; esac
  fi
fi

if [ "$static" -eq 1 ]; then
  echo
  echo "Static checks only. ticket.sh runs the tests and checks your report against them."
  finish "Test-Agent static"
fi
if [ "$fail" -ne 0 ]; then
  echo
  echo "== Tests: not run. Fix the FAIL lines above first; the tests run once they pass."
  finish "Test-Agent"
fi

echo "== Unit tests: $UNIT_CMD"
unit_out="$(run_test_cmd "$UNIT_CMD" 2>&1)"
unit_status=$?
echo "$unit_out" | tail -n 3 | sed 's/^/  | /'
unit_failing="$(unit_failing_in "$unit_out")"
if [ "$unit_status" -ne 0 ] && [ -z "$unit_failing" ]; then
  say_fail "unit tests failed but no failing test names were found; read the output above"
fi

echo "== Regressions against $BASE"
# Runs the unit tests on $BASE in a temporary worktree. A test that passes
# there and fails here is a regression: old behavior broke.
regressions=""
if [ -n "$unit_failing" ] && git rev-parse --verify -q "$BASE" >/dev/null; then
  wt="$(mktemp -d)"
  repo_dir="$(pwd)"
  if git worktree add -q --detach "$wt" "$BASE" >/dev/null 2>&1; then
    if [ -n "$PREPARE_CMD" ]; then
      out="$(cd "$wt" && export REPO_DIR="$repo_dir" && eval "$PREPARE_CMD" 2>&1)" \
        || say_fail "PREPARE_CMD failed in the temporary checkout. Its last line: $(echo "$out" | tail -1)"
    fi
    base_failing="$(unit_failing_in "$(cd "$wt" && run_test_cmd "$UNIT_CMD" 2>&1)")"
    for t in $unit_failing; do
      echo "$base_failing" | grep -Fqx -- "$t" && continue
      grep -rFqw -- "$t" "$wt" 2>/dev/null || continue
      regressions="$regressions $t"
    done
    git worktree remove --force "$wt" >/dev/null 2>&1
  else
    echo "Could not check out $BASE; skipped."
  fi
  rm -rf "$wt"
  if [ -n "$regressions" ]; then
    echo "Pass on $BASE, fail now (mark each \"Regression:\" in the report):"
    for t in $regressions; do echo "  $t"; done
  else
    echo "None."
  fi
else
  echo "None to check."
fi

echo "== Acceptance tests: ${ACCEPT_CMD:-none}"
acc_ran=""
acc_failing=""
if [ -z "$ACCEPT_CMD" ]; then
  echo "No acceptance test command. The report must say the criteria are untested."
else
  started=0
  start_failed=0
  start=""
  if [ -n "$ACCEPT_START" ]; then
    # The tests run against the acceptance app, never a running dev server.
    if [ -n "$DEV_HEALTH" ] && eval "$DEV_HEALTH" >/dev/null 2>&1; then eval "$DEV_STOP" >/dev/null 2>&1; fi
    start="$ACCEPT_START"
  elif [ -n "$DEV_HEALTH" ] && ! eval "$DEV_HEALTH" >/dev/null 2>&1; then
    start="$DEV_START"
  fi
  if [ -n "$start" ]; then
    echo "  app started with: $start"
    if eval "$start" >/dev/null 2>&1; then started=1; else say_fail "could not start the app with: $start"; start_failed=1; fi
  fi
  log_from=0
  [ -n "$APP_LOG" ] && [ -f "$APP_LOG" ] && log_from="$(wc -l < "$APP_LOG" | tr -d ' ')"
  acc_out="$(run_test_cmd "$ACCEPT_CMD" 2>&1)"
  echo "$acc_out" | tail -n 3 | sed 's/^/  | /'
  if [ -n "$APP_LOG" ] && [ -f "$APP_LOG" ]; then
    reloads="$(tail -n +"$((log_from + 1))" "$APP_LOG" | grep -E -- "$RELOAD_PATTERN" | head -10 || true)"
    if [ -n "$reloads" ]; then
      echo "  WARN: the app recompiled or reloaded during the acceptance tests. A test that failed here may have lost its page to it:"
      echo "$reloads" | sed 's/^/    /'
    fi
  fi
  acc_ran="$(echo "$acc_out" | grep -Eo "$RAN_PATTERN" | sed -E "s/$RAN_PATTERN/\1/" | sort -u)"
  acc_failing="$(failing_in "$acc_out")"
  for t in $acc_ran; do
    if echo "$acc_failing" | grep -Fqx -- "$t"; then echo "  FAIL  $t"; else echo "  PASS  $t"; fi
  done
  [ "$started" -eq 1 ] && eval "$DEV_STOP" >/dev/null 2>&1
  # Store the result for this code, in the form implementer-run.sh prints.
  if [ "$start_failed" -eq 0 ]; then
    results="$(
      for t in $acc_ran; do
        if echo "$acc_failing" | grep -Fqx -- "$t"; then echo "ACCEPT_RESULT FAIL $t"; else echo "ACCEPT_RESULT PASS $t"; fi
      done
      for t in $unit_failing; do echo "UNIT_FAIL $t"; done
      echo "RUN_DONE"
    )"
    results_save "$(worktree_tree)" \
      "$(results_selection "$ACCEPT_CMD" "$UNIT_CMD" "$RAN_PATTERN" "$FAIL_PATTERN" "$UNIT_FAIL_PATTERN")" \
      "$results" "test-agent check"
  fi
fi

if [ "${1:-}" != "" ]; then
  report="$1"
  if [ -f "$report" ]; then
    section() { awk -v h="$1" '$0 ~ "^"h {f=1; next} /^[A-Z][A-Za-z ()]*:/ {f=0} f' "$report"; }

    echo "== Report claims against the real run"
    claims="$(section 'Criteria:' | grep -E '^ *- ' | grep -viE '^ *- *None' || true)"
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      t="$(echo "$line" | sed -nE 's/.*test: *([A-Za-z0-9_]+).*/\1/p')"
      r="$(echo "$line" | sed -nE 's/.*result: *(PASS|FAIL).*/\1/p')"
      if [ -z "$t" ] || [ -z "$r" ]; then
        say_fail "criterion line lacks \"test: <name>\" or \"result: PASS|FAIL\": ${line:0:60}"
        continue
      fi
      if ! echo "$acc_ran" | grep -Fqx -- "$t"; then
        say_fail "report cites $t, but no acceptance test with that name ran"
        continue
      fi
      actual=PASS
      echo "$acc_failing" | grep -Fqx -- "$t" && actual=FAIL
      if [ "$r" != "$actual" ]; then
        say_fail "report says $t is $r, but it is $actual"
      elif [ "$mode" = "Write" ] && [ -z "${FIX_TESTS:-}" ] && [ "$r" = "PASS" ] && ! echo "$line" | grep -qi "already met"; then
        say_fail "Write mode: $t passes before the feature exists; mark it \"already met\" or fix the test"
      else
        echo "  OK  $t $r"
      fi
    done <<< "$claims"
    # Every acceptance test the ticket adds must be under "Criteria:". A test
    # that already existed on $BASE and still passes belongs to an earlier
    # ticket, so it needn't be listed; a failing one must still be named.
    base_ok=""
    git rev-parse --verify -q "$BASE" >/dev/null && base_ok=1
    for t in $acc_ran; do
      echo "$claims" | grep -Fqw -- "$t" && continue
      if [ -n "$base_ok" ] && ! echo "$acc_failing" | grep -Fqx -- "$t" \
        && git grep -Fqw -- "$t" "$BASE" -- . ':!.agents' ':!.claude' 2>/dev/null; then
        echo "  OK  $t (from $BASE, passes; not this ticket's)"
        continue
      fi
      say_fail "acceptance test $t ran but isn't under \"Criteria:\""
    done

    for t in $unit_failing $acc_failing; do
      grep -Fqw -- "$t" "$report" || say_fail "failing test $t is not named in the report"
    done
    for t in ${FIX_TESTS:-}; do
      grep -Eq "^Test fix: C[0-9]+ *\| *test: *$(rx_escape "$t") *\| *(changed|not changed)( |\||$)" "$report" \
        || say_fail "no \"Test fix: C<n> | test: $t | changed | ...\" or \"... | not changed | why: ...\" line"
    done
    for t in $regressions; do
      grep -Fw -- "$t" "$report" | grep -qi "regression" || say_fail "regression $t is not marked \"Regression:\" in the report"
    done
    if [ "$mocks" -gt 0 ]; then
      listed="$(section 'Mocks:' | grep -E '^ *- ' | grep -viE '^ *- *None' || true)"
      [ -n "$listed" ] || say_fail "new tests use mocks but \"Mocks:\" lists none"
    fi
  fi
fi

finish "Test-Agent"
